_: {
  nixfiles.features.brave.homeManager =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.brave-origin ];
    };
}
