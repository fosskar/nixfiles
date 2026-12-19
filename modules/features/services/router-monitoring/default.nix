{ lib, ... }:
{
  nixfiles.features.router-monitoring.exports.grafana = [
    {
      dashboards = [
        {
          name = "router";
          folder = "Router";
          options.path = ./router.dashboard.json;
        }
      ];
      alerts = lib.importJSON ./router.alerts.json;
      # grafana provisioning keeps removed rules unless explicitly deleted here
      deleteRules = [
        { uid = "4a7f28e1465c96"; }
        { uid = "2d1f3b95a523aa"; }
      ];
    }
  ];
}
