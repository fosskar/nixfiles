import json
import logging
import os
import shlex
import subprocess
import threading
from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from tempfile import TemporaryDirectory
from typing import Any, override

from clan_lib.cmd import RunOpts
from clan_lib.errors import ClanError
from clan_lib.git import commit_files
from clan_lib.ssh.host import Host
from clan_lib.ssh.upload import upload as ssh_upload
from clan_lib.vars._types import (
    GeneratorId,
    GeneratorStore,
    PerExport,
    PerMachine,
    Shared,
    StoreBase,
    StoreRequest,
)

from .bunker_cli import (
    BunkerCliError,
    BunkerConfig,
    CliBunkerBackend,
    _runtime_base_dir,
    bootstrap_bunker_state,
    load_server_key,
)
from .mapping import (
    ADMIN_HOSTKEYS_GROUP,
    ADMIN_VARS_GROUP,
    PLACEHOLDER_BUNKER_ID,
    SecretCoord,
    deployed_coord,
    undeployed_coord,
)

log = logging.getLogger(__name__)


@dataclass
class _SharedBunkerCache:
    groups: set[str] | None = None
    secrets: dict[str, dict[str, int]] = field(default_factory=dict)
    identities: dict[str, tuple[str, bool]] | None = None
    acls: dict[str, dict[str, str]] = field(default_factory=dict)
    admins_pruned: bool = False
    server_bootstrap_pending: bool = False


_STORE_LOCK = threading.RLock()
_BOOTSTRAP_LOCK = threading.RLock()
_SOPS_ENV_CACHE: dict[tuple[Path, int], dict[str, str]] = {}
_SHARED_CACHES: dict[tuple[Path, str], _SharedBunkerCache] = {}
_SSH_CONNECTION_FAILURE = 255


def clear_process_caches() -> None:
    with _STORE_LOCK, _BOOTSTRAP_LOCK:
        _SOPS_ENV_CACHE.clear()
        _SHARED_CACHES.clear()


def placement_parts(generator: GeneratorId) -> tuple[str, str]:
    placement = generator.placement
    if isinstance(placement, PerMachine):
        return ("per-machine", placement.machine)
    if isinstance(placement, Shared):
        return ("shared", "")
    if isinstance(placement, PerExport):
        return ("per-export", placement.exports_key)
    msg = f"unsupported generator placement: {placement!r}"
    raise ClanError(msg)


def _sops_decrypt(secret_file: Path, env: dict[str, str]) -> bytes:
    proc = subprocess.run(
        ["sops", "--decrypt", str(secret_file)],
        capture_output=True,
        env=env,
        check=False,
    )
    if proc.returncode != 0:
        stderr = proc.stderr.decode(errors="replace").strip()
        msg = f"sops failed to decrypt {secret_file}: {stderr}"
        raise ClanError(msg)
    return proc.stdout


def _build_migration_sops_env(clan_dir: Path, decrypt_fn: Any) -> dict[str, str]:
    cache_key = (clan_dir.resolve(), id(decrypt_fn))
    with _BOOTSTRAP_LOCK:
        cached = _SOPS_ENV_CACHE.get(cache_key)
        if cached is not None:
            return dict(cached)

        env = dict(os.environ)
        sops_secrets = clan_dir / "sops" / "secrets"
        if sops_secrets.is_dir():
            keys: list[str] = []
            for entry in sorted(sops_secrets.iterdir()):
                sec = entry / "secret"
                if entry.name.endswith("-age.key") and sec.is_file():
                    raw = decrypt_fn(sec, env).decode().strip()
                    if raw:
                        keys.append(raw)
            if keys:
                existing = env.get("SOPS_AGE_KEY", "").strip()
                combined = [*([existing] if existing else []), *keys]
                env["SOPS_AGE_KEY"] = "\n".join(combined)
        _SOPS_ENV_CACHE[cache_key] = dict(env)
        return env


