{ config, ... }:
let
  serviceName = "navidrome";
  localHost = "${serviceName}.${config.flake.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 4533;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.arrStack = {
    exports.homepage = [
      {
        "apps" = [
          {
            "Navidrome" = {
              href = "https://${localHost}";
              icon = "sh-navidrome";
              description = "music streaming";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Navidrome";
        url = "https://${localHost}";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        lib,
        pkgs,
        ...
      }:
      {
        config = {
          services.navidrome = {
            enable = true;
            openFirewall = false;
            group = "media";
            settings = {
              Address = listenAddress;
              Port = listenPort;
              MusicFolder = "/tank/media/music";
              # nixpkgs wrapper omits share/plugins, so enabling plugins fails to mkdir in /nix/store
              Plugins.Enabled = false;
            };
          };

          systemd.services.navidrome.unitConfig.RequiresMountsFor = [ "/tank/media" ];

          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            reverse_proxy ${listenUrl}
          '';

          clan.core.state.navidrome = {
            folders = [ "/var/backup/navidrome" ];
            preBackupScript = ''
              export PATH=${
                lib.makeBinPath [
                  pkgs.sqlite
                  pkgs.coreutils
                ]
              }
              mkdir -p /var/backup/navidrome
              sqlite3 -nofollow /var/lib/navidrome/navidrome.db ".backup '/var/backup/navidrome/navidrome.db'"
            '';
          };
        };
      };
  };
}
