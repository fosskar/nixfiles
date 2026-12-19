# local feature composition (`nixfiles.features`)

this repo composes system and user configuration through a repo-local `flake-parts` module (`lib/features.nix`) under the `nixfiles.*` namespace (`nixfiles.features`, `nixfiles.profiles`, `nixfiles.hosts`, `nixfiles.users`, `nixfiles.homes`), replacing `flake-parts.flakeModules.modules` (`flake.modules.<class>.<name>`) and clan's `importer` profile instances.

scope: covers `nixfiles.{features,hosts,users,homes}`, cross-host exports (homepage tiles, gatus endpoints, grafana dashboards and alert rules, authelia OIDC clients, and caddy vhosts), and the handoff boundary to `clan-core`. clan remains responsible for `vars` (`secret-bunker`), ssh/deployment commands, and multi-host stateful services in `inventory/` and `modules/clan-services/`.

## why replace `flake.modules`

the previous `flake.modules.<class>.<name>` layout (the `flake-parts.flakeModules.modules` dendritic convention) organized the repo class-first rather than feature-first:

- **split features and dual imports**: a feature touching both the OS and home-manager sat in two trees (`modules/nixos/` and `modules/home-manager/`) and had to be imported twice, once in `machines/<host>/configuration.nix` (or `users/<profile>/default.nix`) and again inside `home-manager.users.simon.imports`. files that co-located both (`workspace-client`, `workspace-host`, `llm`) still required two separate imports at every consumer.
- **clan `importer` glue for host profiles**: `inventory/profiles.nix` used clan's `importer` module and inventory tags to bundle NixOS modules (`base`, `server`, `workstation`, `laptop`), coupling basic module composition to clan inventory evaluation.
- **cross-host `nixosConfigurations` scraping**: `homepage` and `gatus` collectors looped over `self.nixosConfigurations` (filtering out `config.networking.hostName` to dodge infinite recursion) and forced full NixOS module evaluation of every machine in the flake whenever `nixbox` evaluated. non-gatus and non-homepage hosts also had to set `services.gatus` and `services.homepage-dashboard` options solely so `nixbox` could read them back out.
- **public output pollution and indirection**: every internal helper (`tuned-ppd`, `herdr-app`, `workstation`) was published on top-level `flake.modules.*`, and custom clan services wrote to `flake.modules."clan.service".<name>` only to be copied back into `clan.modules`.

## design

### schema

`lib/features.nix` declares `nixfiles.{profiles,features,users,hosts,homes,exports}` in `flake-parts` (also exposed at `flake.nixfiles` for inspection). the four composition collections:

1. **`nixfiles.features.<name>`**: a cross-class feature unit. feature modules live in `modules/features/`, and feature names use kebab-case matching their file or directory name (`nixfiles.features.stt-server` in `modules/features/services/stt-server.nix`).
   - `nixfiles.profiles.<name>` (`modules/profiles/`): machine profiles (`base`, `server`, `workstation`, `laptop`). `base` applies to every OS host (`base = false` opts out), and `hosts.<h>.profile = "workstation"` selects the host profile. toggleable capabilities (`zram`, `openssh`, `audit`, `printing`, `localsend`, `audio`, and others) live in `modules/features/`, and profiles enable them as defaults, so any host can disable one with `features.<name> = false;`.
   - nested sub-units: any feature or user can define nested sub-features (`nixfiles.features.gaming.steam`, `nixfiles.users.simon.workstation`). a sub-unit stays inactive until a target enables it in `includes` or `features`.
   - `includes`: attrset of dependent features (`includes.yubikey = true;`, `includes.gaming.steam = true;`). resolved as a DAG.
   - class slots (`lib.types.deferredModule`, defaulting to `{ }`): `nixos`, `darwin`, `wsl`, `systemManager`, `homeManager`, `hjem`. multiple files can define the same feature. `deferredModule` merges all contributions and preserves per-file locations in error traces.
   - `exports.<channel>`: producers exported across hosts (a static list or a `host: [ ... ]` function, merged as a list across contributing files). `gatus`, `homepage`, and `grafana` entries are pure data. `authelia` and `caddy` entries are deferred NixOS modules that the authelia and caddy hosts import.
   - `meta`: feature-owned shared data read by other modules, such as `nixfiles.features.llm.meta.{skills,souls}`, palettes and fonts on `nixfiles.features.theme.meta`, and connection data published by service features.
   - `optionPaths.<class>`: external option roots the feature declares for `nixos`, `darwin`, `systemManager`, `homeManager`, or `hjem` (such as `"preservation"`, `"programs.umbriel"`, `"local.llm"`, `"local.zfs"`). on targets where the feature is inactive, `lib/features.nix` declares each root with `lib.mkSinkUndeclaredOptions`, which accepts and discards definitions. third-party flake module imports stay inside their feature files, and consumers set those options directly without `options ?` guards.
   - `configure`: optional `arg: { ... }` function that takes feature arguments and returns feature attributes. the resolver calls it when a target sets `features.<name> = <arg>;` instead of `true` or `false`.

