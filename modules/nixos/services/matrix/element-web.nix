{ config, ... }:
let
  serviceName = "element";
  localHost = "${serviceName}.${config.flake.domains.local}";
in
{
  nixfiles.features.matrix = {
    exports.homepage = [
      {
        "apps" = [
          {
            "Element" = {
              href = "https://${localHost}";
              icon = "sh-element";
              description = "matrix chat";
              siteMonitor = "https://${localHost}";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Element";
        url = "https://${localHost}";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        config,
        flake-self,
        pkgs,
        ...
      }:
      let
        serverName = config.services.matrix-continuwuity.settings.global.server_name;
        element = pkgs.element-web.override {
          conf = {
            default_server_config = {
              # default_server_config sets base_url directly (skipping .well-known lookup)
              "m.homeserver" = {
                server_name = serverName;
                base_url = "https://matrix.${flake-self.domains.public}";
              };
              "m.identity_server".base_url = "";
            };
            disable_3pid_login = true;
            integrations_ui_url = "";
            integrations_rest_url = "";
            integrations_widgets_urls = [ ];
            room_directory.servers = [ serverName ];
          };
        };
      in
      {
        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          root * ${element}
          file_server
        '';
      };
  };
}
