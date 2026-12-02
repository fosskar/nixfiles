{
  config,
  ...
}:
{
  flake.clan.inventory.instances = {
    wifi = {
      module = {
        name = "wifi";
        input = "clan-core";
      };
      roles.default = {
        tags = [ "laptop" ];
        settings.networks = {
          home = { };
        };
      };
    };

    internet = {
      roles.default.machines = builtins.mapAttrs (_: host: {
        settings.host = host.wan or host.lan;
      }) config.flake.hosts;
    };

    yggdrasil = {
      roles.default = {
        tags = [ "all" ];
        # clan-core sets the yggdrasil 0.3 name AllowedEncryptionPublicKeys, which
        # 0.5 ignores, so inbound peering is open to any key. drop once
        # https://git.clan.lol/clan/clan-core/issues/8144 is fixed; eval fails then
        extraModules = [
          (
            { config, ... }:
            {
              services.yggdrasil.settings.AllowedPublicKeys =
                config.services.yggdrasil.settings.AllowedEncryptionPublicKeys;
            }
          )
        ];
      };
      # no lan peers on a hetzner vps; peering uses the static peers
      roles.default.machines."gateway".settings.multicastInterfaces = [ ];
      # the default ".*" also beacons onto the fencr/talos vm bridges on nixbox
      # (failing with EPERM every 15s) and unused NICs on nixworker; pin to the
      # physical LAN interface on both
      roles.default.machines."nixbox".settings.multicastInterfaces = [
        {
          Regex = "enp36s0f0np0";
          Beacon = true;
          Listen = true;
          Port = 5400;
        }
      ];
      roles.default.machines."nixworker".settings.multicastInterfaces = [
        {
          Regex = "enp5s0f0np0";
          Beacon = true;
          Listen = true;
          Port = 5400;
        }
      ];
    };

    netbird = {
      module.name = "netbird";
      module.input = "self";

      roles.server.machines."gateway".settings = {
        domain = "nb.${config.flake.domains.public}";
        proxyDomain = "proxy.${config.flake.domains.public}";
        # tangled knot ssh on nixworker, mapped by a tcp service in the netbird ui
        proxyTCPPorts = [ 2222 ];
        port = 51821;
      };
      roles.client = {
        tags = [ "all" ];
        # routing peers for the home lan
        machines."nixbox".settings.routingFeatures = "server";
        machines."nixworker".settings.routingFeatures = "server";
      };
    };

    # keep tor onion ssh off the public edge (gateway has yggdrasil, netbird,
    # iroh-ssh, and hetzner's console)
    tor = {
      roles.server.tags = [ "home" ];
    };

    iroh-ssh = {
      module.name = "p2p-ssh-iroh";
      roles.server.tags = [ "all" ];
      # dumbpipe forwards whoever holds the ticket to sshd on loopback, so keep
      # it out of the public repo; only the clan cli reads it
      roles.server.extraModules = [
        (
          { lib, ... }:
          {
            clan.core.vars.generators."p2p-ssh-iroh-iroh-ssh".files.ticket.secret = lib.mkForce true;
            systemd.services.p2p-ssh-iroh-iroh-ssh.serviceConfig = {
              AmbientCapabilities = [ "" ];
              CapabilityBoundingSet = [ "" ];
              LockPersonality = true;
              PrivateDevices = true;
              ProcSubset = "pid";
              ProtectClock = true;
              ProtectControlGroups = true;
              ProtectHostname = true;
              ProtectKernelLogs = true;
              ProtectKernelModules = true;
              ProtectKernelTunables = true;
              ProtectProc = "invisible";
              RemoveIPC = true;
              RestrictAddressFamilies = [
                "AF_UNIX"
                "AF_INET"
                "AF_INET6"
                "AF_NETLINK"
              ];
              RestrictNamespaces = true;
              RestrictRealtime = true;
              RestrictSUIDSGID = true;
              SystemCallArchitectures = "native";
              SystemCallFilter = [
                "@system-service"
                "~@privileged"
                "~@resources"
              ];
              UMask = "0077";
            };
          }
        )
      ];
    };

  };
}