2. **`nixfiles.users.<user>`** (`modules/users/<user>/`): shared user defaults applied wherever `<user>` is present on a host or standalone home.
   - `features = { ... }`: attrset of features enabled for `<user>` across all hosts and standalone homes (such as `git`, `ssh`, `fish`).
   - `includes`: other features or user records included for `<user>`.
   - OS slices (`nixos` and the other class slots): user-level OS configuration for hosts where `<user>` is present.
   - `homeManager`, `hjem`: shared `deferredModule` slices for `<user>`.
   - nested sub-units: user variants (`nixfiles.users.simon.{workstation,workspace}`) defined directly on the user and selected with `hosts.<h>.users.<u>.profile = "workstation"`.

3. **`nixfiles.hosts.<host>`**: an OS target or addressed device (`machines/<host>/host.nix`, `openwrt/devices/<device>/host.nix`, or unmanaged appliances in `machines/devices.nix`). `machines/*.nix`, `machines/*/host.nix`, and `openwrt/devices/*/host.nix` are auto-loaded.
   - `system`: platform string (default `"x86_64-linux"`).
   - `class`: `"nixos"` (default), `"darwin"`, `"wsl"`, `"systemManager"`, `"openwrt"`, or `"device"`. `openwrt` and `device` hosts set `clan = false` and define only addresses.
   - `clan`: boolean (default `true` for `nixos` and `darwin` hosts, `false` for other classes). controls whether the resolved OS module hands off to `flake.clan.machines.<host>` or builds a standalone flake output directly.
   - `lan`, `lanInterface`, `srv`, `wan`, `wan6`: optional host addresses and the LAN interface, read directly as `nixfiles.hosts.<host>.*`.
   - `roaming`: boolean (default `false`). a roaming host is excluded from direct `nixfiles.lanAddress` dialing.
   - `base`: boolean, default `true` on OS hosts. applies `nixfiles.profiles.base`.
   - `profile`: machine profile name (`"workstation"`, `"server"`, `"laptop"`).
   - `features = { ... }`: typed submodule generated from `nixfiles.features`. `<name> = true;` enables a feature, `<name> = false;` disables one inherited from `base` or `profile`, and any other value is passed to `configure`. the generated options give `nixd` completion.
   - `nixos`, `darwin`, `wsl`, `systemManager`: host-local `deferredModule` overrides.
   - `exports.<channel>`: host-local export entries. a host also forwards here the exports of features that a clan service role imports on it, since those features are not in `hosts.<h>.features`.
   - `users.<user>`: per-host user assignment: `profile` (user variant), `classes` (default `[ "homeManager" ]`, also accepts `"hjem"`), `features = { ... }`, `homeManager`, `hjem`, and `receiveHostFeatures` (default `true`). the assignment allows the same OS account (`simon`) to receive a GUI workstation profile on `desktop` and `laptop` and a headless remote-workspace profile on `nixworker`, while keeping multi-user isolation when more than one user exists on a host.

