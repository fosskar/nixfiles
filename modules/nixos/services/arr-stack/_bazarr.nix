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
        # --- service ---

        services.bazarr = {
          enable = true;
          openFirewall = false;
          group = "media";
          settings.general.port = listenPort;
        };

        systemd.services.bazarr = {
          unitConfig.RequiresMountsFor = [ "/tank/media" ];
          serviceConfig.UMask = "0002";
          # the bind address exists only in bazarr's own config.yaml (no flag,
          # no env); bazarr writes the file on first start
          preStart = ''
            config=${config.services.bazarr.dataDir}/config/config.yaml
            if [ -e "$config" ]; then
              ${lib.getExe pkgs.yq-go} -i '.general.ip = "${listenAddress}"' "$config"
            fi
          '';
        };

        # --- homepage ---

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

        # --- gatus ---

        services.gatus.settings.endpoints = [
          {
            name = "Bazarr";
            # backend check on purpose: the edge is forward-auth, tinyauth answers 302 without reaching the service
            url = listenUrl;
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        # --- caddy ---

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
          reverse_proxy ${listenUrl}
        '';

        # --- backup ---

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
