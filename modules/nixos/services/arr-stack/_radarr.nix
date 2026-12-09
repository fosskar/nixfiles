{
  flake.modules.nixos.arrStack =
    {
      flake-self,
      config,
      lib,
      pkgs,
      ...
    }:
    let
      serviceName = "radarr";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 7878;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
    in
    {
      config = {
        services.radarr = {
          enable = true;
          openFirewall = false;
          group = "media";
          settings = {
            auth = lib.mkIf config.services.tinyauth.enable {
              method = "External";
              required = "Enabled";
            };
            server = {
              bindaddress = listenAddress;
              port = listenPort;
            };
          };
        };

        systemd.services.radarr = {
          unitConfig.RequiresMountsFor = [ "/tank/media" ];
          serviceConfig.UMask = lib.mkForce "0002";
        };

        services.homepage-dashboard.services = [
          {
            "arr-stack" = [
              {
                "Radarr" = {
                  href = "https://${localHost}";
                  icon = "sh-radarr";
                  description = "movie downloads";
                  siteMonitor = listenUrl;
                };
              }
            ];
          }
        ];

        services.gatus.settings.endpoints = [
          {
            name = "Radarr";
            # check backend directly; edge tinyauth returns 302
            url = "${listenUrl}/ping";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
          reverse_proxy ${listenUrl}
        '';

        clan.core.state.radarr = {
          folders = [ "/var/backup/radarr" ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.sqlite
                pkgs.coreutils
              ]
            }
            mkdir -p /var/backup/radarr
            sqlite3 -nofollow ${config.services.radarr.dataDir}/radarr.db ".backup '/var/backup/radarr/radarr.db'"
          '';
        };
      };
    };
}
