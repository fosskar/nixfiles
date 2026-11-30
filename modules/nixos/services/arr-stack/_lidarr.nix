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
      serviceName = "lidarr";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 8686;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
    in
    {
      config = {
        # --- service ---

        services.lidarr = {
          enable = true;
          openFirewall = false;
          group = "media";
          settings = {
            auth = lib.mkIf (config.services.authelia.instances.main.enable or false) {
              method = "External";
              required = "Enabled";
            };
            server = {
              bindaddress = listenAddress;
              port = listenPort;
            };
          };
        };

        systemd.services.lidarr = {
          unitConfig.RequiresMountsFor = [ "/tank/media" ];
          # preserve group-write on created files/dirs so other media-group
          # services can write into per-album subdirs.
          serviceConfig.UMask = lib.mkForce "0002";
        };

        # tmpfiles creates the implicit parent of dataDir as root, and a root dir
        # inside the lidarr-owned state dir is an "unsafe path transition"
        systemd.tmpfiles.settings."10-lidarr"."/var/lib/lidarr/.config".d = {
          inherit (config.services.lidarr) user group;
          mode = "0700";
        };

        # --- homepage ---

        services.homepage-dashboard.services = [
          {
            "arr-stack" = [
              {
                "Lidarr" = {
                  href = "https://${localHost}";
                  icon = "lidarr.svg";
                  siteMonitor = listenUrl;
                };
              }
            ];
          }
        ];

        # --- gatus ---

        services.gatus.settings.endpoints = [
          {
            name = "Lidarr";
            # backend check on purpose: the edge is forward-auth, authelia answers 302 without reaching the service
            url = "${listenUrl}/ping";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        # --- caddy ---

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          ${lib.optionalString (config.services.authelia.instances.main.enable or false) "import authelia"}
          reverse_proxy ${listenUrl}
        '';

        # --- backup ---

        clan.core.state.lidarr = {
          folders = [ "/var/backup/lidarr" ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.sqlite
                pkgs.coreutils
              ]
            }
            mkdir -p /var/backup/lidarr
            sqlite3 -nofollow ${config.services.lidarr.dataDir}/lidarr.db ".backup '/var/backup/lidarr/lidarr.db'"
          '';
        };
      };
    };
}
