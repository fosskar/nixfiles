# machines

all machines except nixworker use [preservation](../docs/decisions/state-persistence.md) (ephemeral root, opt-in state persistence).

## configuration model

machine configs are composition edges: `machines/<machine>/host.nix` sets `nixfiles.hosts.<machine>` with a `profile = "..."`, a `features = { ... }` attrset, per-host `users.<user>` assignments, and host-local overrides (see [feature-composition](../docs/decisions/feature-composition.md)), alongside `disko.nix`, `facter.json`, and clan inventory roles.

### secrets and rollback

rollback wipes root on every boot, so `lib/secret-bunker.nix` sets `clan.core.vars.settings.secret-bunker.secretLocation` to `/persist/var/lib/bunker-creds` on preservation hosts (and preservation bind-mounts `/var/lib/bunker-creds` in initrd). `clan machines install` and `clan machines update` upload the host identity key and early-boot user files there, so a machine can be installed with preservation enabled from the start.

---

## topology

```mermaid
flowchart TB
  internet((internet))
  storagebox[(hetzner storage box)]

  subgraph hetzner
    gateway["gateway<br/>traefik, crowdsec<br/>netbird server + proxy<br/>iroh-relay"]
  end

  subgraph home["home (openwrt)"]
    subgraph lan["lan 192.168.10.0/24"]
      desktop
      laptop
      ha-green["ha-green<br/>home assistant<br/>mosquitto, zigbee2mqtt"]
    end
    subgraph srv["srv 192.168.20.0/24"]
      nixbox["nixbox<br/>caddy, authelia + lldap<br/>self-hosted services<br/>monitoring, llama.cpp"]
      nixworker["nixworker<br/>nixbot, remote builder<br/>harmonia, niks3"]
    end
  end

  internet -->|"*.fosskar.eu"| gateway
  gateway -->|netbird proxy| nixbox
  gateway -->|netbird proxy| nixworker
  gateway -->|netbird proxy| ha-green
  desktop & laptop & gateway & ha-green -.->|builds| nixworker
  nixbox <-->|garage, ggml rpc| nixworker
  nixbox & nixworker & gateway & ha-green -->|borgbackup| storagebox
```

all machines join netbird and yggdrasil; nixbox and nixworker route the home lan for netbird peers. local services are served by caddy on nixbox under `*.nx3.eu`; public exposure is configured in the netbird ui, see [netbird-exposure](../docs/netbird-exposure.md).

---

## networking

### IP allocation scheme

| range       | purpose                                          |
| ----------- | ------------------------------------------------ |
| `.1-.99`    | network infra (router, APs, switches, KVMs)      |
| `.100-.199` | personal devices (workstations, laptops, phones) |
| `.200-.255` | servers                                          |

### static IPs

source of truth: `nixfiles.hosts.<name>.{lan,srv,wan,wan6}` in `machines/<machine>/host.nix`, `machines/devices.nix`, and `openwrt/devices/<device>/host.nix`.
`nixfiles.profiles.base` (from `lan` and `lanInterface`), `host.nix`, the `internet` inventory instance, and feature
modules all read `nixfiles.hosts` directly. this table is a derived copy, so update `host.nix` first.

| machine   | IP               | method                               |
| --------- | ---------------- | ------------------------------------ |
| desktop   | `192.168.10.100` | NixOS static, no DHCP                |
| ha-green  | `192.168.10.50`  | NixOS static, no DHCP                |
| laptop    | `192.168.10.150` | NixOS static + DHCP (roaming laptop) |
| nixbox    | `192.168.20.200` | NixOS static, no DHCP                |
| nixworker | `192.168.20.210` | NixOS static, no DHCP                |
| gateway   | `138.201.155.21` | hetzner                              |

servers set `lan` and `lanInterface` in `host.nix`, and `nixfiles.profiles.base` configures static interfaces with `useDHCP = false`.
the laptop keeps DHCP enabled so it works on other networks.

---

## desktop

daily driver workstation (ryzen 7 7800x3d, rx 7800xt, 32gb ddr5)

