{ config, ... }:
let
  serviceName = "tools";
  localHost = "${serviceName}.${config.flake.domains.local}";
in
{
  nixfiles.features.itTools = {
    exports.homepage = [
      {
        "tools" = [
          {
            "IT Tools" = {
              href = "https://${localHost}";
              icon = "sh-it-tools";
              description = "developer utilities";
              siteMonitor = "https://${localHost}";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "IT Tools";
        url = "https://${localHost}";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      { pkgs, ... }:
      {
        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          root * ${pkgs.it-tools}/lib
          file_server
          try_files {path} /index.html
        '';
      };
  };
}
