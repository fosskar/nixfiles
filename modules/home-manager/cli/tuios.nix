{
  nixfiles.features.tuios.homeManager =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.tuios ];
    };
}
