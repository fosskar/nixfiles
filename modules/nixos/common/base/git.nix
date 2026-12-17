{
  nixfiles.features.base.nixos =
    { pkgs, ... }:
    {
      programs.git = {
        enable = true;
        package = pkgs.gitMinimal;
      };
    };
}
