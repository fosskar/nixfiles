{
  nixfiles.features.homepage.nixos =
    { flake-self, ... }:
    {
      services.homepage-dashboard.services = flake-self.nixfiles.exports.homepage or [ ];
    };
}