4. **`nixfiles.homes.<name>`**: standalone home-manager target (such as `"simon@ubuntu"` on a non-NixOS machine), producing `flake.homeConfigurations.<name>`.
   - `system`, `username`, `homeDirectory`, `stateVersion`, `profile`, `features = { ... }`, `homeManager`.

### class routing and deduplication

consumers enable features (`features.gaming = true;`), never per-class module attributes. the resolver selects slices by target kind. on OS hosts, `hosts.<h>.users.<u>.classes` picks the user slice classes: `[ "homeManager" ]` by default, `[ "hjem" ]` or `[ "homeManager" "hjem" ]` to route `.hjem` slices to `hjem.users.<u>`:

| target                                  | OS slices evaluated                                                      | `homeManager` slice routing                                                                                                                                                                       |
| --------------------------------------- | ------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `hosts.<h>` (`class = "nixos"`)         | `.nixos` from host features and `hosts.<h>.users.*.features`             | host features route to `home-manager.users.<u>` for users with `receiveHostFeatures = true`; user features route only to `home-manager.users.<u>`; skipped entirely when `hosts.<h>.users == { }` |
| `hosts.<h>` (`class = "wsl"`)           | `.nixos` + `.wsl`                                                        | same per-user routing                                                                                                                                                                             |
| `hosts.<h>` (`class = "darwin"`)        | `.darwin`                                                                | same per-user routing                                                                                                                                                                             |
| `hosts.<h>` (`class = "systemManager"`) | `.systemManager`                                                         | none (unless paired with standalone `nixfiles.homes`)                                                                                                                                             |
| `homes.<n>` (standalone HM)             | none (`.nixos`, `.darwin`, `.wsl`, `.systemManager` are never evaluated) | `.homeManager` from `homes.<n>.features`                                                                                                                                                          |

every compiled per-class module sets `key = "nixfiles:feature:<name>:<class>"`. `lib.evalModules` deduplicates diamond `includes` natively by `key`. portable `.homeManager` definitions that optionally inspect NixOS state take `{ osConfig ? null, ... }:` so standalone `nixfiles.homes` builds without an enclosing OS evaluation.

### evaluation and cross-host exports

feature graph traversal, user routing, and `nixfiles.exports.<channel>` resolution run on pure Nix attrsets before `lib.evalModules` is called:

- building a standalone `nixfiles.homes.<name>` or a `clan = false` host evaluates only that target's `evalModules` fixpoint.
- `nixfiles.exports.{authelia,caddy,gatus,grafana,homepage}` aggregate feature and host export functions across `nixfiles.hosts` using host metadata (`host.lan`, `host.wan`, `nixfiles.domains`) without touching `self.nixosConfigurations`.
- for `clan = true` machines, clan's own distributed-service evaluator still couples machines that share clan service exports. keeping single-host features and host profiles in `nixfiles.features` rather than clan `importer` instances restricts that coupling to actual multi-host clan services.

### shared data and module arguments

- `lib/network.nix` defines `nixfiles.domains` (`local`, `public`, `acmeEmail`), `nixfiles.lanAddress`, and `nixfiles.netbirdHost`.
- `nixfiles` is passed to every module class (`flake-parts`, NixOS, home-manager, OpenWrt, inventory, clan services) through `_module.args` or `specialArgs`, so modules take `{ nixfiles, ... }:` instead of reading `self` or `config.flake`.
- OS modules also receive `host` (`host.name`, `host.lan`, `host.lanInterface`, `host.roaming`). home-manager and `hjem` modules receive `{ host, user }`.

### clan boundary

clan integration is a thin edge rather than a structural dependency of feature modules:

