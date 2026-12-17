_: {
  nixfiles.features.rbw.homeManager =
    { pkgs, ... }:
    {
      home.packages = [
        pkgs.rbw
        pkgs.pinentry-gnome3
      ];
    };
}
