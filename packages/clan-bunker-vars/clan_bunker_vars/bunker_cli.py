import os
import subprocess
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

from .mapping import PLACEHOLDER_BUNKER_ID


class BunkerCliError(RuntimeError):
    pass


@dataclass(frozen=True)
class BunkerConfig:
    bunker_id: str
    addrs: list[str]
    server_host: str
    port: int
    admin_name: str
    admin_machines: dict[str, str] = field(default_factory=dict)


def default_data_dir() -> Path:
    xdg = os.environ.get("XDG_DATA_HOME")
    base = Path(xdg) if xdg else (Path.home() / ".local" / "share")
    return base / "secret-bunker-iroh"


def _runtime_base_dir() -> Path | None:
    runtime_root = os.environ.get("XDG_RUNTIME_DIR")
    if runtime_root and Path(runtime_root).is_dir():
        return Path(runtime_root)
    shm = Path("/dev/shm")
    if shm.is_dir():
        return shm
    return None


def _run_keygen(binary: str, subcmd: str, out_path: Path) -> str:
    proc = subprocess.run(
        [binary, subcmd, "--out", str(out_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        msg = f"{subcmd} failed: {proc.stderr.strip()}"
        raise BunkerCliError(msg)
    out_path.chmod(0o600)
    return proc.stdout.strip()


def bootstrap_bunker_state(
    binary: str = "secret-bunker-iroh",
) -> tuple[str, str, str]:
    """Generate client.key, backup.age, and server.key in XDG_DATA_HOME."""
    data_dir = default_data_dir()
    data_dir.mkdir(parents=True, exist_ok=True)
    data_dir.chmod(0o700)

    admin_id = _run_keygen(binary, "keygen-endpoint", data_dir / "client.key")
    backup_pubkey = _run_keygen(binary, "keygen-age", data_dir / "backup.age")
    bunker_id = _run_keygen(binary, "keygen-endpoint", data_dir / "server.key")
    return bunker_id, admin_id, backup_pubkey


def resolve_client_key() -> Path:
    env_key = os.environ.get("CLAN_BUNKER_KEY_FILE")
    if env_key:
        path = Path(env_key).expanduser()
        if not path.is_file():
            msg = f"CLAN_BUNKER_KEY_FILE does not exist: {path}"
            raise BunkerCliError(msg)
        return path

    key_path = default_data_dir() / "client.key"
    if key_path.is_file():
        return key_path

    msg = (
        f"missing bunker admin key at {key_path}; "
        f"generate one with: secret-bunker-iroh keygen-endpoint --out {key_path}"
    )
    raise BunkerCliError(msg)


def load_server_key() -> bytes:
    srv_key = default_data_dir() / "server.key"
    if srv_key.is_file():
        return srv_key.read_bytes().strip() + b"\n"
    msg = f"missing bunker server key at {srv_key}"
    raise BunkerCliError(msg)


def _clean_perms(perms_bracket: str) -> str:
    return "".join(ch for ch in perms_bracket if ch in "rwa")


class CliBunkerBackend:
    def __init__(
        self,
        config: BunkerConfig,
        binary: str = "secret-bunker-iroh",
    ) -> None:
        self.config = config
        self.binary = binary

    def _effective_addrs(self) -> list[str]:
        env_addrs = os.environ.get("CLAN_BUNKER_ADDR", "").strip()
        if env_addrs:
            return [a.strip() for a in env_addrs.split(",") if a.strip()]
        return list(self.config.addrs)

    def _base_client_cmd(self) -> list[str]:
        if not self.config.bunker_id or self.config.bunker_id == PLACEHOLDER_BUNKER_ID:
            msg = "bunker id is uninitialized"
            raise BunkerCliError(msg)
        cmd = [
            self.binary,
            "client",
            "--key",
            str(resolve_client_key()),
            "--server",
            self.config.bunker_id,
        ]
        for addr in self._effective_addrs():
            cmd.extend(["--server-addr", addr])
        return cmd

    def _run_client(
        self,
        args: list[str],
        *,
        stdin: bytes | None = None,
    ) -> subprocess.CompletedProcess[bytes]:
        cmd = [*self._base_client_cmd(), *args]
        proc = subprocess.run(cmd, input=stdin, capture_output=True, check=False)
        if proc.returncode != 0:
            stderr = proc.stderr.decode(errors="replace").strip()
            msg = f"bunker command {' '.join(args)} failed (exit {proc.returncode}): {stderr}"
            raise BunkerCliError(msg)
        return proc

    def list_groups(self) -> dict[str, str]:
        proc = self._run_client(["list-groups"])
        groups: dict[str, str] = {}
        for line in proc.stdout.decode().splitlines():
            if not line.strip():
                continue
            name, perms_bracket = line.split("\t", 1)
            groups[name] = _clean_perms(perms_bracket)
        return groups

    def create_group(self, group: str) -> None:
        self._run_client(["create-group", group])

    def list_secrets(self, group: str) -> dict[str, int]:
        proc = self._run_client(["ls", "--group", group])
        secrets: dict[str, int] = {}
        for line in proc.stdout.decode().splitlines():
            if not line.strip():
                continue
            name, ver = line.split("\t", 1)
            secrets[name] = int(ver.removeprefix("v"))
        return secrets

    def get_secret(self, group: str, name: str) -> bytes:
        proc = self._run_client(["get", "--quiet", "--group", group, "--name", name])
        return proc.stdout

    def put_secret(
        self,
        group: str,
        name: str,
        value: bytes,
        expected_version: int,
    ) -> int:
        proc = self._run_client(
            [
                "put",
                "--group",
                group,
                "--name",
                name,
                "--expected-version",
                str(expected_version),
            ],
            stdin=value,
        )
        out = proc.stdout.decode().strip()
        return int(out.removeprefix("version ").strip())

    def delete_secret(self, group: str, name: str, expected_version: int) -> None:
        self._run_client(
            [
                "delete",
                "--group",
                group,
                "--name",
                name,
                "--expected-version",
                str(expected_version),
            ],
        )

    def list_identities(self) -> dict[str, tuple[str, bool]]:
        proc = self._run_client(["list-identities"])
        identities: dict[str, tuple[str, bool]] = {}
        for line in proc.stdout.decode().splitlines():
            if not line.strip():
                continue
            parts = line.split("\t")
            name = parts[0]
            endpoint_id = parts[1]
            is_admin = len(parts) > 2 and parts[2] == "service-admin"
            identities[name] = (endpoint_id, is_admin)
        return identities

    def add_identity(
        self,
        name: str,
        endpoint_id: str,
        *,
        service_admin: bool = False,
    ) -> None:
        args = ["add-identity", "--name", name, "--id", endpoint_id]
        if service_admin:
            args.append("--service-admin")
        self._run_client(args)

    def remove_identity(self, name: str) -> None:
        self._run_client(["remove-identity", name])

    def get_acl(self, group: str) -> dict[str, str]:
        proc = self._run_client(["acl", "--group", group])
        acl: dict[str, str] = {}
        for line in proc.stdout.decode().splitlines():
            if not line.strip():
                continue
            ident, perms = line.split("\t", 1)
            cleaned = _clean_perms(perms)
            if cleaned:
                acl[ident] = cleaned
        return acl

    def grant(self, group: str, identity: str, perms: str) -> None:
        self._run_client(
            ["grant", "--group", group, "--identity", identity, "--perms", perms],
        )

    def keygen_endpoint(self) -> tuple[bytes, str]:
        with tempfile.TemporaryDirectory(
            prefix="bunker-keygen-",
            dir=_runtime_base_dir(),
        ) as tmp:
            key_path = Path(tmp) / "endpoint.key"
            endpoint_id = _run_keygen(self.binary, "keygen-endpoint", key_path)
            return key_path.read_bytes(), endpoint_id
