{
  flake.modules.nixos.routerMonitoring =
    { lib, ... }:
    {
      # the router is not a nixos host; provision its dashboard and alerts on
      # the monitoring server alongside extraTelegrafTargets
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
          # provisioning keeps rules dropped from the file; these are the
          # dns servfail and timeout rules removed in d94c153e1
          deleteRules = [
            { uid = "4a7f28e1465c96"; }
            { uid = "2d1f3b95a523aa"; }
          ];
        };
      };
    };
}
