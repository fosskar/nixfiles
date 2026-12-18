<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/logo/banner-light.svg">
    <img src="docs/logo/banner-dark.svg" alt="nixfiles" height="44">
  </picture>
</h1>

personal nixos infrastructure managed with [clan-core](https://docs.clan.lol/). modules are feature-oriented: feature modules export reusable features through `nixfiles.features.<name>`, while hosts, users, and clan roles compose them into concrete systems. the repo covers host configuration, user environments, secrets, storage, networking, and self-hosted services.

## stack

- [clan-core](https://docs.clan.lol/) - machine inventory, secrets ([secret-bunker-iroh](docs/decisions/secret-management.md)), disk partitioning (disko), service roles and [clan-services](modules/clan-services/)
- [flake-parts](https://flake.parts/) - modular flake framework
- [home-manager](https://github.com/nix-community/home-manager) - user environments and desktop integration
- [preservation](https://github.com/nix-community/preservation) - opt-in state persistence with ephemeral roots; see [why preservation over impermanence](docs/decisions/state-persistence.md)
- openwrt home network declarative router/ap management

## layout

```
docs/             decision records, runbooks, and hardware notes
images/           installer and vm base images
inventory/        clan inventory: machines, tags, service instances and role assignment
lib/              feature composition engine, graph inspection, network schema, secret-bunker
machines/<name>/  host.nix, disko.nix, facter.json (unmanaged devices in machines/devices.nix)
modules/
  features/       nixos, home-manager, and hjem features: services, cli, desktop, hardware, boot, llm
  profiles/       machine profiles: base, server, workstation, laptop
  users/          shared user identities and variants (workstation, workspace)
  clan-services/  reusable clan services with roles and vars
  dev/            devshells, formatting, checks, ci effects
openwrt/          router and access point config, rendered to uci
overlays/         nixpkgs overlays (stable, small, and patched packages)
packages/         local packages, exposed as flake packages and pkgs.local.*
templates/        flake templates for new projects, modules, and clan services
vars/             public clan vars (pubkeys, certs, ips) and secret-bunker metadata
```

hosts, profiles, and users enable features through `features = { ... }`. feature modules declare their own dashboard tile, health check, reverse proxy route, and grafana dashboards and alerts, collected across hosts through `nixfiles.exports` without a central service registry.

## notable work

**composition**

- [cross-class feature engine](lib/features.nix) - single-file nixos, home-manager, and hjem features with typed `features = { ... }` selection, parametric `configure` arguments, `optionPaths` sinks, and pure cross-host exports; [why](docs/decisions/feature-composition.md)
- [graph queries (`nf`)](lib/inspect.nix) - inspect host composition, feature provenance, and mermaid diagrams over `iets eval` without evaluating nixos systems

**system & state**

- [zfs snapshot before every switch](modules/features/filesystems/zfs/preswitch-snapshot.nix) - a broken migration rolls back to the moment before the switch
- [ephemeral root](modules/features/boot/preservation/) - root rolled back on boot, state persisted explicitly through preservation
- [immutable /etc](modules/features/boot/immutable.nix) - `/etc` as an erofs overlay
- [snapshot-backed backups](modules/clan-services/snapshot-backup/) - filesystem snapshots as the source for borgbackup

**local llm & agents**

- [llama.cpp](modules/features/services/llama-cpp.nix) - local model router with pinned models; [model selection](docs/decisions/local-llama-model-selection.md)
- [hermes](modules/clan-services/hermes/) - hermes agents as clan service instances, each sealed in a [fencr](https://github.com/fosskar/fencr) microvm sandbox
- [agent tooling](modules/features/llm/) - coding agents configured from one place, with [pi-pack](https://github.com/fosskar/pi-pack)
- [remote workspace](modules/features/workspace/) - a headless dev host that uses the workstation's agents and browser through forwarded sockets

**build & ci**

- [nixbot](modules/features/services/nixbot/) ci with [scheduled effects](modules/dev/effects.nix) and an [updater pipeline](packages/updater/) that opens update prs
- [remote builds](modules/clan-services/nix-grpc-store/) over nix-grpc-store and self-hosted [binary caches](modules/clan-services/niks3/)

**network & security**

- [secret-bunker clan vars backend](packages/clan-bunker-vars/) - custom `clan vars` store backed by `secret-bunker-iroh` (zero secrets in git, encrypted offline mirrors on hosts); [why](docs/decisions/secret-management.md)
- [netbird](modules/clan-services/netbird/) - self-hosted overlay network and public ingress; [why netbird](docs/decisions/overlay-network.md)
- sso with authelia and lldap; [why](docs/decisions/sso-stack.md)
- [openwrt](openwrt/) - router and access points managed declaratively from nix
- yubikey as openpgp ssh key; [why](docs/decisions/yubikey-openpgp-ssh.md)

**observability**

- [monitoring](modules/clan-services/monitoring/) - metrics, logs, dashboards, and alerts as a clan service

**desktop**

- [umbriel](https://github.com/noctalia-dev/umbriel) with [noctalia-shell](https://github.com/noctalia-dev/noctalia-shell)
- [noctalia v5 plugins](modules/features/desktop/noctalia/plugins/) - luau plugins shipped straight from the repo as a local plugin source

**everything else**

- [self-hosted services](modules/features/services/)
- [local packages](packages/) - packages not in nixpkgs
- [templates](templates/) - flake templates

## ai

i work heavily with ai coding agents, in this repo and elsewhere, and i am open about it. i also try not to annoy anyone with ai slop: my agents follow [shared writing instructions](modules/features/llm/AGENTS.md), [ai-tells-lint](https://github.com/fosskar/ai-tells-lint) catches llm writing tells, and i review every change before it lands. commits written with an agent carry the linux kernel's `Assisted-by: LLM` trailer.

## decisions

notable migrations and tradeoffs get a decision record in [docs/decisions](docs/decisions/):

- [local feature composition over flake.modules and den](docs/decisions/feature-composition.md)
- [preservation over impermanence](docs/decisions/state-persistence.md)
- [openpgp card ssh key over fido2 and piv](docs/decisions/yubikey-openpgp-ssh.md)
- [github over codeberg](docs/decisions/code-forge.md)
- [netbird over tailscale and pangolin](docs/decisions/overlay-network.md)
- [authelia + lldap over pocket-id, kanidm, and the enterprise idps](docs/decisions/sso-stack.md)
- [caddy over nginx](docs/decisions/reverse-proxy.md)
- [opencloud over nextcloud + paperless](docs/decisions/personal-cloud.md)
- [local llama.cpp model selection](docs/decisions/local-llama-model-selection.md)
- [zfs: legacy mountpoints for every mounted dataset](docs/decisions/zfs.md)
- [secret-bunker-iroh over sops-nix and agenix](docs/decisions/secret-management.md)

## machines

topology, networks, and per-machine details are in [machines/README.md](machines/README.md).

| machine                          | type        | description                | specs                                                                                           |
| -------------------------------- | ----------- | -------------------------- | ----------------------------------------------------------------------------------------------- |
| [desktop](machines/desktop/)     | desktop     | daily driver workstation   | diy: ryzen 7 7800x3d, rx 7800xt, 32gb ddr5                                                      |
| [laptop](machines/laptop/)       | laptop      | remote work                | framework 13: ryzen ai 5 340, radeon 840m, 32gb                                                 |
| [nixbox](machines/nixbox/)       | home server | self-hosted services       | diy: ryzen 7 5700x, 64gb, nvidia rtx pro 4000 blackwell sff, 4x6tb + 2x960gb ssd, 2x16gb optane |
| [nixworker](machines/nixworker/) | home server | ci, remote builder, cache  | minisforum ms-a2: ryzen 9 9955hx, intel arc pro b50, 96gb ddr5                                  |
| [gateway](machines/gateway/)     | vps         | gw/reverse proxy (netbird) | hetzner cx23: 2vcpu, 4gb ram, 40gb ssd                                                          |
| [ha-green](machines/ha-green/)   | sbc         | home assistant             | home assistant green: rk3566 (aarch64), 4gb ram, 32gb emmc                                      |

## credits

- [badele nix-homelab](https://github.com/badele/nix-homelab)
- [denful den](https://github.com/denful/den)
- [fufexan dotfiles](https://github.com/fufexan/dotfiles)
- [mic92 dotfiles](https://github.com/Mic92/dotfiles)
- [NotAShelf nyx](https://github.com/notashelf/nyx)
- [pinpox nixos-config](https://github.com/pinpox/nixos)
- [ryan4yin nix-config](https://github.com/ryan4yin/nix-config)
- [sini nix-config](https://github.com/sini/nix-config)
