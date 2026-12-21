import os
import subprocess
import tempfile
import unittest
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from clan_bunker_vars.bunker_cli import (
    BunkerCliError,
    bootstrap_bunker_state,
    default_data_dir,
    load_server_key,
)
from clan_bunker_vars.store import SecretStore, clear_process_caches
from clan_lib.errors import ClanError
from clan_lib.vars._types import (
    GeneratorId,
    PerMachine,
    Shared,
    StoreBase,
    StoreRequest,
)


@dataclass
class FakeVar:
    name: str
    secret: bool = True
    deploy: bool = True
    needed_for: str = "services"
    mode: int = 0o400


@dataclass
class FakeGenerator:
    key: GeneratorId
    files: list[FakeVar]
    machines: list[str] = field(default_factory=list)

    @property
    def name(self) -> str:
        return self.key.name

    @property
    def share(self) -> bool:
        return isinstance(self.key.placement, Shared)


class FakeFlake:
    def __init__(
        self, path: Path, admin_machines: dict[str, str] | None = None
    ) -> None:
        self.path = path
        self.admin_machines = admin_machines or {}

    def select(self, selector: str) -> Any:
        if selector.endswith("secret-bunker"):
            return {
                "host": "nixbox",
                "port": 4433,
                "adminName": "simon",
                "adminMachines": self.admin_machines,
            }
        if "secretLocation" in selector:
            return "/persist/var/lib/bunker-creds"
        if "relativeDirectory" in selector:
            return ""
        raise AssertionError(selector)


class InMemoryBunker:
    def __init__(self, admin_id: str) -> None:
        self.groups: dict[str, dict[str, tuple[bytes, int]]] = {}
        self.acls: dict[str, dict[str, str]] = {}
        self.identities: dict[str, tuple[str, bool]] = {"simon": (admin_id, True)}

    def list_groups(self) -> dict[str, str]:
        return dict.fromkeys(self.groups, "rwa")

    def create_group(self, group: str) -> None:
        self.groups.setdefault(group, {})
        self.acls.setdefault(group, {"simon": "rwa"})

    def list_secrets(self, group: str) -> dict[str, int]:
        return {k: v[1] for k, v in self.groups.get(group, {}).items()}

    def get_secret(self, group: str, name: str) -> bytes:
        return self.groups[group][name][0]

    def put_secret(
        self, group: str, name: str, value: bytes, expected_version: int
    ) -> int:
        cur = self.groups[group].get(name, (b"", 0))[1]
        if cur != expected_version:
            raise BunkerCliError("version mismatch")
        self.groups[group][name] = (value, cur + 1)
        return cur + 1

    def delete_secret(self, group: str, name: str, expected_version: int) -> None:
        if self.groups[group][name][1] != expected_version:
            raise BunkerCliError("version mismatch")
        del self.groups[group][name]

    def list_identities(self) -> dict[str, tuple[str, bool]]:
        return dict(self.identities)

    def add_identity(
        self, name: str, endpoint_id: str, *, service_admin: bool = False
    ) -> None:
        self.identities[name] = (endpoint_id, service_admin)

    def remove_identity(self, name: str) -> None:
        self.identities.pop(name, None)

    def get_acl(self, group: str) -> dict[str, str]:
        return dict(self.acls.get(group, {}))

    def grant(self, group: str, identity: str, perms: str) -> None:
        if perms == "none":
            self.acls.setdefault(group, {}).pop(identity, None)
        else:
            self.acls.setdefault(group, {})[identity] = perms

    def keygen_endpoint(self) -> tuple[bytes, str]:
        with tempfile.TemporaryDirectory() as td:
            key_file = Path(td) / "ep.key"
            out = subprocess.run(
                ["secret-bunker-iroh", "keygen-endpoint", "--out", str(key_file)],
                capture_output=True,
                text=True,
                check=True,
            )
            return key_file.read_bytes(), out.stdout.strip()


