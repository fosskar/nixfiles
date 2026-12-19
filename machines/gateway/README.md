# gateway security architecture

hetzner cloud VPS and public edge for `fosskar.eu`. runs traefik ingress, netbird control plane/proxy, crowdsec remediation, iroh-relay, and netbird endpoints. backend services either bind locally or arrive over netbird tunnels from internal machines.

three defense layers protect inbound traffic before requests reach services.

## how a request reaches a service

```
  internet
     │
     ▼
  ┌─────────────────────────────────────────────────────┐
  │  layer 1: hetzner cloud firewall (hypervisor)       │
  │                                                     │
  │  stateless packet filter at the hypervisor level,   │
  │  before the VM even sees the packet.                │
  │                                                     │
  │  allow: TCP 80, 443, 2222, 6446                     │
  │         UDP 443, 3478, 51821, ICMP                  │
  │  (set in the hetzner console, not in this repo)     │
  │  drop:  everything else                             │
  └──────────────────────┬──────────────────────────────┘
                         │
                         ▼
  ┌─────────────────────────────────────────────────────┐
  │  layer 2: nftables in kernel                        │
  │                                                     │
  │  crowdsec firewall bouncer (priority filter - 5)    │
  │  ├ nftables set of banned IPs (IPv4 + IPv6)         │
  │  ├ populated by crowdsec LAPI decisions             │
  │  ├ includes CAPI community blocklist                │
  │  └ match → counter drop (before connlimit/userspace)│
  │                                                     │
  │  traefik-connlimit & gateway-edge (filter - 1)      │
  │  ├ per-IPv4 / IPv6 /48 connlimit (64) on 80,443,2222│
  │  └ drops enp1s0 UDP 5353 (clan-core mDNS rule)      │
  │                                                     │
  │  nixos firewall (priority filter)                   │
  │  ├ default policy: drop                             │
  │  ├ open: TCP 80, 443, 2222, 6443, 6446              │
  │  │       UDP 443, 3478, 51821                       │
  │  ├ ygg only: TCP 22, 9273, 18876                    │
  │  └ wt0 (netbird tunnel): bypassed, netbird ACL only │
  └──────────────────────┬──────────────────────────────┘
                         │ TCP 80 redirects to 443
                         │ TCP 443
                         ▼
  ┌─────────────────────────────────────────────────────┐
  │  layer 3: traefik (:443) + netbird-proxy (:8443)    │
  │                                                     │
  │  nb.fosskar.eu (HTTP terminated by traefik):        │
  │  └ crowdsec bouncer plugin (stream mode + AppSec)   │
  │    ├ synced every 10s from LAPI, ban → 403          │
  │    └ AppSec WAF (:7422) on nb.fosskar.eu requests   │
  │                                                     │
  │  *.fosskar.eu (TCP HostSNI(*) passthrough):         │
  │  └ netbird-proxy (PROXY protocol v2)                │
  │    ├ built-in crowdsec stream bouncer               │
  │    └ per-service local GeoLite2 country allowlist   │
  └─────────────────────────────────────────────────────┘
```

## crowdsec: how detection and enforcement work

crowdsec is an open-source IDS/IPS. it consists of two main parts inside the
security engine, plus external remediation components (bouncers) that enforce
decisions.

```
  ┌─────────────────── security engine ───────────────────┐
  │                                                       │
  │  log processor                                        │
  │  ├ acquires logs from journald (root syslog, proxy)   │
  │  ├ acquires traefik access.log (HTTP requests)        │
  │  ├ parses and enriches log lines                      │
  │  ├ matches against scenario definitions               │
  │  │  (brute-force patterns, scanning, probing, etc.)   │
  │  └ triggers alerts → sends to LAPI                    │
  │                                                       │
  │  local API (LAPI, :8085)                              │
  │  ├ receives alerts from log processor                 │
  │  ├ creates ban decisions based on profiles            │
  │  ├ exposes decisions to bouncers via HTTP API         │
  │  ├ connects to central API (CAPI) to:                │
  │  │  ├ share local attack signals with the community   │
  │  │  └ receive curated community blocklist             │
  │  └ stores state in sqlite DB (/var/lib/crowdsec/)     │
  │                                                       │
  └───────────────────────────────────────────────────────┘
            │                           │
            ▼                           ▼
  ┌───────────────────┐   ┌─────────────────────────────┐
  │ firewall bouncer  │   │ traefik & netbird-proxy     │
  │                   │   │ bouncers (stream mode)      │
  │ polls LAPI every  │   │                             │
  │ 10s, maintains    │   │ sync LAPI stream every 10s; │
  │ nftables sets     │   │ traefik also forwards       │
  │ (filter - 5)      │   │ nb.fosskar.eu to AppSec WAF │
  │                   │   │                             │
  │ kernel-level drop │   │ ban decision → HTTP 403     │
  │ before userspace  │   │ no decision → pass through  │
  └───────────────────┘   └─────────────────────────────┘
```

**why three bouncers?** the firewall bouncer drops banned IPs at the kernel
level before packets reach userspace (all TCP/UDP services). the traefik
bouncer adds stream-mode HTTP enforcement plus AppSec WAF inspection for
`nb.fosskar.eu`, and `netbird-proxy`'s built-in stream bouncer enforces
per-service CrowdSec policies on proxied `*.fosskar.eu` services.

