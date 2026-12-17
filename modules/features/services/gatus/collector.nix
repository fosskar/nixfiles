{
  nixfiles.features.gatus.nixos =
    { nixfiles, ... }:
    {
      services.gatus.settings.endpoints = nixfiles.exports.gatus or [ ];
    };
}