- pollen (umbriel, luciole, pollen-desktop, and pollen-greeter)
- btrfs root, systemd-boot
- amd gpu with lact, opencl; amd cpu with `amd_pstate`
- steam, gamemode, gamescope
- podman
- yubikey as openpgp ssh key and u2f
- buzz desktop client

---

## laptop

framework 13 laptop (ryzen ai 5 340, radeon 840m, 32gb ddr5)

- pollen (umbriel, luciole, pollen-desktop, and pollen-greeter)
- nixos-hardware `framework-amd-ai-300-series`, fw-fanctrl
- encrypted bcachefs root, secure boot via lanzaboote
- fingerprint auth, usbguard, yubikey u2f and lock on removal
- buzz desktop client

---

## nixbox

home server (ryzen 7 5700x, 64gb, nvidia rtx pro 4000 blackwell sff, zfs)

**storage:** zfs root pool plus data pool `tank`. datasets are declared with `local.zfs.datasets` and use legacy mountpoints, see [zfs](../docs/decisions/zfs.md). `tank/scratch` holds rebuildable data and is excluded from auto snapshots; `tank/reserved` is a never-mounted reservation.

**infrastructure:** caddy for `*.nx3.eu`, postgresql, garage node, ups primary (eaton ellipse pro via nut)

**auth:** pocket-id (sso, oidc provider on `auth.fosskar.eu`), with tinyauth handling forward-auth for `*.nx3.eu`; authelia + lldap remain running on `nixbox:9091` as a rollback safety net. [why](../docs/decisions/sso-stack.md)

**monitoring:** victoriametrics, victorialogs, grafana, telegraf, beszel hub, gatus, homepage

**llm & agents:** llama.cpp on the rtx pro 4000, offloading to nixworker over ggml rpc. the hermes and hermina agent instances run in sandboxed fencr microvms. stt-server and tts-server provide speech-to-text and text-to-speech.

**media:** silo, immich, audiobookshelf, droppedneedle, scryer, weaver, shelfmark, and readmeabook

**apps:** opencloud with radicale, vaultwarden, matrix (continuwuity and gomuks-web), buzz relay, miniflux, searxng, kiwix, dawarich, protomaps, and smaller tools

**other:** talos vm for kubernetes experiments

**backup:** borgbackup to the hetzner storage box: service state and database dumps, plus zfs snapshots of selected `tank` datasets

---

## nixworker

minisforum ms-a2 (ryzen 9 9955hx, intel arc pro b50, 96gb ddr5), btrfs root without preservation

- nixbot ci; evaluates `.#checks` and runs scheduled effects for update prs
- nix-grpc-store builder; other machines offload builds here
- harmonia and niks3 binary caches, garage node
- ggml rpc server on the arc for the llama.cpp router on nixbox
- radicle mirror (`radicle.mirror`)
- tangled knot and mirror (`tangled.knot`, `tangled.mirror`)
- sand.server
- immich.ml and silo.transcode-node workers for nixbox
- postgresql
- borgbackup of service state to the hetzner storage box
- headless dev host: workspace user, `nix-ld`
- ups secondary

---

## gateway

hetzner vps cx23, public edge

- netbird server: management, signal, relay, dashboard, and the proxy for public `*.fosskar.eu` ingress
- iroh-relay at `relay.fosskar.eu`, published through netbird-proxy
- traefik frontend; crowdsec with firewall, traefik (stream + appsec), and netbird-proxy bouncers
- borgbackup of `/persist` to the hetzner storage box
- srvos hetzner-cloud preset, sshd reachable only over the overlay networks

---

## ha-green

home assistant green (rk3566 aarch64, 4gb, 32gb emmc), btrfs root with preservation and read-only `/etc`

- home assistant with declarative dashboards, automations, and authelia oidc (proxied locally by caddy on nixbox, publicly by netbird proxy on gateway)
- mosquitto mqtt broker (with scoped acls for local services and iot vlan tasmota plugs)
- zigbee2mqtt on the nabu casa zbt-1 ember coordinator
- borgbackup of `/persist` to the hetzner storage box
