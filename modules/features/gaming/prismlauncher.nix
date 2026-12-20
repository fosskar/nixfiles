{
  nixfiles.features.gaming.prismlauncher.homeManager =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.prismlauncher ];
    };
}
