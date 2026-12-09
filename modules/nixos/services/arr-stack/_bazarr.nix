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
      serviceName = "bazarr";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 6767;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
    in
    {
      config = {
        services.bazarr = {
          enable = true;
          openFirewall = false;
          group = "media";
          settings.general.port = listenPort;
        };

        systemd.services.bazarr = {
          unitConfig.RequiresMountsFor = [ "/tank/media" ];
          serviceConfig.UMask = "0002";
          # bind address is only configurable via config.yaml after first start
          preStart = ''
            config=${config.services.bazarr.dataDir}/config/config.yaml
            if [ -e "$config" ]; then
              ${lib.getExe pkgs.yq-go} -i '.general.ip = "${listenAddress}"' "$config"
            fi
          '';
        };

        services.homepage-dashboard.services = [
          {
            "arr-stack" = [
              {
                "Bazarr" = {
                  href = "https://${localHost}";
                  icon = "sh-bazarr";
                  description = "subtitles";
                  siteMonitor = listenUrl;
                };
              }
            ];
          }
        ];

        services.gatus.settings.endpoints = [
          {
            name = "Bazarr";
            # check backend directly; edge tinyauth returns 302
            url = listenUrl;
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

        clan.core.state.bazarr = {
          folders = [ "/var/backup/bazarr" ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.sqlite
                pkgs.coreutils
              ]
            }
            mkdir -p /var/backup/bazarr
            sqlite3 -nofollow /var/lib/bazarr/db/bazarr.db ".backup '/var/backup/bazarr/bazarr.db'"
          '';
        };
      };
    };
}
