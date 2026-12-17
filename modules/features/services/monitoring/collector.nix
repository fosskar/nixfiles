{
  nixfiles.features.grafana.nixos =
    {
      lib,
      nixfiles,
      ...
    }:
    let
      items = nixfiles.exports.grafana or [ ];
    in
    {
      services.grafana.provision = {
        dashboards.settings.providers = lib.concatMap (item: item.dashboards or [ ]) items;
        alerting.rules.settings.groups = lib.concatMap (item: item.alerts or [ ]) items;
      };
    };
}
