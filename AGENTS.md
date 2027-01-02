# nixfiles agent playbook

## rules

- declarative first; no manual drift
- no destructive remote actions unless explicit; do not run `clan machines update`, `reboot`, or `systemctl restart` by default
- avoid Nix `with`; use explicit attrs
- unless told otherwise, commit finished work and push it to `main`
- unused or unimported modules are ready-to-enable features, not dead code; never remove one only because nothing imports it
- in commit messages, PR and issue bodies, and comments, link GitHub issues and PRs as `https://redirect.github.com/<owner>/<repo>/(pull|issues)/<n>`; `github.com` URLs, `owner/repo#n`, and `#n` add a “mentioned this” event to the target

## architecture

- feature modules export reusable features through `nixfiles.features.<name>` (`lib/features.nix`, see `docs/decisions/feature-composition.md`)
- feature names use kebab-case matching their file or directory name (`nixfiles.features.stt-server` in `modules/features/services/stt-server.nix`)
- `nixfiles.hosts.<machine>` (`machines/<machine>/host.nix`), imports, and clan roles are composition edges
- keep imports unconditional; guard conditional configuration instead
- feature modules own related homepage, gatus, reverse proxy, grafana dashboard and alert, desktop shortcut, and window-rule integration
- collectors gather contributions; they are not broad roles or profiles
- search all contributors before editing an exported collector; one feature can have several contributors
- `modules/` and `inventory/` are auto-loaded by `import-tree`; an `_` prefix excludes a path
- a unit is either a feature (`modules/features/`) or a clan service (`modules/clan-services/`), never both; clan-service-only NixOS slices are `_*.nix` files in `modules/clan-services/<service>/`

Source routing:

- features (services, llm, cli, desktop, boot, hardware, and the rest): `modules/features/<area>/`
- machine profiles (`nixfiles.profiles.{base,server,workstation,laptop}`): `modules/profiles/`
- shared user identities and per-user variants (`nixfiles.users.<user>.<variant>`, such as `workstation` and `workspace`): `modules/users/`
- host-local composition and hardware: `machines/<machine>/`
- clan inventory and role assignment: `inventory/`
- reusable clan services: `modules/clan-services/<service>/<service>.nix`
- composition engine, network schema, and secret-bunker integration: `lib/`
- devshells, formatting, checks, and ci effects: `modules/dev/`
- local packages: `packages/<name>/package.nix`; exposed as flake package `<name>` and `pkgs.local.<name>`
- new service scaffold: `templates/service/`
- design decision records: `docs/decisions/`

Non-obvious areas:

- clan services export directly through `flake.clan.modules.<service>`
- machine and device IPs live on `nixfiles.hosts.<name>.{lan,lanInterface,srv,wan,wan6}`: NixOS hosts in `machines/<machine>/host.nix` (`class = "nixos"`, `clan = true`), OpenWrt hosts in `openwrt/devices/{router,ap}/host.nix` (`class = "openwrt"`, `clan = false`), and unmanaged hardware appliances in `machines/devices.nix` (`class = "device"`, `clan = false`)
- setting `lan` makes `nixfiles.profiles.base` configure static LAN networking: through NetworkManager on workstations, and on `lanInterface` on hosts without NetworkManager
- `lib/network.nix` defines `nixfiles.domains`, `nixfiles.lanAddress`, and `nixfiles.netbirdHost`
- every module context (`flake-parts`, NixOS, home-manager, OpenWrt, inventory, clan services) receives `nixfiles` as a module argument; OS modules also receive `host` (`host.lan`, `host.lanInterface`, `host.roaming`, `host.name`), and home-manager and Hjem modules receive `host` and `user`
- `modules/features/llm/AGENTS.md` is the user-global agent instruction file installed for pi, omp, claude-code, codex, and opencode; it does not scope `modules/features/llm/`
- `modules/features/llm/` owns agent tooling, souls, and `pi-pack` wiring; both `pi` and `omp` contribute to `nixfiles.features.llm` and install applicable `pi-pack` extensions
- feature-owned shared metadata is defined on `nixfiles.features.<name>.meta`: `nixfiles.features.llm.meta.{skills,souls}` exposes skills and souls to consumers such as Hermes, `nixfiles.features.theme.meta` (`modules/features/desktop/theme.nix`) exposes palettes and fonts, and service features publish shared connection data on `.meta`
- a tool feature contributes its agent skill through the home-manager option `local.llm.externalSkills` in the module that installs the tool; `modules/features/llm/skills/default.nix` keeps only `nixbot-cli`, which the devshell installs
- OpenWrt configuration belongs in `openwrt/`, not on the device
- `nixfiles.features.<name>.optionPaths.{nixos,darwin,systemManager,homeManager,hjem}` declares external option roots (`"preservation"`, `"programs.umbriel"`, `"local.llm"`, `"local.zfs"`); `lib/features.nix` stubs them with `lib.mkSinkUndeclaredOptions` on targets where the feature is inactive, so other features set them directly without `options ?` guards
- `nixfiles.*` is reserved for the flake-parts composition schema and module argument; repo-local cross-feature NixOS and Home Manager options use `local.*` (matching `pkgs.local.*`, such as `local.zfs.datasets`, `local.traefik.localPlugins`, `local.llm.externalSkills`), and standalone local daemon modules without an upstream Nixpkgs module use `services.<kebab-name>`
- a feature that accepts feature arguments defines `configure = arg: { ... };`; set the argument directly in the `features = { ... }` attrset (`power.tuned = "ppd";`, `zfs.arcMaxBytes = ...;`, `displays = { ... };`), enable a feature without arguments with `<name> = true;`, and disable one, including one inherited from `base` or `profile`, with `<name> = false;`
- features and users can define nested sub-units (`nixfiles.features.gaming.steam`, `nixfiles.users.simon.workstation`); enable a sub-feature with `features.gaming.steam = true;` and select a user variant with `users.<user>.profile = "workstation";`
- `nixfiles.profiles.base` applies to every OS host (`base = false;` opts out); features define `.hjem` slices next to `.homeManager`, and `users.<user>.classes` selects which slices a user receives

