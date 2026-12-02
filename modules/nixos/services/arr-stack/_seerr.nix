{
  flake.modules.nixos.arrStack =
    {
      flake-self,
      lib,
      pkgs,
      ...
    }:
    let
      serviceName = "seerr";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 5055;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
    in
    {
      config = {
        # --- service ---

        services.seerr = {
          enable = true;
          port = listenPort;
          openFirewall = false;
        };

        systemd.services.seerr = {
          environment.HOST = listenAddress;
          serviceConfig.UMask = "0027";
        };

        # --- homepage ---

        services.homepage-dashboard.services = [
          {
            "apps" = [
              {
                "Seerr" = {
                  href = "https://${localHost}";
                  icon = "sh-jellyseerr";
                  description = "media requests";
                  siteMonitor = listenUrl;
                };
              }
            ];
          }
        ];

        # --- gatus ---

        services.gatus.settings.endpoints = [
          {
            name = "Seerr";
            url = "https://${localHost}";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        # --- caddy ---

        # no proxy-auth - seerr has built-in auth
        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy ${listenUrl}
        '';

        # --- backup ---

        clan.core.state.seerr = {
          folders = [ "/var/backup/seerr" ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.sqlite
                pkgs.coreutils
              ]
            }
            mkdir -p /var/backup/seerr
            sqlite3 -nofollow /var/lib/private/seerr/db/db.sqlite3 ".backup '/var/backup/seerr/db.sqlite3'"
          '';
        };
      };
    };
}
