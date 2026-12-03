{ config, ... }:
{
  flake.sandServer = {
    port = 7263;
    url = "http://127.0.0.1:${toString config.flake.sandServer.port}";
  };

  flake.modules.nixos.sandServer =
    {
      flake-self,
      inputs,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (flake-self.sandServer) port;
      sand = inputs.sand.packages.${pkgs.stdenv.hostPlatform.system}.sand;
    in
    {
      systemd.services.sand = {
        description = "sand semantic memory server";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        environment = {
          SAND_DB = "/var/lib/sand/sand.db";
          XDG_CACHE_HOME = "/var/cache";
        };
        serviceConfig = {
          ExecStart = "${lib.getExe sand} serve --listen 127.0.0.1:${toString port}";
          DynamicUser = true;
          StateDirectory = "sand";
          CacheDirectory = "sand";
          Restart = "on-failure";
          RestartSec = 2;

          CapabilityBoundingSet = "";
          DevicePolicy = "closed";
          LockPersonality = true;
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectClock = true;
          ProtectControlGroups = true;
          ProtectHome = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectSystem = "strict";
          RestrictAddressFamilies = [
            "AF_INET"
            "AF_INET6"
            "AF_UNIX"
          ];
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          SystemCallArchitectures = "native";
          SystemCallFilter = [
            "@system-service"
            "~@privileged"
          ];
          UMask = "0077";
        };
      };

      clan.core.state.sand = {
        folders = [ "/var/backup/sand" ];
        preBackupScript = ''
          export PATH=${
            lib.makeBinPath [
              pkgs.sqlite
              pkgs.coreutils
            ]
          }
          mkdir -p /var/backup/sand
          if [ -f /var/lib/private/sand/sand.db ]; then
            sqlite3 -nofollow /var/lib/private/sand/sand.db ".timeout 120000" ".backup '/var/backup/sand/sand.db'"
          fi
        '';
      };

      # DynamicUser service: state lives in /var/lib/private/sand,
      # covered by host-level /var/lib or /var/lib/private preservation.
    };
}
