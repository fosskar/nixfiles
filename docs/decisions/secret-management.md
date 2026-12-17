# secret-bunker-iroh over sops-nix and agenix

this repo stores all runtime secrets in [secret-bunker-iroh](https://github.com/Mic92/secret-bunker-iroh) hosted on `nixbox`, wired into `clan vars` through a custom `secret-bunker` store backend ([`packages/clan-bunker-vars/`](../../packages/clan-bunker-vars/) and [`modules/flake-parts/vars-secret-bunker.nix`](../../modules/flake-parts/vars-secret-bunker.nix)). no encrypted secret files or `sops/` metadata live in git.

scope: how `clan vars` secrets are stored, synced to hosts, rotated, and recovered across the six-host fleet. public `vars/` (`secret = false`: ssh pubkeys, yggdrasil ips, tls certs, machine ids) remain in git because nixbot ci and local builds need them at eval time without bunker access.

## why we left sops-nix

`sops-nix` worked for a long time, but the public-repo + hardware-key workflow accumulated friction:

- **237 encrypted blobs and symlink trees in a public git repo.** every secret rotation, new service, or machine re-keying dirtied git history with `sops/` key metadata and `vars/**/secret` ciphertext, and keeping encrypted secrets in a public repo forever carries harvest-now-decrypt-later risk.
- **hardware-key plumbing across workstations.** decrypting sops files from headless `nixworker` required custom `clan-cli` patches (`_clan-cli-sops-age-key-cmd.patch`, `_clan-cli-pq-age-keygen.patch`), `age-plugin-yubikey`, `phonetpm`, and `gpg` solely for legacy `*-age.key` files.
- **no central revocation or key rotation.** revoking a lost host meant re-encrypting every shared secret file in git and redeploying every machine.
- **secrets coupled to nixos generations.** updating a secret required rebuilding and pushing a new nixos closure to `/nix/store` and running `sops-install-secrets`.

## why secret-bunker-iroh (and why keep clan)

the alternative considered alongside `secret-bunker-iroh` was dropping clan altogether (as mic92 did in favor of `ship` + `fleet.nix` + `bunker-apply`). we kept clan and wrote a native `clan.vars.settings.secretStore = "secret-bunker"` backend instead:

1. **zero secrets in git, same clan workflow.** `clan vars generate`, `clan vars fix`, `clan vars upload`, and `clan machines update` keep working unchanged; service modules still declare `clan.core.vars.generators.*` with zero bunker-specific boilerplate.
2. **agave compatibility.** keeping `clan.inventory`, public `vars/`, and `clan machines update` keeps the repo compatible with agave's repo mode.
3. **offline boot without sacrificing central control.** each host runs `bunker-creds`, which mirrors only its own authorized secrets into an encrypted local `/var/lib/bunker-creds/mirror.sqlite`. hosts boot and start services even if `nixbox` or the network is down, and resync automatically when `nixbox` comes back.
4. **real revocation.** removing an identity in `secret-bunker-iroh` immediately revokes it and rotates every affected group's data encryption key (dek).
5. **iroh transport.** connections authenticate directly by ed25519 `EndpointId` with post-quantum key exchange, direct lan addresses via `nixfiles.lanAddress` (`CLAN_BUNKER_ADDR`), and relay fallback for remote hosts like `gateway` and `laptop`.

## key model and design choices

- **separate `client.key` per admin workstation (`adminMachines`).** [`inventory/inventory.nix`](../../inventory/inventory.nix) lists `adminMachines = { desktop = "simon"; laptop = "simon"; nixworker = "simon"; }`. on `clan machines update` (or `clan vars upload`), each workstation generates its own `~/.local/share/secret-bunker-iroh/client.key` locally via `secret-bunker-iroh key generate client` (falling back to upload only on a fresh machine before the cli is installed), and only its public `EndpointId` is registered as `clan-admin-<machine>` (`service-admin`). removing a host from `adminMachines` automatically revokes its `clan-admin-<machine>` identity on the next `clan` run.
- **plain `client.key` for now (no age/yubikey wrapper).** `iroh` requires raw ed25519 private key bytes in memory and cannot delegate signing to `ssh-agent` or a yubikey smartcard. wrapping `client.key` with `age` + yubikey/`phonetpm` was tested first and dropped to keep daily workflow simple and match upstream `secret-bunker-iroh`.
- **`backup.age` and `server.key` stay offline in proton pass.** generated once during initial `nixbox` bootstrap, saved into proton pass, and deleted from `~/.local/share/secret-bunker-iroh/` on workstations. `server.key` lives on `nixbox` at `/var/lib/bunker-creds/server.key`; `backup.age` is only needed if `nixbox`'s disk dies and `bunker.sqlite` must be recovered.
- **no overrides on upstream systemd units.** `bunker.service`, `bunker-creds.service`, `bunker-creds.socket`, `bunker-creds-keygen.service`, and `bunker-file-*` run verbatim from upstream `secret-bunker-iroh`.
- **short `bunker-file-<10hex>` unit names + `SetCredential=bunker-group:`.** systemd passes `<16hex>/unit/<unit>/<cred>` over an abstract `AF_UNIX` socket whose `sun_path` is capped at 108 bytes on linux. long generator/file names hit `ENXIO` (`243/CREDENTIALS`) until unit names were shortened to a 10-char sha256 slug and per-machine secrets switched from `gen@file@clan-host-<host>` to `SetCredential=bunker-group:clan-host-<host>` with credential name `gen--file` (enforced by a `<= 107` byte eval assertion).
- **early-boot `users` password hashes.** `userborn.service` reads password hashes before `bunker-creds` starts, and adding `userborn` to `restartUnits` creates a `sysinit.target` / `basic.target` ordering cycle. `neededFor = "users"` files therefore live on disk under `/var/lib/bunker-creds/users/` (persisted `inInitrd = true` by `preservation`), are seeded during `upload`, and omit `restartUnits`.
- **service ordering on cold boot.** unlike `sops-install-secrets` (which populated `/run/secrets` in `sysinit.target`), `bunker-file-*` units run in `multi-user.target`. any service or init oneshot reading `/run/secrets/...` must appear in `restartUnits` on its generator file so it gets `After=bunker-file-<slug>.service`.

## alternatives

| criterion                      | secret-bunker-iroh + clan        | sops-nix + clan                | agenix                 | openbao / vault              | bunker-apply without clan        |
| ------------------------------ | -------------------------------- | ------------------------------ | ---------------------- | ---------------------------- | -------------------------------- |
| secrets in public git          | none                             | all (encrypted)                | all (encrypted)        | none                         | none                             |
| offline host boot              | yes (`mirror.sqlite`)            | yes (on disk)                  | yes (on disk)          | needs agent cache            | yes (`mirror.sqlite`)            |
| host revocation + dek rotation | automatic                        | manual re-encrypt + deploy     | manual re-key + deploy | manual / leases              | automatic                        |
| workstation key UX             | 1 local `client.key` per machine | yubikey/gpg/phonetpm + patches | ssh key                | oidc / token login           | 1 local `client.key` per machine |
| clan + agave compatibility     | yes                              | yes                            | no                     | custom glue                  | no (drops clan)                  |
| operational weight             | 1 rust binary on `nixbox`        | none                           | none                   | unseal, ha, tokens, policies | 1 rust binary                    |

## disaster recovery

- **workstation disk dies:** reinstall, run `clan machines update <workstation>` from any other admin machine (regenerates a fresh `client.key` and replaces `clan-admin-<workstation>`).
- **normal host disk dies (`gateway`, `nixworker`, `ha-green`, `desktop`, `laptop`):** reinstall with `clan machines install` / `update`; `clan` registers a fresh host identity and `bunker-creds` syncs all secrets back from `nixbox`.
- **`nixbox` disk dies:** other hosts keep running from their offline `mirror.sqlite` caches. reinstall `nixbox` with `server.key` from proton pass (keeps the same bunker `EndpointId`), restore `/var/backup/secret-bunker/bunker.sqlite` from borg (`clan.core.state.secret-bunker` snapshots via `VACUUM INTO` without `operational.key`), and run `secret-bunker-iroh recover` with `backup.age` from proton pass to mint a fresh operational key.

## accepted tradeoffs

- **`nixbox` is a single authoritative bunker.** if `nixbox` is down, existing hosts still boot and run from `mirror.sqlite`, but secret updates and new host enrollments wait until `nixbox` returns.
- **plaintext `client.key` on `adminMachines` (including `nixworker`).** any process running as `simon` on an admin workstation can query the bunker without a hardware-key touch. accepted for now in favor of simplicity; `nixbox` audit logs record every access and any workstation can be revoked by removing one line from `adminMachines`.
- **no automatic orphan secret pruning.** removing a generator from nix leaves its old secret in `nixbox` until deleted explicitly (same behavior as `clan` + `sops`).

## re-evaluate when

- `secret-bunker-iroh` merges `systemd` into `main` (drop `/systemd` from the flake input url in [`flake.nix`](../../flake.nix)).
- `iroh` or `secret-bunker-iroh` adds hardware-signer / `ssh-agent` support, or agent sandboxing on `nixworker` makes re-introducing yubikey/`phonetpm` protection on `client.key` worth the friction.
- `clan-core` gains a first-party secret-bunker vars backend that can replace [`packages/clan-bunker-vars/`](../../packages/clan-bunker-vars/).

## repo wiring

- [`modules/flake-parts/vars-secret-bunker.nix`](../../modules/flake-parts/vars-secret-bunker.nix): clan vars store extension, `services.bunker` on `nixbox`, `services.bunker-creds` on all hosts, `VACUUM INTO` borg backup hook, `clan-bunker-vars-tests` check
- [`packages/clan-bunker-vars/`](../../packages/clan-bunker-vars/): python `StoreBase` backend ([`store.py`](../../packages/clan-bunker-vars/clan_bunker_vars/store.py), [`bunker_cli.py`](../../packages/clan-bunker-vars/clan_bunker_vars/bunker_cli.py), [`mapping.py`](../../packages/clan-bunker-vars/clan_bunker_vars/mapping.py), [`tests/test_store.py`](../../packages/clan-bunker-vars/tests/test_store.py))
- [`inventory/inventory.nix`](../../inventory/inventory.nix): `secretStore = "secret-bunker"`, `host = "nixbox"`, `adminMachines`
- [`vars/secret-bunker.json`](../../vars/secret-bunker.json): public bunker metadata (`id`, `adminId`, `backupPubkey`)
- [`modules/features/boot/preservation/default.nix`](../../modules/features/boot/preservation/default.nix): `/var/lib/bunker-creds` persisted `inInitrd = true`
- [`modules/flake-parts/shells/devShells.nix`](../../modules/flake-parts/shells/devShells.nix): `clan-cli` `PYTHONPATH` + `CLAN_BUNKER_ADDR` direct lan discovery
