# nixfiles agent playbook

## rules

- declarative first; no manual drift
- no destructive remote actions unless explicit; do not run `clan machines update`, `reboot`, or `systemctl restart` by default
- avoid Nix `with`; use explicit attrs
- unless told otherwise, commit finished work and push it to `main`
- unused or unimported modules are ready-to-enable features, not dead code; never remove one only because nothing imports it
- in commit messages, PR and issue bodies, and comments, link GitHub issues and PRs as `https://redirect.github.com/<owner>/<repo>/(pull|issues)/<n>`; `github.com` URLs, `owner/repo#n`, and `#n` add a "mentioned this" event to the target

## architecture

- feature modules export reusable features through `flake.modules.<class>.<name>`
- imports are the primary enable mechanism; machine files and clan roles are composition edges
- keep imports unconditional; guard conditional configuration instead
- feature modules own related homepage, gatus, reverse proxy, grafana dashboard and alert, desktop shortcut, and window-rule integration
- collectors gather contributions; they are not broad roles or profiles
- search all contributors before editing an exported collector; one feature can have several contributors
- `modules/` and `inventory/` are auto-loaded by `import-tree`; an `_` prefix excludes a path
- `nflib.scanPaths ./. { }` loads directories and `.nix` files except `default.nix`, `flake-module.nix`, `configuration.nix`, `disko.nix`, and `home.nix`; an `_` prefix has no special meaning

Source routing:

- global service behavior: `modules/nixos/services/`
- home-manager features: `modules/home-manager/`
- host-local composition and hardware: `machines/<machine>/`
- common roles: `modules/nixos/common/`
- clan inventory and role assignment: `inventory/`
- reusable clan services: `modules/clan-services/<service>/<service>.nix`
- flake-level data and wiring: `modules/flake-parts/`
- local packages: `packages/<name>/package.nix`; exposed as flake package `<name>` and `pkgs.local.<name>`
- new service scaffold: `templates/service/`
- design decision records: `docs/decisions/`

Non-obvious areas:

- clan services export through `flake.modules."clan.service".<service>`; `modules/flake-parts/clan.nix` assigns that set to `clan.modules`
- `modules/flake-parts/hosts.nix` is the single source of machine IPs; read them as `self.hosts` or `flake-self.hosts` in NixOS, home-manager, and clan service modules, and `config.flake.hosts` in flake-parts and inventory modules
- `modules/llm/AGENTS.md` is the user-global agent instruction file installed for pi, omp, claude-code, codex, and opencode; it does not scope `modules/llm/`
- `modules/llm/` owns agent tooling, souls, and `pi-pack` wiring; both `pi` and `omp` contribute to `homeManager.llm` and install applicable `pi-pack` extensions
- `flake.llm.skills.<name>` and `flake.llm.souls.<name>` expose skills and souls to NixOS consumers such as Hermes
- a tool feature contributes its agent skill through the home-manager option `llm.externalSkills` in the module that installs the tool; `modules/llm/skills/default.nix` keeps only `nixbot-cli`, which the devshell installs
- OpenWrt configuration belongs in `openwrt/`, not on the device
- `modules/flakelet/` holds `flakeletNixbot`, a runtime-evaluated alternative to `flake.modules.nixos.nixbot`; import exactly one of the two

## clan

Clan owns inventory, tags, vars, and service role assignment. Host files own host-local composition and hardware or storage.

- inspect inventory and service definitions before using deployment or runtime commands for discovery
- prefer `clan.core.vars.generators`; keep service-specific secrets with the service
- the shared SMTP generator is `clan.core.vars.generators.smtp`
- machine IDs come from `inventory/inventory.nix`
- prefer `clan ssh <machine>` for inventory machines
- `clan ssh <machine> -c` takes an argv list; pipelines need `sh -c`

## service exposure

Services declare their own dashboard tile, health check, and reverse proxy defaults. Do not add a service registry. The `nixfiles.webServices` abstraction was rejected in 2026-07; keep hand-written per-module stanzas.

- non-homepage hosts can set `services.homepage-dashboard.services`; do not guard tiles on `services.homepage-dashboard.enable`
- non-gatus hosts can set `services.gatus.settings.endpoints`; do not guard endpoints on `services.gatus.enable`
- `modules/nixos/services/{homepage,gatus}/collector.nix` collects remote entries and excludes itself
- caddy has no cross-host collector; local routes use `services.caddy.virtualHosts.<host>.extraConfig`
- `*.nx3.eu` forward-auth uses `tinyauth` (`import tinyauth` in Caddy vhosts and `services.tinyauth.settings.APPS_*` for per-app ACLs), not Authelia directly
- public `*.fosskar.eu` ingress uses netbird-proxy on `gateway`, configured in the NetBird UI
- public targets go directly to `peer:appPort`; bind the service to `0.0.0.0` or the NetBird interface and keep `openFirewall = false`
- the NixOS firewall never sees `wt0` traffic: netbird inserts its own `accept` at the top of the input chain and filters the mesh with its own ACL table; do not add `wt0` firewall rules or `trustedInterfaces`
- see `docs/netbird-exposure.md` before changing public exposure

## domains

- `modules/flake-parts/domains.nix` defines `local = "nx3.eu"` and `public = "fosskar.eu"`
- NixOS, home-manager, and clan service modules use `self.domains` or `flake-self.domains`
- flake-parts and inventory modules use `config.flake.domains`
- there is no `config.domains`

## verification

- docs-only changes need no build
- evaluate simple option changes with `nix eval .#nixosConfigurations.<machine>.config.<option> --json`
- build structural module or import changes with `nix build .#nixosConfigurations.<machine>.config.system.build.toplevel`
- for several targets, use `nix develop -c nix-fast-build --skip-cached --flake .#checks.x86_64-linux.<attr>`; check names include `nixos-<machine>`, `package-<name>`, `devshell-<name>`, and `clan-service-manifests`

## sharp edges

- preservation makes root ephemeral; persist state explicitly under `preservation.preserveAt."/persist"`
- preservation machines get `secret-bunker` host credentials uploaded to `/persist/var/lib/bunker-creds`, so first installs can run with preservation enabled (`machines/README.md`)
- `secret-bunker` (`bunker-file-*`) runs in `multi-user.target`; any unit reading `/run/secrets/...` must appear in `restartUnits` on its generator file for boot ordering, except `neededFor = "users"` files (persisted under `/var/lib/bunker-creds/users/`, `root:root`, must omit `restartUnits`)
- keep `networking.hostId` stable on ZFS machines
- all mounted ZFS datasets must use `mountpoint=legacy` + `fileSystems` (never `zfsutil` or `boot.zfs.extraPools`); declare data-pool datasets through `nixfiles.zfs.datasets` and give services `RequiresMountsFor=`
- public NetBird mappings live in the UI; inspect them read-only in `/var/lib/netbird-server/store.db` on `gateway`
- `netbird expose` can expose a loopback service through a peer-created tunnel; permanent peer targets cannot use loopback
- clan machines offload builds through `nix-grpc-store` (`grpc://nixworker.s:50051`, mTLS from clan vars); the `remote-builder` module is unused but kept
- test builder use with `nix build nixpkgs#hello --no-link --option substitute false --max-jobs 0 -L`
- Harmonia cache options use `services.harmonia.cache.*`
- Grafana OIDC role mapping needs `groups` in `id_token`
- do not force `--build-host localhost` in shell wrappers