## clan

Clan owns inventory, tags, vars, and service role assignment. Host files own host-local composition and hardware or storage.

- inspect inventory and service definitions before using deployment or runtime commands for discovery
- prefer `clan.core.vars.generators`; keep service-specific secrets with the service
- the shared SMTP generator is `clan.core.vars.generators.smtp`
- machine IDs come from `inventory/inventory.nix`
- prefer `clan ssh <machine>` for inventory machines
- `clan ssh <machine> -c` takes an argv list; pipelines need `sh -c`

## service exposure

Services declare their own dashboard tile, health check, and reverse proxy defaults. Do not add a service registry. The `nixfiles.webServices` abstraction was rejected in 2026-07. Keep hand-written per-module stanzas.

- `nixfiles.features.<name>.exports.{homepage,gatus,authelia,caddy,grafana}` exports cross-host contributions; hosts forward the exports of features that clan services run on them through `nixfiles.hosts.<machine>.exports`
- `homepage`, `gatus`, and `grafana` hold pure data (dashboard tiles, health checks, dashboards and alert rules) consumed by `modules/features/services/{homepage,gatus}/collector.nix` and `modules/clan-services/monitoring/_collector.nix`
- clan services can also contribute cross-host entries directly to `nixfiles.exports.<channel>`
- `authelia` and `caddy` hold deferred NixOS modules imported by `modules/features/services/authelia.nix` and `modules/features/services/caddy/caddy.nix` for cross-host OIDC clients and reverse-proxy vhosts; local routes on the Caddy host still set `services.caddy.virtualHosts.<host>.extraConfig` directly
- `*.nx3.eu` forward-auth uses `tinyauth` (`import tinyauth` in Caddy vhosts and `services.tinyauth.settings.APPS_*` for per-app ACLs), not Authelia directly
- public `*.fosskar.eu` ingress uses netbird-proxy on `gateway`, configured in the NetBird UI
- public targets go directly to `peer:appPort`; bind the service to `0.0.0.0` or the NetBird interface and keep `openFirewall = false`
- the NixOS firewall never sees `wt0` traffic: netbird inserts its own `accept` at the top of the input chain and filters the mesh with its own ACL table; do not add `wt0` firewall rules or `trustedInterfaces`
- see `docs/netbird-exposure.md` before changing public exposure

## domains

- `lib/network.nix` defines `nixfiles.domains` (`local = "nx3.eu"`, `public = "fosskar.eu"`, `acmeEmail`)
- all module contexts read `nixfiles.domains` via `{ nixfiles, ... }:`
- there is no `config.domains`

## verification

- docs-only changes do not need a build
- query host composition, feature provenance, and Mermaid graphs without evaluating NixOS systems through `nixfiles.inspect` (`lib/inspect.nix`) or the devshell `nf` CLI: `nf hosts`, `nf host <m>`, `nf where <feature>`, `nf why <m> <feature>`, `nf mermaid [m]`
- evaluate simple option changes with `nix eval .#nixosConfigurations.<machine>.config.<option> --json`
- build structural module or import changes with `nix build .#nixosConfigurations.<machine>.config.system.build.toplevel`
- for several targets, use `nix develop -c nix-fast-build --skip-cached --flake .#checks.x86_64-linux.<attr>`; check names include `nixos-<machine>`, `package-<name>`, `devshell-<name>`, and `clan-service-manifests`

## sharp edges

- preservation makes root ephemeral; persist state explicitly under `preservation.preserveAt."/persist"`
- preservation machines get `secret-bunker` host credentials uploaded to `/persist/var/lib/bunker-creds`, so first installs can run with preservation enabled (`machines/README.md`)
- `secret-bunker` (`bunker-file-*`) runs in `multi-user.target`; any unit reading `/run/bunker-files/...` must appear in `restartUnits` on its generator file for boot ordering, except `neededFor = "users"` files (persisted under `/var/lib/bunker-creds/users/`, `root:root`, must omit `restartUnits`)
- keep `networking.hostId` stable on ZFS machines
- all mounted ZFS datasets must use `mountpoint=legacy` + `fileSystems` (never `zfsutil` or `boot.zfs.extraPools`); declare data-pool datasets through `local.zfs.datasets` and give services `RequiresMountsFor=`
- public NetBird mappings live in the UI; inspect them read-only in `/var/lib/netbird-server/store.db` on `gateway`
- `netbird expose` creates an ephemeral peer target: like permanent peer targets it cannot reach loopback, so bind the wt0 IP; root may run it without an owner on the profile
- clan machines offload builds through `nix-grpc-store` (port `50051`, mTLS from clan vars; prefers LAN IP, then NetBird `nixworker.nb.fosskar.eu`, then Yggdrasil `nixworker.s`)
- test builder use with `nix build nixpkgs#hello --no-link --option substitute false --max-jobs 0 -L`
- Harmonia cache options use `services.harmonia.cache.*`
- Grafana OIDC role mapping needs `groups` in `id_token`
- do not force `--build-host localhost` in shell wrappers
