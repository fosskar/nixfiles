{
  # collect remote gatus endpoints; exclude self to avoid infinite recursion
  flake.modules.nixos.gatus =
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
    in
    {
      services.gatus.settings.endpoints =
        (self.nixfiles.exports.gatus or [ ])
        ++ concatMap (h: h.config.services.gatus.settings.endpoints or [ ]) remote;
    };
}
