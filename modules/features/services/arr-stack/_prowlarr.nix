{ config, ... }:
let
  serviceName = "prowlarr";
  localHost = "${serviceName}.${config.flake.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 9696;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.arrStack = {
    exports.homepage = [
      {
        "arr-stack" = [
          {
            "Prowlarr" = {
              href = "https://${localHost}";
              icon = "sh-prowlarr";
              description = "indexers";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Prowlarr";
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
          services.prowlarr = {
            enable = true;
            openFirewall = false;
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

          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
            reverse_proxy ${listenUrl}
          '';

          clan.core.state.prowlarr = {
            folders = [ "/var/backup/prowlarr" ];
            preBackupScript = ''
              export PATH=${
                lib.makeBinPath [
                  pkgs.sqlite
                  pkgs.coreutils
                ]
              }
              mkdir -p /var/backup/prowlarr
              sqlite3 -nofollow /var/lib/private/prowlarr/prowlarr.db ".backup '/var/backup/prowlarr/prowlarr.db'"
            '';
          };
        };
      };
  };
}
