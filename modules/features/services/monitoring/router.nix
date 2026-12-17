{
  nixfiles.features.router-monitoring.nixos =
    { lib, ... }:
    {
      services.grafana.provision = {
        dashboards.settings.providers = [
          {
            name = "router";
            folder = "Router";
            options.path = ./router.dashboard.json;
          }
        ];
        alerting.rules.settings = {
          groups = lib.importJSON ./router.alerts.json;
          # grafana provisioning keeps removed rules unless explicitly deleted here
          deleteRules = [
            { uid = "4a7f28e1465c96"; }
            { uid = "2d1f3b95a523aa"; }
          ];
        };
      };
    };
}
