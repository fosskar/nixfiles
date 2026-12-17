{
  nixfiles.features.ladybird.homeManager =
    { pkgs, ... }:
    {
      home.packages = [
        pkgs.ladybird
      ];
    };
}
