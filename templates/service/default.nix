{ nixfiles, ... }:
let
  serviceName = "myservice";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 8000;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.myservice = {
    exports.homepage = [
      {
        "<section>" = [
          {
            "MyService" = {
              href = "https://${localHost}";
              icon = "sh-myservice";
              description = "short search keywords";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "MyService";
        url = "https://${localHost}";
        group = "<Group>";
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
        options,
        pkgs,
        ...
      }:
      {
        config = {
          clan.core.vars.generators.myservice = {
            files."secret.env".restartUnits = [ "myservice.service" ];

            runtimeInputs = [ pkgs.pwgen ];
            script = ''
              echo "SECRET_KEY=$(pwgen -s 64 1)" > "$out/secret.env"
            '';
          };

          services.myservice = {
            enable = true;
            # bind to ${listenAddress}:${toString listenPort}
          };

          systemd.services.myservice.serviceConfig.EnvironmentFile =
            config.clan.core.vars.generators.myservice.files."secret.env".path;

          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            reverse_proxy ${listenUrl}
          '';
        }
        // lib.optionalAttrs (options ? preservation) {
          preservation.preserveAt."/persist".directories = [
            {
              directory = "/var/lib/myservice";
              user = "myservice";
              group = "myservice";
            }
          ];
        };
      };
  };
}
