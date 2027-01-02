# netbird public exposure

Public `*.fosskar.eu` ingress is the **netbird-proxy** on `gateway`, fronted by
traefik TCP passthrough (`HostSNI(*)`). The mapping from a public domain to an
internal service is configured **in the netbird mgmt UI**, not in this repo. The
repo only owns the service's socket binding and firewall posture; the mgmt store
is authoritative for what is exposed where.

## model

A netbird **service** (a public `domain`) maps to one or more **targets**. A
target is `{ target_type, target_id, protocol, port }` where `target_type` is
`peer` (an internal machine), `host`, or `domain`. Internal services map
straight to the peer's app port: there is **no caddy hop** on internal peers
(radicle, nixbot, etc. all go domain -> peer:appPort directly).

Two distinct exposure mechanisms exist; do not conflate them:

- **UI service with a `peer` target** (the mechanism in use here): traffic is
  routed over the mesh to the **peer's wt0 IP**:port. The service therefore MUST
  bind a mesh-reachable address (`0.0.0.0:<port>` or the wt0 IP). `127.0.0.1` is
  invisible to the proxy.
- **`netbird expose` CLI** (not in use): creates an ephemeral service with the same
  kind of `peer` target, removed when the command stops or a renewal lapses for 90
  seconds. The same binding rules apply. NetBird puts a new random name before the
  domain at each start, so its URLs cannot outlive a restart.

`pi.fosskar.eu` is a UI service for nixworker port `8798`. Only the Pi Roam share
plugin's gate listens there, on the wt0 IP and only while sharing is on; Pi Roam
itself stays private.

## rules for an exposed service module

- bind `0.0.0.0:<port>` (or the wt0 IP), never `127.0.0.1`.
- keep the LAN closed: `openFirewall = false` (or otherwise do not open the port
  on the LAN interface).
- do not open the port for wt0 in the NixOS firewall; it has no effect (see
  below).
- the public DNS name and the UI service/target are created out-of-band; the
  module change alone does not expose anything.

## the NixOS firewall does not apply to wt0

The netbird client inserts `iifname "wt0" accept` as the first rule of every
foreign `input` filter chain (`nixos-fw input`, `yggdrasil-filter input`) and
re-inserts it through a netlink monitor whenever the ruleset changes
(`client/firewall/nftables/chains_linux.go`, `acceptExternalChainsRules`).
`trustedInterfaces`, `allowedTCPPorts`, and `openFirewall` are therefore never
evaluated for mesh traffic. This cannot be turned off.

Mesh traffic is filtered by netbird's own `table ip netbird` /
`netbird-acl-input-rules` chain, which ends in `drop`. The mgmt server
generates one `proxy peer -> peer:port` rule per UI service target, plus the
group policies. Creating a service target in the UI is what opens the port;
nothing on the host has to change. Inspect the live rules read-only with
`nft list ruleset | sed -n '/chain netbird-acl-input-rules/,/^\t}/p'`.

## inspect live mappings (read-only, on gateway)

The mgmt store is sqlite at `/var/lib/netbird-server/store.db`. Inspect without
mutating:

```bash
ssh gateway.s 'nix shell nixpkgs#sqlite -c sqlite3 /var/lib/netbird-server/store.db \
  "select s.name, s.mode, s.listen_port, t.protocol, t.port, t.target_type, t.target_id \
   from services s left join targets t on t.service_id = s.id order by s.name;"'
```

Peer id <-> name/ip:

```bash
ssh gateway.s 'nix shell nixpkgs#sqlite -c sqlite3 /var/lib/netbird-server/store.db \
  "select id, name, ip from peers;"'
```

Relevant tables: `services`, `targets`, `peers`, `proxies`, `domains`. The
`netbird-server` binary CLI only manages proxy tokens, not service listings;
read the store directly for discovery.

## access control (mgmt state, not in this repo)

Account settings, groups and policies live in the mgmt store and are set
through the UI or `PUT /api/accounts/{id}`; the server config file has no
knob for them. Current model (updated 2026-12):

- `jwt_groups_enabled: true`, `jwt_groups_claim_name: "groups"`,
  `jwt_allow_groups: []` (no NetBird-side filter). Authelia emits the
  `groups` claim for the `netbird` client
  (`modules/clan-services/netbird/netbird.nix`) and its
  `authorization_policy = "users"` only lets the Authelia groups `user` and
  `admin` complete the login, so those become NetBird groups of the same
  name and the user's auto-groups; `groups_propagation_enabled` applies them
  to all peers that user logs in with.
- account hardening: `peer_expose_enabled: true` (group `home-server` only),
  `peer_hostname_collision_rejected: true`, `local_mfa_enabled: true`,
  `regular_users_view_blocked: true`, `user_approval_required: true`.
- the `Default` (`All -> All`) policy is disabled.
- people groups come from Authelia and are set as the user's auto-groups:
  `admin` (`admin -> server, workstation, admin`), `admin-home-lan`
  (`admin -> home-lan`, the three home vlans as subnet resources,
  `192.168.10/20/50.0/24`), `user-web` (`user -> home-caddy`, tcp 80/443 to
  nixbox), and `user-dns udp` / `user-dns tcp` (`user -> home-router`,
  udp/tcp 53 to `192.168.20.1`). Every rule that touches a home resource
  carries the `at home` posture check (`PeerNetworkRangeCheck` deny
  `fd8a:2e59:7bfd::/48`): on the home wifi the rule is off and the device
  uses the lan directly. The `iot` vlan has no ipv6 prefix, so a device on
  it counts as away.
- machine groups are set once by hand after enrolling: `workstation`
  (`workstation -> server`, all ports), `server` (`nixbox`, `nixworker`,
  `ha-green`; destination only), `home-server` (`nixbox`, `nixworker`; the
  only bidirectional all-port policy), and `edge` (`gateway`; destination
  only, reachable solely on TCP 22 via `edge-ssh` from `workstation` and
  `admin`). `gateway` gets no inbound `wt0` access to the home machines. The
  proxy runs as its own ephemeral peer with per-target port rules generated
  by the mgmt server.
- the `clan-vars` setup key has no auto-groups: a freshly enrolled machine
  can reach nothing until it is put into a group in the UI.
- nameserver group `home-dns` (`192.168.20.1`) is served to `admin` and
  `user`. This is deliberately the router, not a resolver on gateway: the
  android client forwards to the wifi's own resolver outside the tunnel
  (`client/internal/dns/upstream_android.go`), so at home the phone talks to
  the router directly and only off-site goes through the `home` route. There
  is no exit-node-aware dns in netbird (netbirdio/netbird#4025).
- if an exit node (`0.0.0.0/0`) is used, route it on `gateway` only (with
  `routingFeatures = "server"`). A `/0` route acl has no destination match
  (`prefixMatchExprs` returns nil for `Bits() == 0`), so an exit node inside
  the lan exposes the whole lan; the vps has no lan.

Onboarding a new person: add them to the Authelia `user` group and approve
the user in the mgmt UI (`user_approval_required`). No NetBird-side group
work. Onboarding a new machine: enroll with the `clan-vars` key, then add
the peer to `server`/`home-server`, `edge`, or `workstation` in the UI.
