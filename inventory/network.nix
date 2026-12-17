{
  lib,
  nixfiles,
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
        settings.host = if host.wan != null then host.wan else host.lan;
      }) (lib.filterAttrs (_: host: host.clan) nixfiles.hosts);
    };

    yggdrasil = {
      roles.default = {
        tags = [ "all" ];
        # workaround: clan-core sets yggdrasil 0.3 AllowedEncryptionPublicKeys (clan-core#8144)
        extraModules = [
          (
            { config, ... }:
            {
              services.yggdrasil.settings.AllowedPublicKeys =
                config.services.yggdrasil.settings.AllowedEncryptionPublicKeys;
              clan.core.vars.generators.yggdrasil.files.privateKey.restartUnits = [ "yggdrasil.service" ];
            }
          )
        ];
      };
      # no lan peers on a hetzner vps; peering uses the static peers
      roles.default.machines."gateway".settings.multicastInterfaces = [ ];
      # pin multicast to physical LAN NIC; default ".*" hits fencr/talos bridges with EPERM
      roles.default.machines."nixbox".settings.multicastInterfaces = [
        {
          Regex = nixfiles.hosts.nixbox.lanInterface;
          Beacon = true;
          Listen = true;
          Port = 5400;
        }
      ];
      roles.default.machines."nixworker".settings.multicastInterfaces = [
        {
          Regex = nixfiles.hosts.nixworker.lanInterface;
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
        domain = "nb.${nixfiles.domains.public}";
        proxyDomain = "proxy.${nixfiles.domains.public}";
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

    # keep tor onion ssh off public edge (gateway)
    tor = {
      roles.server.tags = [ "home" ];
      roles.client.tags = [ "workstation" ];
    };

    iroh-ssh = {
      module.name = "p2p-ssh-iroh";
      roles.server.tags = [ "all" ];
      # ticket grants loopback sshd access via dumbpipe; keep it secret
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
