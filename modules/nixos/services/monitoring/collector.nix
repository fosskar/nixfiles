{
  # collect remote grafana dashboards/alerts; exclude self to avoid infinite recursion
  nixfiles.features.grafana.nixos =
    {
      config,
      lib,
      self,
      ...
    }:
    let
      inherit (lib) filterAttrs attrValues concatMap;
      remote = attrValues (
        filterAttrs (name: _: name != config.networking.hostName) self.nixosConfigurations
      );
      remoteProvision = map (h: h.config.services.grafana.provision) remote;
    in
    {
      services.grafana.provision = {
        dashboards.settings.providers = concatMap (
          p: if p.dashboards.settings == null then [ ] else p.dashboards.settings.providers
        ) remoteProvision;
        alerting.rules.settings.groups = concatMap (
          p: if p.alerting.rules.settings == null then [ ] else p.alerting.rules.settings.groups
        ) remoteProvision;
      };
    };
}
