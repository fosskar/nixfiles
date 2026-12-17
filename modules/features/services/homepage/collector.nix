{
  nixfiles.features.homepage.nixos =
    { nixfiles, ... }:
    {
      services.homepage-dashboard.services = nixfiles.exports.homepage or [ ];
    };
}
