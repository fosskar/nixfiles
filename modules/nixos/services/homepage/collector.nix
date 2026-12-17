{
  # collect remote homepage tiles; exclude self to avoid infinite recursion
  flake.modules.nixos.homepage =
    {
      config,
      flake-self,
      lib,
      ...
    }:
    let
      inherit (lib) filterAttrs attrValues concatMap;
      remote = attrValues (
        filterAttrs (name: _: name != config.networking.hostName) flake-self.nixosConfigurations
      );
    in
    {
      services.homepage-dashboard.services =
        (flake-self.nixfiles.exports.homepage or [ ])
        ++ concatMap (h: h.config.services.homepage-dashboard.services or [ ]) remote;
    };
}
