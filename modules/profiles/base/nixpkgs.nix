{
  nixfiles.profiles.base.nixos =
    {
      config,
      lib,
      nixfiles,
      ...
    }:
    {
      # reuse the single flake-wide nixpkgs instance instead of re-evaluating per machine
      nixpkgs.pkgs = lib.mkDefault nixfiles.pkgs.${config.nixpkgs.hostPlatform.system};
    };
}
