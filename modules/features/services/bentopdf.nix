{ config, ... }:
let
  serviceName = "pdf";
  localHost = "${serviceName}.${config.flake.domains.local}";
in
{
  nixfiles.features.bentopdf = {
    exports.homepage = [
      {
        "tools" = [
          {
            "BentoPDF" = {
              href = "https://${localHost}";
              icon = "sh-bentopdf";
              description = "pdf tools, merge, split";
              siteMonitor = "https://${localHost}";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "BentoPDF";
        url = "https://${localHost}";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos = {
      services.bentopdf = {
        enable = true;
        domain = localHost;
        caddy.enable = true;
      };
    };
  };
}