- feature files never reference clan unless configuring `clan.core.state` or reading a `clan.core.vars` generator path.
- for `clan = true` hosts, `features.nix` sets `flake.clan.machines.<host>` to the host's resolved module; clan continues to load `machines/<host>/{disko.nix,facter.json}`, `vars`, and `inventory/` instances.
- setting `clan = false` detaches a host from clan and instantiates it directly into `flake.nixosConfigurations`, `flake.darwinConfigurations`, or `flake.systemConfigs`, making throwaway VMs, WSL images, Darwin hosts, and non-clan machines cheap to add and test.
- reusable clan services in `modules/clan-services/` register directly under `flake.clan.modules.<name>` instead of routing through `flake.modules."clan.service"`.
- features and clan services are disjoint: a multi-host clan service keeps its private NixOS slices as `_*.nix` files inside `modules/clan-services/<service>/` instead of registering internal `nixfiles.features.*` entries, and may contribute cross-host entries to `nixfiles.exports`.

## rejected alternatives

- **keeping `flake-parts.flakeModules.modules` (dendritic pattern)**: retains the class-first split and dual NixOS + HM imports while exposing internal modules on `flake.modules` and tying the repo to unstable upstream dendritic conventions.
- **adopting `denful/den` directly**: `den` pioneered the right conceptual split (cross-class units, context routing, pure-data pipes) and inspired this design, but importing it hardcodes `den.aspects` / `den.hosts` / `den.policies` across every file in the repo and pulls in an effect/scope-graph framework built for arbitrary entity hierarchies and multiple home-manager alternatives (`hjem`, `nix-maid`). `nixfiles` uses ~10% of those capabilities. a local `nixpkgs.lib` composition module covers the exact routing needed here with our own `nixfiles.*` naming and zero exposure to upstream pipeline migrations or deprecations.
- **`denful/flake-aspects`**: transposes `flake.aspects.<name>.<class>` back into `flake.modules.<class>.<name>`. `flake.modules` and the `aspects` naming remain, and per-user routing, standalone home targets, and cross-host exports are still missing.
- **tree-wide `nixfiles.<feature>.enable` options**: importing every module into every host and gating config with `lib.mkIf` adds option/guard boilerplate to every file and forces every host build to evaluate all option declarations across the entire tree.

## accepted tradeoffs

- **local composition glue to maintain**: we own `lib/features.nix` instead of delegating to an upstream framework, trading community docs for full control and stability on top of standard `nixpkgs.lib` (`submodule`, `deferredModule`, module `key`).
- **no LSP go-to-definition on `nixfiles.features.<name>`**: attribute references resolve through `flake-parts` module merging rather than literal `./path.nix` imports, so finding a feature uses text search (`features.<name>`) instead of file-path links.

## repo wiring

- `lib/features.nix`: `nixfiles.{features,users,hosts,homes,exports}` schema, target resolvers, `machines/*.nix`, `machines/*/host.nix`, and `openwrt/devices/*/host.nix` loader, and `flake.clan.machines` / standalone output wiring.
- `lib/network.nix`: `nixfiles.{domains,lanAddress,netbirdHost}`.
- `lib/inspect.nix`: read-only `nixfiles.inspect` graph queries (`hosts`, `features`, `why`, `mermaid`), queried from the devshell with `nf`.
- `lib/secret-bunker.nix`: `secret-bunker` clan vars store wiring, `bunker` and `bunker-creds` host modules, and backup hook.
- `machines/<host>/host.nix`: per-machine `nixfiles.hosts.<host>` composition (profile, features, user variant assignment, network addresses).
- `machines/devices.nix`: unmanaged `class = "device"` appliance addresses and homepage tiles.
- `openwrt/devices/<device>/host.nix`: `class = "openwrt"` address data for the router and AP.
- `modules/clan-services/<service>/<service>.nix`: direct `flake.clan.modules.<service>` definitions.