class SecretStoreTests(unittest.TestCase):
    def setUp(self) -> None:
        clear_process_caches()
        self.assertTrue(issubclass(SecretStore, StoreBase))
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self._old_env = {
            k: os.environ.get(k)
            for k in (
                "XDG_DATA_HOME",
                "XDG_RUNTIME_DIR",
            )
        }
        os.environ["XDG_DATA_HOME"] = str(self.root / "xdg-data")
        os.environ["XDG_RUNTIME_DIR"] = str(self.root / "xdg-run")
        (self.root / "xdg-run").mkdir()

    def tearDown(self) -> None:
        for k, v in self._old_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        self.tmp.cleanup()

    def test_bootstrap_and_store_workflow(self) -> None:
        # 1. real secret-bunker-iroh bootstrap
        bunker_id, admin_id, backup_pub = bootstrap_bunker_state()
        data_dir = default_data_dir()
        for name in ("client.key", "backup.age", "server.key"):
            self.assertTrue((data_dir / name).is_file())
        self.assertTrue(len(load_server_key()) > 32)

        # verify real `secret-bunker-iroh init` accepts the bootstrapped IDs
        op_key = self.root / "op.key"
        subprocess.run(
            ["secret-bunker-iroh", "keygen-age", "--out", str(op_key)],
            check=True,
            capture_output=True,
        )
        subprocess.run(
            [
                "secret-bunker-iroh",
                "init",
                "--db",
                str(self.root / "bunker.sqlite"),
                "--operational-key",
                str(op_key),
                "--backup-pubkey",
                backup_pub,
                "--admin-id",
                admin_id,
                "--admin-name",
                "simon",
            ],
            check=True,
            capture_output=True,
        )

        # 2. StoreBase set/get, populate_dir, and delete
        clan_dir = self.root / "clan"
        (clan_dir / "vars").mkdir(parents=True)
        (clan_dir / "vars" / "secret-bunker.json").write_text(
            f'{{"adminId": "{admin_id}", "backupPubkey": "{backup_pub}", "id": "{bunker_id}"}}\n'
        )
        bunker = InMemoryBunker(admin_id)
        store = SecretStore(
            FakeFlake(clan_dir, admin_machines={"laptop": "simon"}),
            backend=bunker,  # type: ignore[arg-type]
        )

        g_tok = GeneratorId("app", PerMachine("desktop"))
        store._set(
            g_tok,
            "token",
            b"secret-tok",
            StoreRequest(
                PerMachine("desktop"), deploy=["desktop"], machines=["desktop"]
            ),
        )
        self.assertEqual(store.get(g_tok, "token"), b"secret-tok")

        laptop_id = "b" * 64
        fake_host = type(
            "FakeHost",
            (),
            {
                "run": lambda _self, _cmd, _opts=None: subprocess.CompletedProcess(
                    [], 0, stdout=f"{laptop_id}\n", stderr=""
                )
            },
        )()
        store._ensure_remote_admin_machine("laptop", fake_host, "simon")  # type: ignore[arg-type]
        self.assertEqual(bunker.identities["clan-admin-laptop"], (laptop_id, True))

        bunker.identities["clan-admin-oldbox"] = ("c" * 64, True)
        clear_process_caches()
        store._prune_removed_admin_machines()
        self.assertNotIn("clan-admin-oldbox", bunker.identities)
        self.assertIn("clan-admin-laptop", bunker.identities)

        g_pw = GeneratorId("user-password", PerMachine("desktop"))
        store._set(
            g_pw,
            "hash",
            b"$y$j9T$hash",
            StoreRequest(
                PerMachine("desktop"), deploy=["desktop"], machines=["desktop"]
            ),
        )
        gens = [
            FakeGenerator(g_tok, [FakeVar("token")], ["desktop"]),
            FakeGenerator(g_pw, [FakeVar("hash", needed_for="users")], ["desktop"]),
        ]

        out_dir = self.root / "populated"
        store.populate_dir(gens, "desktop", out_dir, ["users", "services"])
        self.assertTrue((out_dir / "identity.key").is_file())
        self.assertEqual(
            (
                out_dir / "users" / "per-machine" / "desktop" / "user-password" / "hash"
            ).read_bytes(),
            b"$y$j9T$hash",
        )
        self.assertIsNone(store.health_check("desktop", gens, file_name="hash"))

        store.delete(g_tok, "token")
        self.assertFalse(store.exists(g_tok, "token"))

        with self.assertRaises(ClanError):
            store.populate_dir(
                [
                    FakeGenerator(
                        GeneratorId("bad", Shared()),
                        [FakeVar("x", needed_for="activation")],
                        ["desktop"],
                    )
                ],
                "desktop",
                self.root / "bad",
                ["activation"],
            )

    def test_fix_migrates_secret_on_deploy_toggle(self) -> None:
        admin_id = "a" * 64
        bunker_id = "1" * 64
        backup_pub = "age1test"
        clan_dir = self.root / "clan-migrate"
        (clan_dir / "vars").mkdir(parents=True)
        (clan_dir / "vars" / "secret-bunker.json").write_text(
            f'{{"adminId": "{admin_id}", "backupPubkey": "{backup_pub}", "id": "{bunker_id}"}}\n'
        )
        clear_process_caches()
        bunker = InMemoryBunker(admin_id)
        store = SecretStore(
            FakeFlake(clan_dir, admin_machines={}),
            backend=bunker,  # type: ignore[arg-type]
        )

        gen_id = GeneratorId("svc", PerMachine("desktop"))
        store._set(
            gen_id,
            "secret",
            b"orig-value",
            StoreRequest(PerMachine("desktop"), deploy=[], machines=["desktop"]),
        )
        self.assertIn("host@desktop@svc@secret", bunker.groups["clan-admin-vars"])

        deployed_gens = [
            FakeGenerator(gen_id, [FakeVar("secret", deploy=True)], ["desktop"])
        ]
        err = store.health_check("desktop", deployed_gens, file_name="secret")
        self.assertIsNotNone(err)

        store.fix("desktop", deployed_gens)
        self.assertEqual(store.get(gen_id, "secret"), b"orig-value")
        self.assertIn("svc--secret", bunker.groups["clan-host-desktop"])
        self.assertNotIn("host@desktop@svc@secret", bunker.groups["clan-admin-vars"])
        self.assertIn("r", bunker.acls["clan-host-desktop"].get("desktop", ""))
        self.assertIsNone(
            store.health_check("desktop", deployed_gens, file_name="secret")
        )

        undeployed_gens = [
            FakeGenerator(gen_id, [FakeVar("secret", deploy=False)], ["desktop"])
        ]
        err = store.health_check("desktop", undeployed_gens, file_name="secret")
        self.assertIsNotNone(err)

        store.fix("desktop", undeployed_gens)
        self.assertEqual(store.get(gen_id, "secret"), b"orig-value")
        self.assertIn("host@desktop@svc@secret", bunker.groups["clan-admin-vars"])
        self.assertNotIn("svc--secret", bunker.groups["clan-host-desktop"])
        self.assertIsNone(
            store.health_check("desktop", undeployed_gens, file_name="secret")
        )


if __name__ == "__main__":
    unittest.main()
