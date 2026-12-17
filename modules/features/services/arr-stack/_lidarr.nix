{ config, ... }:
let
  serviceName = "lidarr";
  localHost = "${serviceName}.${config.flake.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 8686;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.arrStack = {
    exports.homepage = [
      {
        "arr-stack" = [
          {
            "Lidarr" = {
              href = "https://${localHost}";
              icon = "sh-lidarr";
              description = "music downloads";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Lidarr";
        # check backend directly; edge tinyauth returns 302
        url = "${listenUrl}/ping";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      {
        config = {
          services.lidarr = {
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

          systemd.services.lidarr = {
            unitConfig.RequiresMountsFor = [ "/tank/media" ];
            serviceConfig.UMask = lib.mkForce "0002";
          };

          # prevent root-owned implicit parent inside lidarr state dir (tmpfiles unsafe path transition)
          systemd.tmpfiles.settings."10-lidarr"."/var/lib/lidarr/.config".d = {
            inherit (config.services.lidarr) user group;
            mode = "0700";
          };

          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
            reverse_proxy ${listenUrl}
          '';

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
  };
}
