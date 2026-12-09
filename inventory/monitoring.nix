{ config, ... }:
{
  flake.clan.inventory.instances = {
    monitoring = {
      module = {
        name = "monitoring";
        input = "self";
      };

      roles = {
        server.machines."nixbox".settings = {
          extraTelegrafTargets = [ "openwrt.lan:9273" ];
          # public certs on gateway (local wildcard is checked by gatus in caddy.nix)
          certificateSources =
            (map (host: "https://${host}.${config.flake.domains.public}:443") [
              "auth"
              "bin"
              "buzz"
              "ha"
              "idm"
              "immich"
              "knot"
              "maps"
              "matrix"
              "nb"
              "niks3"
              "nixbot"
              "radicle"
              "simon"
            ])
            ++ [ "https://fosskar.de:443" ];
        };
        client.tags = [ "server" ];
      };
    };

    beszel = {
      module = {
        name = "beszel";
        input = "self";
      };
      roles = {
        server.machines."nixbox".settings.monitors = [
          # 503 when peer rpc is down (RF=2); nixworker:50051 is socket-activated so don't probe it
          {
            system = "nixbox";
            target = "http://127.0.0.1:3903/health";
            protocol = "http";
          }
          # round trip through netbird-proxy on gateway
          {
            system = "nixbox";
            target = "https://niks3.${config.flake.domains.public}/nix-cache-info";
            protocol = "http";
          }
          # probe via router agent to hit adguard+unbound directly, bypassing systemd-resolved
          {
            system = "openwrt";
            target = "cache.nixos.org";
            protocol = "dns";
          }
        ];
        server.machines."nixbox".settings.extraSystems = [
          {
            name = "openwrt";
            icon = "sh-openwrt";
            host = config.flake.router.srv;
          }
          {
            name = "openwrt-ap";
            icon = "sh-openwrt";
            host = config.flake.ap.lan;
          }
        ];
        client.tags = [ "server" ];
        client.machines."nixbox".settings = {
          sensors = "-bnxt_en";
          filesystem = "/persist";
          # zfs pools are auto-detected; only list vfat ESPs
          extraFilesystems = "/boot__Boot,/boot-fallback__BootFallback";
          smartDevices = "/dev/nvme0,/dev/nvme1,/dev/sda,/dev/sdb,/dev/sdc,/dev/sdd,/dev/sde,/dev/sdf,/dev/sdg,/dev/sdh";
        };
      };
    };

    ups = {
      module = {
        name = "ups";
        input = "self";
      };
      roles = {
        primary.machines."nixbox" = { };
        secondary.machines."nixworker" = { };
        secondary.machines."desktop" = { };
      };
    };
  };
}
