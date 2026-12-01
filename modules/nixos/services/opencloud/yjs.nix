{
  flake.modules.nixos.opencloud =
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
        # yjs relay for collaborative editing (excalidraw, editor); holds no data
        # and checks every connection against the opencloud graph api itself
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
            # server.ts hardcodes 0.0.0.0; restrict traffic to loopback so
            # netbird wt0 cannot reach the unencrypted relay directly
            IPAddressAllow = "localhost";
            IPAddressDeny = "any";
            SystemCallArchitectures = "native";
            SystemCallFilter = [ "@system-service" ];
          };
        };

        services.opencloud.environment.WEB_OPTION_YJS_SERVER_URL = "wss://${localHost}/yjs";

        # handle_path strips /yjs before proxying so /healthz/ready works
        # through caddy too; hocuspocus authenticates inside the websocket
        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          handle_path /yjs* {
            reverse_proxy 127.0.0.1:${toString yjsPort}
          }
        '';
      };
    };
}
