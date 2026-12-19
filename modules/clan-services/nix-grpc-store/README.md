## Usage

```nix
inventory.instances = {
  nix-grpc-store = {
    module = {
      name = "nix-grpc-store";
      input = "self";
    };
    roles.builder.machines."builder" = { };
    roles.client.tags.all = { };
  };
};
```

## Overview

`nix-grpc-store` wires Nix distributed builds over gRPC with mTLS instead
of `ssh-ng`, using [Mic92/nix-grpc-store](https://github.com/Mic92/nix-grpc-store).

Builder role:

- runs `nix-grpc-daemon` in front of the local `nix-daemon` on port 50051
- terminates TLS with a per-machine certificate and requires client
  certificates signed by the clan CA; the certificate also lists the LAN IP
  as a SAN when LAN clients exist, and the NetBird host as a DNS SAN when one
  exists
- `trustClients = true`; access rules grant `trusted` only to the client
  machines' certificate CNs (their machine names)
- `writeOnlyClients` holds the listed clients to `write`: signed imports
  and server-side builds only
- enables the build features the advertised `supportedFeatures` need
  (`auto-allocate-uids`, cgroups, `uid-range`, `recursive-nix`) and sets
  `max-jobs` from `maxJobs`
- opens port 50051 on `ygg`, plus a firewall rule for the LAN IPs of LAN
  clients

Client role:

- loads the `grpc://` store plugin, enables `nix.distributedBuilds`
- gets a certificate signed by the clan CA; `/run/nix-grpc-store` (`0750`
  `root:wheel`) holds symlinks `ca.crt`, `client.crt`, and `client.key`, where
  the plugin looks by default
- resolves each builder's address in preference order: LAN IP, NetBird host,
  then `<builder>.<domain>`, all on port 50051
- adds every builder to `nix.buildMachines` as `grpc://<address>:50051` with
  the CA passed as `ca-cert`; a builder that lists the machine in
  `writeOnlyClients` is left out, because a remote builder needs `trusted`
- writes the first builder's store URL with CA and client certificate paths to
  `/etc/nix-grpc-store/iets-builder` for `iets`

Machines assigned both roles skip the client config.

## Vars

- `nix-grpc-store-ca` (shared): `ca.crt` public, `ca.key` secret and never
  deployed; only used when signing machine certificates
- `nix-grpc-store` (per machine): `cert.pem` public, `key.pem` secret, owned
  by `nix-grpc-daemon` (`0400`) on the builder and `root:wheel` (`0440`) on
  clients

Certificates are valid for ten years; regenerate with
`clan vars generate --regenerate <machine> --generator nix-grpc-store`.
