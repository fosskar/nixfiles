{
  nixfiles.features.gatus.nixos =
    { self, ... }:
    {
      services.gatus.settings.endpoints = self.nixfiles.exports.gatus or [ ];
    };
}
