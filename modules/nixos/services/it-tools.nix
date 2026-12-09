{
  flake.modules.nixos.itTools =
    {
      flake-self,
      pkgs,
      ...
    }:
    let
      serviceName = "tools";
      localHost = "${serviceName}.${flake-self.domains.local}";
    in
    {
      services.homepage-dashboard.services = [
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

      services.gatus.settings.endpoints = [
        {
          name = "IT Tools";
          url = "https://${localHost}";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
      ];

      services.caddy.virtualHosts.${localHost}.extraConfig = ''
        root * ${pkgs.it-tools}/lib
        file_server
        try_files {path} /index.html
      '';
    };
}
