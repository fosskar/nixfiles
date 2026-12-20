{
  nixfiles.features.opencloud.yjs.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      yjsPort = 1234;
      localHost = lib.removePrefix "https://" config.services.opencloud.url;
    in
    {
      config = {
        systemd.services.opencloud-yjs = {
          description = "opencloud yjs collaboration server";
          after = [ "opencloud.service" ];
          wantedBy = [ "multi-user.target" ];
          environment = {
            NODE_ENV = "production";
            PORT = toString yjsPort;
            OPENCLOUD_URL = "http://${config.services.opencloud.address}:${toString config.services.opencloud.port}";
          };
          serviceConfig = {
            ExecStart = lib.getExe pkgs.local.opencloud-yjs;
            DynamicUser = true;
            Restart = "on-failure";
            UMask = "0077";
            NoNewPrivileges = true;
            CapabilityBoundingSet = "";
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            ProtectHostname = true;
            LockPersonality = true;
            RestrictRealtime = true;
            RestrictNamespaces = true;
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
              "AF_UNIX"
            ];
            # server.ts hardcodes 0.0.0.0; lock to loopback so wt0 cannot reach it directly
            IPAddressAllow = "localhost";
            IPAddressDeny = "any";
            SystemCallArchitectures = "native";
            SystemCallFilter = [ "@system-service" ];
          };
        };

        services.opencloud.environment.WEB_OPTION_YJS_SERVER_URL = "wss://${localHost}/yjs";

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          handle_path /yjs* {
            reverse_proxy 127.0.0.1:${toString yjsPort}
          }
        '';
      };
    };
}
