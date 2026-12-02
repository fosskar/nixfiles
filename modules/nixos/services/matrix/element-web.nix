{
  flake.modules.nixos.matrix =
    {
      config,
      flake-self,
      pkgs,
      ...
    }:
    let
      serviceName = "element";
      localHost = "${serviceName}.${flake-self.domains.local}";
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
      services.homepage-dashboard.services = [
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

      services.gatus.settings.endpoints = [
        {
          name = "Element";
          url = "https://${localHost}";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
      ];

      services.caddy.virtualHosts.${localHost}.extraConfig = ''
        root * ${element}
        file_server
      '';
    };
}
