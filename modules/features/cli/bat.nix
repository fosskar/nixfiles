{
  nixfiles.features.bat.homeManager =
    { pkgs, ... }:
    {
      programs.bat = {
        enable = true;

        config.style = "plain";

        extraPackages = [
          pkgs.bat-extras.batdiff
          pkgs.bat-extras.batgrep
          pkgs.bat-extras.batman
          pkgs.bat-extras.batpipe
          pkgs.bat-extras.batwatch
          pkgs.bat-extras.prettybat
        ];
      };
      home.shellAliases = {
        # a store path here goes stale in running shells after a bat bump and breaks the cache
        cat = "bat -pp";
      };
    };
}
