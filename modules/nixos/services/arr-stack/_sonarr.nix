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
      serviceName = "sonarr";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 8989;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
    in
    {
      config = {
        services.sonarr = {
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

        systemd.services.sonarr = {
          unitConfig.RequiresMountsFor = [ "/tank/media" ];
          serviceConfig.UMask = lib.mkForce "0002";
        };

        services.homepage-dashboard.services = [
          {
            "arr-stack" = [
              {
                "Sonarr" = {
                  href = "https://${localHost}";
                  icon = "sh-sonarr";
                  description = "series downloads";
                  siteMonitor = listenUrl;
                };
              }
            ];
          }
        ];

        services.gatus.settings.endpoints = [
          {
            name = "Sonarr";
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

        clan.core.state.sonarr = {
          folders = [ "/var/backup/sonarr" ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.sqlite
                pkgs.coreutils
              ]
            }
            mkdir -p /var/backup/sonarr
            sqlite3 -nofollow ${config.services.sonarr.dataDir}/sonarr.db ".backup '/var/backup/sonarr/sonarr.db'"
          '';
        };
      };
    };
}
