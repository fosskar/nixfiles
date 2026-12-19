{ lib, nixfiles, ... }:
let
  items = nixfiles.exports.grafana or [ ];
  deleteRules = lib.concatMap (item: item.deleteRules or [ ]) items;
in
{
  services.grafana.provision = {
    dashboards.settings.providers = lib.concatMap (item: item.dashboards or [ ]) items;
    alerting.rules.settings = {
      groups = lib.concatMap (item: item.alerts or [ ]) items;
    }
    // lib.optionalAttrs (deleteRules != [ ]) {
      inherit deleteRules;
    };
  };
}