class SecretStore(StoreBase):
    def __init__(
        self,
        flake: Any,
        backend: CliBunkerBackend | None = None,
        sops_decrypt_fn: Any = _sops_decrypt,
    ) -> None:
        super().__init__(flake)
        self._config: BunkerConfig | None = None
        self._backend_override = backend
        self._backend_instance: CliBunkerBackend | None = None
        self._sops_decrypt_fn = sops_decrypt_fn

    def _cache(self) -> _SharedBunkerCache:
        scope = (
            f"override:{id(self._backend_override)}"
            if self._backend_override is not None
            else self.config.bunker_id
        )
        key = (self.clan_dir.resolve(), scope)
        with _STORE_LOCK:
            cache = _SHARED_CACHES.get(key)
            if cache is None:
                cache = _SharedBunkerCache()
                _SHARED_CACHES[key] = cache
            return cache

    @property
    @override
    def store_name(self) -> str:
        return "secret-bunker"

    @property
    @override
    def is_secret_store(self) -> bool:
        return True

    def _meta_file(self) -> Path:
        return self.clan_dir / "vars" / "secret-bunker.json"

    def _is_initialized(self) -> bool:
        if self._backend_override is not None:
            return True
        meta_file = self._meta_file()
        if not meta_file.is_file():
            return False
        meta = json.loads(meta_file.read_text())
        bunker_id = str(meta.get("id", PLACEHOLDER_BUNKER_ID))
        return bool(bunker_id) and bunker_id != PLACEHOLDER_BUNKER_ID

    def _read_nix_settings(self) -> tuple[str, int, str, dict[str, str]]:
        sb = self.flake.select("clanInternals.vars.settings.secret-bunker")

        host = sb.get("host") if isinstance(sb, dict) else None
        if not host or not isinstance(host, str):
            msg = "clan.vars.settings.secret-bunker.host must be set"
            raise ClanError(msg)
        port = int(sb.get("port", 4433)) if isinstance(sb, dict) else 4433
        admin_name = (
            str(sb.get("adminName", "admin")) if isinstance(sb, dict) else "admin"
        )
        raw_admin_machines = sb.get("adminMachines", {}) if isinstance(sb, dict) else {}
        admin_machines = (
            {str(k): str(v) for k, v in raw_admin_machines.items()}
            if isinstance(raw_admin_machines, dict)
            else {}
        )

        return host, port, admin_name, admin_machines

    def _load_config(self, *, allow_bootstrap: bool) -> BunkerConfig:
        if self._config is not None and (
            self._config.bunker_id != PLACEHOLDER_BUNKER_ID or not allow_bootstrap
        ):
            return self._config

        with _BOOTSTRAP_LOCK:
            host, port, admin_name, admin_machines = self._read_nix_settings()
            meta_file = self._meta_file()
            bunker_id = PLACEHOLDER_BUNKER_ID

            if meta_file.is_file():
                meta = json.loads(meta_file.read_text())
                bunker_id = str(meta.get("id", PLACEHOLDER_BUNKER_ID))

            if (
                bunker_id == PLACEHOLDER_BUNKER_ID
                and allow_bootstrap
                and self._backend_override is None
            ):
                try:
                    bunker_id, admin_id, backup_pubkey = bootstrap_bunker_state()
                except BunkerCliError as exc:
                    raise ClanError(str(exc)) from exc
                meta_file.parent.mkdir(parents=True, exist_ok=True)
                meta_file.write_text(
                    json.dumps(
                        {
                            "adminId": admin_id,
                            "backupPubkey": backup_pubkey,
                            "id": bunker_id,
                        },
                        indent=2,
                        sort_keys=True,
                    )
                    + "\n",
                )
                commit_files(
                    [meta_file],
                    Path(self.flake.path),
                    "vars: initialize secret-bunker metadata",
                )
                if hasattr(self.flake, "invalidate_cache"):
                    self.flake.invalidate_cache()

            cfg = BunkerConfig(
                bunker_id=bunker_id,
                addrs=[],
                server_host=host,
                port=port,
                admin_name=admin_name,
                admin_machines=admin_machines,
            )
            if bunker_id != PLACEHOLDER_BUNKER_ID:
                self._config = cfg
            return cfg

    @property
    def config(self) -> BunkerConfig:
        return self._load_config(allow_bootstrap=False)

    def _ensure_bootstrapped(self) -> BunkerConfig:
        cfg = self._load_config(allow_bootstrap=True)
        if self._backend_instance is not None and self._backend_instance.config != cfg:
            self._backend_instance = CliBunkerBackend(cfg)
        return cfg

    @property
    def backend(self) -> CliBunkerBackend:
        if self._backend_override is not None:
            return self._backend_override
        if self._backend_instance is None:
            self._backend_instance = CliBunkerBackend(self.config)
        return self._backend_instance

    def _groups(self) -> set[str]:
        with _STORE_LOCK:
            cache = self._cache()
            if cache.groups is None:
                try:
                    cache.groups = set(self.backend.list_groups().keys())
                except BunkerCliError as exc:
                    raise ClanError(str(exc)) from exc
            return cache.groups

    def _ensure_group(self, group: str) -> None:
        with _STORE_LOCK:
            cache = self._cache()
            if group not in self._groups():
                try:
                    self.backend.create_group(group)
                except BunkerCliError as exc:
                    cache.groups = None
                    raise ClanError(str(exc)) from exc
                self._groups().add(group)
                cache.secrets.setdefault(group, {})

    def _group_secrets(self, group: str) -> dict[str, int]:
        with _STORE_LOCK:
            cache = self._cache()
            if group not in self._groups():
                return {}
            if group not in cache.secrets:
                try:
                    cache.secrets[group] = self.backend.list_secrets(group)
                except BunkerCliError as exc:
                    raise ClanError(str(exc)) from exc
            return cache.secrets[group]

    def _identities(self) -> dict[str, tuple[str, bool]]:
        with _STORE_LOCK:
            cache = self._cache()
            if cache.identities is None:
                try:
                    cache.identities = self.backend.list_identities()
                except BunkerCliError as exc:
                    raise ClanError(str(exc)) from exc
            return cache.identities

    def _group_acl(self, group: str) -> dict[str, str]:
        with _STORE_LOCK:
            cache = self._cache()
            if group not in cache.acls:
                try:
                    cache.acls[group] = self.backend.get_acl(group)
                except BunkerCliError as exc:
                    raise ClanError(str(exc)) from exc
            return cache.acls[group]

    def _legacy_sops_file(self, generator: GeneratorId, name: str) -> Path | None:
        sops_secret = self.directory(generator, name) / "secret"
        return sops_secret if sops_secret.is_file() else None

    def _locate_in_bunker(
        self, generator: GeneratorId, name: str
    ) -> SecretCoord | None:
        if not self._is_initialized():
            return None
        kind, key = placement_parts(generator)
        dep = deployed_coord(kind, key, generator.name, name)
        if dep.name in self._group_secrets(dep.group):
            return dep
        undep = undeployed_coord(kind, key, generator.name, name)
        if undep.name in self._group_secrets(undep.group):
            return undep
        return None

    def _import_legacy_sops_var(
        self,
        generator: GeneratorId,
        name: str,
        sops_env: dict[str, str],
    ) -> None:
        sops_secret = self._legacy_sops_file(generator, name)
        if sops_secret is None:
            return
        plaintext = self._sops_decrypt_fn(sops_secret, sops_env)
        machines_dir = sops_secret.parent / "machines"
        deployed = (
            sorted(p.name for p in machines_dir.iterdir())
            if machines_dir.is_dir()
            else []
        )
        machines = (
            [generator.placement.machine]
            if isinstance(generator.placement, PerMachine)
            else deployed
        )
        policy = StoreRequest(
            placement=generator.placement,
            deploy=deployed,
            machines=machines,
        )
        self._set(generator, name, plaintext, policy)
        log.info(
            f"Migrated legacy sops var {generator.rel_dir()}/{name} into secret-bunker",
        )

    @override
    def exists(self, generator: GeneratorId, name: str) -> bool:
        if self._legacy_sops_file(generator, name) is not None:
            return True
        return self._locate_in_bunker(generator, name) is not None

    @override
    def get(self, generator: GeneratorId, name: str) -> bytes:
        sops_secret = self._legacy_sops_file(generator, name)
        if self._is_initialized():
            try:
                coord = self._locate_in_bunker(generator, name)
            except ClanError:
                if sops_secret is not None:
                    sops_env = _build_migration_sops_env(
                        self.clan_dir, self._sops_decrypt_fn
                    )
                    return self._sops_decrypt_fn(sops_secret, sops_env)
                raise
            if coord is not None:
                cache_key = Path(coord.group) / coord.name
                if self._secret_cache is not None and cache_key in self._secret_cache:
                    return self._secret_cache[cache_key]
                try:
                    value = self.backend.get_secret(coord.group, coord.name)
                except BunkerCliError as exc:
                    raise ClanError(str(exc)) from exc
                if self._secret_cache is not None:
                    self._secret_cache[cache_key] = value
                return value

        if sops_secret is not None:
            sops_env = _build_migration_sops_env(self.clan_dir, self._sops_decrypt_fn)
            return self._sops_decrypt_fn(sops_secret, sops_env)

        msg = f"bunker secret not found for {generator.name}/{name}"
        raise ClanError(msg)

    def _put_coord(self, coord: SecretCoord, value: bytes) -> None:
        with _STORE_LOCK:
            cache = self._cache()
            self._ensure_group(coord.group)
            secrets = self._group_secrets(coord.group)
            expected = secrets.get(coord.name, 0)
            try:
                new_ver = self.backend.put_secret(
                    coord.group, coord.name, value, expected
                )
            except BunkerCliError as exc:
                cache.secrets.pop(coord.group, None)
                cache.groups = None
                raise ClanError(str(exc)) from exc
            secrets[coord.name] = new_ver
            if self._secret_cache is not None:
                self._secret_cache[Path(coord.group) / coord.name] = value

    def _delete_coord_if_present(self, coord: SecretCoord) -> None:
        if not self._is_initialized():
            return
        with _STORE_LOCK:
            cache = self._cache()
            secrets = self._group_secrets(coord.group)
            if coord.name not in secrets:
                return
            ver = secrets[coord.name]
            try:
                self.backend.delete_secret(coord.group, coord.name, ver)
            except BunkerCliError as exc:
                cache.secrets.pop(coord.group, None)
                cache.groups = None
                raise ClanError(str(exc)) from exc
            del secrets[coord.name]
            if self._secret_cache is not None:
                self._secret_cache.pop(Path(coord.group) / coord.name, None)

    def get_machine_identity_key(self, machine: str) -> tuple[bytes, str]:
        with _STORE_LOCK:
            self._ensure_bootstrapped()
            cache = self._cache()
            self._ensure_group(ADMIN_HOSTKEYS_GROUP)
            hostkeys = self._group_secrets(ADMIN_HOSTKEYS_GROUP)
            if machine in hostkeys:
                try:
                    raw = self.backend.get_secret(ADMIN_HOSTKEYS_GROUP, machine)
                except BunkerCliError as exc:
                    raise ClanError(str(exc)) from exc
                parsed = json.loads(raw.decode())
                endpoint_id = str(parsed["endpoint_id"])
                key_bytes = str(parsed["secret_key"]).strip().encode() + b"\n"
            else:
                try:
                    key_bytes, endpoint_id = self.backend.keygen_endpoint()
                except BunkerCliError as exc:
                    raise ClanError(str(exc)) from exc
                payload = json.dumps(
                    {
                        "endpoint_id": endpoint_id,
                        "secret_key": key_bytes.decode().strip(),
                    },
                    sort_keys=True,
                ).encode()
                self._put_coord(SecretCoord(ADMIN_HOSTKEYS_GROUP, machine), payload)

            identities = self._identities()
            existing = identities.get(machine)
            if existing is not None and existing[0] != endpoint_id:
                try:
                    self.backend.remove_identity(machine)
                except BunkerCliError as exc:
                    cache.identities = None
                    cache.acls.clear()
                    raise ClanError(str(exc)) from exc
                del identities[machine]
                cache.acls.clear()
                existing = None

            if existing is None:
                try:
                    self.backend.add_identity(machine, endpoint_id, service_admin=False)
                except BunkerCliError as exc:
                    cache.identities = None
                    cache.acls.clear()
                    raise ClanError(str(exc)) from exc
                identities[machine] = (endpoint_id, False)

            return key_bytes, endpoint_id

    def _prune_removed_admin_machines(self) -> None:
        cache = self._cache()
        if cache.admins_pruned:
            return
        allowed = {f"clan-admin-{m}" for m in self.config.admin_machines}
        identities = self._identities()
        admin_count = sum(1 for _, is_admin in identities.values() if is_admin)
        for name, (_, is_admin) in list(identities.items()):
            if not is_admin or not name.startswith("clan-admin-"):
                continue
            if name in allowed:
                continue
            if admin_count <= 1:
                break
            try:
                self.backend.remove_identity(name)
            except BunkerCliError as exc:
                cache.identities = None
                raise ClanError(str(exc)) from exc
            del identities[name]
            admin_count -= 1
        cache.admins_pruned = True

    def ensure_machine_identity(self, machine: str) -> str:
        with _STORE_LOCK:
            self._ensure_bootstrapped()
            self._prune_removed_admin_machines()
            identities = self._identities()
            existing = identities.get(machine)
            if existing is not None and machine in self._group_secrets(
                ADMIN_HOSTKEYS_GROUP
            ):
                return existing[0]
            _, endpoint_id = self.get_machine_identity_key(machine)
            return endpoint_id

    def _reconcile_group_readers(
        self,
        group: str,
        readers: Iterable[str],
        *,
        revoke_unlisted_machines: bool,
    ) -> None:
        with _STORE_LOCK:
            cfg = self._ensure_bootstrapped()
            cache = self._cache()
            wanted = set(readers)
            for machine in sorted(wanted):
                self.ensure_machine_identity(machine)

            acl = self._group_acl(group)
            identities = self._identities()

            for machine in sorted(wanted):
                current = acl.get(machine, "")
                if "r" not in current:
                    try:
                        self.backend.grant(group, machine, "r")
                    except BunkerCliError as exc:
                        cache.acls.pop(group, None)
                        raise ClanError(str(exc)) from exc
                    acl[machine] = "r"

            if revoke_unlisted_machines:
                for ident, perms in list(acl.items()):
                    if ident in wanted:
                        continue
                    is_admin = identities.get(ident, ("", False))[1]
                    if is_admin or ident == cfg.admin_name:
                        continue
                    if perms:
                        try:
                            self.backend.grant(group, ident, "none")
                        except BunkerCliError as exc:
                            cache.acls.pop(group, None)
                            raise ClanError(str(exc)) from exc
                        del acl[ident]

    @override
    def _set(
        self,
        generator: GeneratorId,
        name: str,
        value: bytes,
        policy: StoreRequest,
    ) -> list[Path]:
        self._ensure_bootstrapped()
        kind, key = placement_parts(generator)
        dep = deployed_coord(kind, key, generator.name, name)
        undep = undeployed_coord(kind, key, generator.name, name)

        if policy.deploy:
            self._delete_coord_if_present(undep)
            self._put_coord(dep, value)
            self._reconcile_group_readers(
                dep.group,
                policy.deploy,
                revoke_unlisted_machines=(kind == "shared"),
            )
        else:
            self._delete_coord_if_present(dep)
            self._put_coord(undep, value)

        return []

    @override
    def delete(self, generator: GeneratorId, name: str) -> Iterable[Path]:
        kind, key = placement_parts(generator)
        self._delete_coord_if_present(deployed_coord(kind, key, generator.name, name))
        self._delete_coord_if_present(undeployed_coord(kind, key, generator.name, name))
        return []

    @override
    def delete_store(self, machine: str) -> Iterable[Path]:
        if not self._is_initialized():
            return []
        with _STORE_LOCK:
            cache = self._cache()
            host_group = f"clan-host-{machine}"
            for sec_name in list(self._group_secrets(host_group).keys()):
                self._delete_coord_if_present(SecretCoord(host_group, sec_name))

            admin_prefix = f"host@{machine}@"
            for sec_name in list(self._group_secrets(ADMIN_VARS_GROUP).keys()):
                if sec_name.startswith(admin_prefix):
                    self._delete_coord_if_present(
                        SecretCoord(ADMIN_VARS_GROUP, sec_name)
                    )

            self._delete_coord_if_present(SecretCoord(ADMIN_HOSTKEYS_GROUP, machine))

            if machine in self._identities():
                try:
                    self.backend.remove_identity(machine)
                except BunkerCliError as exc:
                    cache.identities = None
                    cache.acls.clear()
                    raise ClanError(str(exc)) from exc
                del self._identities()[machine]
                cache.acls.clear()

        return []

    @override
    def health_check(
        self,
        machine: str,
        generators: Sequence[GeneratorStore],
        file_name: str | None = None,
    ) -> str | None:
        try:
            server_host, _, _, _ = self._read_nix_settings()
        except ClanError as exc:
            return str(exc)

        if file_name is None or not self._is_initialized():
            return None

        cache = self._cache()
        if cache.server_bootstrap_pending:
            return None

        try:
            for gen in generators:
                kind, key = placement_parts(gen.key)
                for file in gen.files:
                    if file.name != file_name or not file.secret:
                        continue
                    if (
                        self._locate_in_bunker(gen.key, file.name) is None
                        and self._legacy_sops_file(gen.key, file.name) is not None
                    ):
                        return (
                            f"legacy sops var {gen.name}/{file.name} is not migrated to "
                            "secret-bunker yet; run 'clan vars fix'"
                        )
                    if not file.deploy or file.needed_for not in ("users", "services"):
                        continue
                    coord = deployed_coord(kind, key, gen.name, file.name)
                    if coord.group in self._groups():
                        acl = self._group_acl(coord.group)
                        if "r" not in acl.get(machine, ""):
                            return f"machine '{machine}' lacks read grant on group '{coord.group}'"
        except ClanError as exc:
            if machine == server_host and "connecting to bunker" in str(exc):
                cache.server_bootstrap_pending = True
                log.info(
                    f"bunker.service is not reachable on {machine} yet; "
                    "skipping health check until switch starts it",
                )
                return None
            raise
        return None

    @override
    def fix(
        self,
        machine: str,
        generators: Sequence[GeneratorStore],
        file_name: str | None = None,
    ) -> None:
        cfg = self._ensure_bootstrapped()
        cache = self._cache()
        if cache.server_bootstrap_pending:
            return
        try:
            self.ensure_machine_identity(machine)
        except ClanError as exc:
            if machine == cfg.server_host and "connecting to bunker" in str(exc):
                cache.server_bootstrap_pending = True
                log.info(
                    f"bunker.service is not reachable on {machine} yet; "
                    "skipping vars fix until switch starts it",
                )
                return
            raise

        unmigrated: list[tuple[GeneratorId, str]] = []
        for gen in generators:
            for file in gen.files:
                if file_name and file.name != file_name:
                    continue
                if not file.secret:
                    continue
                if (
                    self._locate_in_bunker(gen.key, file.name) is None
                    and self._legacy_sops_file(gen.key, file.name) is not None
                ):
                    unmigrated.append((gen.key, file.name))

        if unmigrated:
            sops_env = _build_migration_sops_env(self.clan_dir, self._sops_decrypt_fn)
            for gen_id, var_name in unmigrated:
                self._import_legacy_sops_var(gen_id, var_name, sops_env)

        for gen in generators:
            kind, key = placement_parts(gen.key)
            for file in gen.files:
                if file_name and file.name != file_name:
                    continue
                if not file.secret or not file.deploy:
                    continue
                if file.needed_for not in ("users", "services"):
                    continue
                coord = deployed_coord(kind, key, gen.name, file.name)
                if coord.group in self._groups():
                    self._reconcile_group_readers(
                        coord.group,
                        [machine],
                        revoke_unlisted_machines=False,
                    )

    def _write_phase_files(
        self,
        generators: Sequence[GeneratorStore],
        output_dir: Path,
        phase: str,
    ) -> bool:
        wrote = False
        for gen in generators:
            for file in gen.files:
                if file.secret and file.deploy and file.needed_for == phase:
                    if not self.exists(gen.key, file.name):
                        continue
                    plaintext = self.get(gen.key, file.name)
                    target = output_dir / gen.key.rel_dir() / file.name
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.touch(mode=0o600)
                    target.write_bytes(plaintext)
                    target.chmod(file.mode)
                    wrote = True
        return wrote

    @override
    def populate_dir(
        self,
        generators: Sequence[GeneratorStore],
        machine: str,
        output_dir: Path,
        phases: list[str],
    ) -> None:
        cfg = self._ensure_bootstrapped()

        if "activation" in phases:
            for gen in generators:
                for file in gen.files:
                    if file.secret and file.deploy and file.needed_for == "activation":
                        msg = (
                            f"generator {gen.name}/{file.name} uses neededFor='activation', "
                            "which secret-bunker does not support"
                        )
                        raise ClanError(msg)

        if "partitioning" in phases:
            self.fix(machine, generators)
            self._write_phase_files(generators, output_dir, "partitioning")

        if "users" in phases or "services" in phases:
            key_bytes, _ = self.get_machine_identity_key(machine)
            self.fix(machine, generators)
            output_dir.mkdir(parents=True, exist_ok=True)

            key_file = output_dir / "identity.key"
            key_file.touch(mode=0o600)
            key_file.write_bytes(key_bytes)
            key_file.chmod(0o600)

            if machine == cfg.server_host and self._backend_override is None:
                try:
                    srv_bytes = load_server_key()
                except BunkerCliError as exc:
                    raise ClanError(str(exc)) from exc
                srv_file = output_dir / "server.key"
                srv_file.touch(mode=0o600)
                srv_file.write_bytes(srv_bytes)
                srv_file.chmod(0o600)

            if "users" in phases:
                self._write_phase_files(generators, output_dir / "users", "users")

    @override
    def get_upload_directory(self, machine: str) -> str:
        selector = (
            f'nixosConfigurations."{machine}".config.clan.core.vars.settings.'
            "secret-bunker.secretLocation"
        )
        return str(self.flake.select(selector))

    def _upload_server_key_if_missing(
        self,
        machine: str,
        host: Host,
        target_dir: str,
    ) -> None:
        if self._backend_override is not None:
            return
        remote_srv_key = f"{target_dir}/server.key"
        probe = host.run(["test", "-f", remote_srv_key], RunOpts(check=False))
        if probe.returncode == _SSH_CONNECTION_FAILURE:
            msg = f"SSH connection failed on {machine}: {probe.stderr.strip()}"
            raise ClanError(msg)
        if probe.returncode == 0:
            return

        try:
            srv_bytes = load_server_key()
        except BunkerCliError as exc:
            raise ClanError(str(exc)) from exc

        host.run(
            ["install", "-d", "-m", "0700", target_dir],
            RunOpts(check=True),
        )
        with TemporaryDirectory(
            prefix="bunker-srvkey-",
            dir=_runtime_base_dir(),
        ) as tmp:
            srv_file = Path(tmp) / "server.key"
            srv_file.touch(mode=0o600)
            srv_file.write_bytes(srv_bytes)
            srv_file.chmod(0o600)
            ssh_upload(host, srv_file, Path(remote_srv_key), file_mode=0o600)

    @override
    def upload(
        self,
        generators: Sequence[GeneratorStore],
        machine: str,
        host: Host,
        phases: list[str],
    ) -> None:
        cfg = self._ensure_bootstrapped()
        if "users" not in phases and "services" not in phases:
            return

        target_dir = self.get_upload_directory(machine)

        if machine == cfg.server_host:
            self._upload_server_key_if_missing(machine, host, target_dir)
            if self._backend_override is None:
                active = host.run(
                    ["systemctl", "is-active", "--quiet", "bunker.service"],
                    RunOpts(check=False),
                )
                if active.returncode != 0:
                    # first deploy on the bunker host before bunker.service exists:
                    # seed early-boot user files from legacy sops so switch starts bunker.service
                    if "users" in phases:
                        with TemporaryDirectory(
                            prefix="bunker-users-",
                            dir=_runtime_base_dir(),
                        ) as tmp:
                            users_dir = Path(tmp) / "users"
                            if self._write_phase_files(generators, users_dir, "users"):
                                ssh_upload(
                                    host,
                                    users_dir,
                                    Path(target_dir) / "users",
                                    file_mode=0o400,
                                )
                    log.info(
                        f"Seeded server.key on {machine}; after switch starts bunker.service, "
                        f"run 'clan vars fix' and 'clan vars upload {machine}'",
                    )
                    return

        endpoint_id = self.ensure_machine_identity(machine)
        self.fix(machine, generators)

        quoted_dir = shlex.quote(target_dir)
        force_reseal = os.environ.get("CLAN_BUNKER_RESEAL") == "1"
        check_cmd = (
            f"test -f {quoted_dir}/identity.cred && "
            f"test -f {quoted_dir}/endpoint-id && "
            f"[ \"$(tr -d '\\n' < {quoted_dir}/endpoint-id)\" = {shlex.quote(endpoint_id)} ] && "
            f"systemd-creds decrypt --name=identity.key {quoted_dir}/identity.cred /dev/null >/dev/null 2>&1"
        )
        already_sealed = False
        if not force_reseal:
            seal_probe = host.run(["sh", "-c", check_cmd], RunOpts(check=False))
            if seal_probe.returncode == _SSH_CONNECTION_FAILURE:
                msg = (
                    f"SSH connection failed while checking sealed identity on {machine}: "
                    f"{seal_probe.stderr.strip()}"
                )
                raise ClanError(msg)
            already_sealed = seal_probe.returncode == 0

        with TemporaryDirectory(
            prefix="bunker-upload-",
            dir=_runtime_base_dir(),
        ) as tmp:
            tmp_path = Path(tmp)
            if not already_sealed:
                key_bytes, _ = self.get_machine_identity_key(machine)
                host.run(
                    ["install", "-d", "-m", "0700", target_dir],
                    RunOpts(check=True),
                )
                key_file = tmp_path / "identity.key"
                key_file.touch(mode=0o600)
                key_file.write_bytes(key_bytes)
                key_file.chmod(0o600)
                ssh_upload(
                    host,
                    key_file,
                    Path(target_dir) / "identity.key",
                    file_mode=0o600,
                )
                reseal_cmd = (
                    "if [ -d /run/systemd/system ] && "
                    "systemctl cat bunker-creds-keygen.service >/dev/null 2>&1; then "
                    "systemctl restart bunker-creds-keygen.service && "
                    "systemctl try-restart bunker-creds.service; fi"
                )
                res = host.run(["sh", "-c", reseal_cmd], RunOpts(check=True))
                if res.returncode != 0:
                    msg = f"failed sealing bunker-creds identity on {machine}: {res.stderr.strip()}"
                    raise ClanError(msg)

            if "users" in phases:
                users_dir = tmp_path / "users"
                if self._write_phase_files(generators, users_dir, "users"):
                    ssh_upload(
                        host,
                        users_dir,
                        Path(target_dir) / "users",
                        file_mode=0o400,
                    )

        admin_user = cfg.admin_machines.get(machine)
        if admin_user:
            self._ensure_remote_admin_machine(machine, host, admin_user)

    def _ensure_remote_admin_machine(
        self,
        machine: str,
        host: Host,
        username: str,
    ) -> None:
        # Generate client.key directly on the target workstation (private key never
        # leaves the machine) and register only its public EndpointId as service-admin.
        quoted_user = shlex.quote(username)
        script = (
            "if ! command -v secret-bunker-iroh >/dev/null 2>&1; then exit 0; fi; "
            f"runuser -u {quoted_user} -- sh -c "
            '\'HOME="$(getent passwd "$1" | cut -d: -f6)" '
            "exec secret-bunker-iroh key generate client' _ "
            f"{quoted_user}"
        )
        res = host.run(["sh", "-c", script], RunOpts(check=False))
        if res.returncode == _SSH_CONNECTION_FAILURE:
            msg = f"SSH connection failed on {machine}: {res.stderr.strip()}"
            raise ClanError(msg)
        if res.returncode != 0:
            msg = f"failed generating admin key for {username}@{machine}: {res.stderr.strip()}"
            raise ClanError(msg)
        lines = [line.strip() for line in res.stdout.splitlines() if line.strip()]
        if lines:
            admin_endpoint_id = lines[-1]
        else:
            # First switch on a fresh machine before secret-bunker-iroh is installed:
            # generate a key and place it directly into ~<user>/.local/share/secret-bunker-iroh/client.key.
            home_res = host.run(
                [
                    "sh",
                    "-c",
                    f"getent passwd {quoted_user} | cut -d: -f6",
                ],
                RunOpts(check=True),
            )
            user_home = home_res.stdout.strip()
            if not user_home:
                msg = f"user {username!r} not found on {machine}"
                raise ClanError(msg)
            remote_dir = f"{user_home}/.local/share/secret-bunker-iroh"
            remote_key = f"{remote_dir}/client.key"
            exists_probe = host.run(["test", "-f", remote_key], RunOpts(check=False))
            if exists_probe.returncode == 0:
                log.info(
                    f"{remote_key} already exists on {machine} without secret-bunker-iroh on PATH; "
                    f"re-run 'clan vars upload {machine}' after switch to register it",
                )
                return
            try:
                key_bytes, admin_endpoint_id = self.backend.keygen_endpoint()
            except BunkerCliError as exc:
                raise ClanError(str(exc)) from exc
            host.run(
                [
                    "sh",
                    "-c",
                    f"install -d -m 0700 -o {quoted_user} {shlex.quote(remote_dir)}",
                ],
                RunOpts(check=True),
            )
            with TemporaryDirectory(
                prefix="bunker-adminkey-",
                dir=_runtime_base_dir(),
            ) as tmp:
                local_key = Path(tmp) / "client.key"
                local_key.touch(mode=0o600)
                local_key.write_bytes(key_bytes)
                local_key.chmod(0o600)
                ssh_upload(host, local_key, Path(remote_key), file_mode=0o600)
            host.run(
                [
                    "sh",
                    "-c",
                    f"chown {quoted_user}: {shlex.quote(remote_key)} && chmod 0600 {shlex.quote(remote_key)}",
                ],
                RunOpts(check=True),
            )
        identity_name = f"clan-admin-{machine}"
        with _STORE_LOCK:
            identities = self._identities()
            if any(v == (admin_endpoint_id, True) for v in identities.values()):
                return
            existing = identities.get(identity_name)
            if existing is not None:
                try:
                    self.backend.remove_identity(identity_name)
                except BunkerCliError as exc:
                    self._cache().identities = None
                    raise ClanError(str(exc)) from exc
                del identities[identity_name]
            try:
                self.backend.add_identity(
                    identity_name, admin_endpoint_id, service_admin=True
                )
            except BunkerCliError as exc:
                self._cache().identities = None
                raise ClanError(str(exc)) from exc
            identities[identity_name] = (admin_endpoint_id, True)