**CAPI (central API):** every crowdsec instance shares its local attack signals
with the central API. in return, it receives a curated community blocklist of
IPs that have been flagged by many participants. this is the "crowd" in
crowdsec: attack intelligence is shared across all users.

**scenarios installed:**

| collection                              | detects                                             |
| --------------------------------------- | --------------------------------------------------- |
| `crowdsecurity/linux-lpe`               | local privilege escalation attempts                 |
| `crowdsecurity/sshd-impossible-travel`  | SSH logins from geographically impossible locations |
| `crowdsecurity/appsec-virtual-patching` | known application vulnerabilities (virtual patch)   |
| `crowdsecurity/appsec-generic-rules`    | generic application security patterns               |
| `crowdsecurity/traefik`                 | HTTP scanning, probing, path traversal, crawlers    |

## geoblocking

geo-restrictions are enforced per-service inside `netbird-proxy` using its local
GeoLite2 database (configured in the NetBird UI). `nb.fosskar.eu` is intentionally
not geo-restricted so roaming NetBird clients can still reach the control plane
outside DE. (`modules/features/services/traefik/geoblock.nix` remains available as
the opt-in `nixfiles.features.traefik-geoblock` feature.)

## service binding

```
  traefik (:443)
     │
     ├─ Host(nb.fosskar.eu) + /api,/oauth2,/relay,/ws-proxy
     │  └→ 127.0.0.1:8081 (netbird-server, HTTP)
     │
     ├─ Host(nb.fosskar.eu) + /signalexchange,/management
     │  └→ 127.0.0.1:8081 (netbird-server, h2c/gRPC)
     │
     ├─ Host(nb.fosskar.eu) catch-all
     │  └→ 127.0.0.1:8098 (anubis, bot check)
     │     └→ 127.0.0.1:8080 (nginx, netbird dashboard)
     │
     └─ HostSNI(*) TCP passthrough
        └→ 127.0.0.1:8443 (netbird-proxy, tunnel endpoints)
```

most backend services bind to localhost. these bind all interfaces (upstream
limitation: the combined netbird-server ignores the host part of its listen
address). iroh-relay binds `0.0.0.0:3340` so netbird-proxy can reach it over
`wt0`. none of their ports is opened on `enp1s0`, so they are reachable only
locally or over `wt0` (subject to netbird ACLs):

| service        | address   | purpose                                   |
| -------------- | --------- | ----------------------------------------- |
| netbird-server | `*:8081`  | HTTP + gRPC API (traefik uses 127.0.0.1)  |
| netbird-server | `*:9090`  | prometheus metrics                        |
| netbird-server | `*:33073` | legacy management gRPC port (old clients) |
| netbird-proxy  | `*:8443`  | tunnel endpoints, via traefik passthrough |
| iroh-relay     | `*:3340`  | iroh relay, published via netbird-proxy   |

internal-only services never exposed:

| service          | address        | purpose                             |
| ---------------- | -------------- | ----------------------------------- |
| crowdsec LAPI    | 127.0.0.1:8085 | bouncer queries, cscli              |
| traefik metrics  | 127.0.0.1:8082 | prometheus scrape endpoint          |
| crowdsec appsec  | 127.0.0.1:7422 | traefik bouncer appsec              |
| crowdsec metrics | 127.0.0.1:6061 | prometheus scrape endpoint          |
| anubis           | 127.0.0.1:8098 | dashboard bot check (+8099 metrics) |
| netbird-server   | 127.0.0.1:9000 | healthcheck                         |
| netbird-proxy    | 127.0.0.1:8444 | healthcheck                         |
| iroh-relay       | 127.0.0.1:9095 | prometheus metrics                  |

services bound to all interfaces but opened only on `ygg` (clan yggdrasil
peers): beszel-agent `:18876` and telegraf `:9273`.

## non-HTTP services

yggdrasil (TLS 6446 only; plaintext 6443 disabled), netbird TCP proxy services
(TCP 2222 for Tangled knot SSH), netbird's wireguard (UDP 51821), and STUN
(UDP 3478) don't go through traefik HTTP. they pass through hetzner firewall →
crowdsec nftables blacklist → nixos firewall → directly to the service.

SSH (22) is not opened in the nixos firewall (`services.openssh.openFirewall =
false`); sshd is reachable only over yggdrasil, netbird (`wt0`), and
p2p-ssh-iroh (tor onion SSH is disabled on gateway).

## persistence

ephemeral root (btrfs, rolled back every boot). only these paths survive:

| path                                 | contents                                  |
| ------------------------------------ | ----------------------------------------- |
| `/var/lib/crowdsec`                  | engine DB, CAPI credentials, bouncer keys |
| `/var/lib/traefik`                   | ACME TLS certificates                     |
| `/var/lib/netbird-server`            | management DB                             |
| `/var/lib/netbird-proxy`             | proxy state, TLS certs                    |
| `/var/lib/netbird-proxy-credentials` | `proxy-token`                             |
| `/var/lib/netbird`                   | netbird client identity                   |
