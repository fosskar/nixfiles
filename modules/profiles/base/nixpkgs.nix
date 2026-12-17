{
  nixfiles.profiles.base.nixos =
    {
      config,
      lib,
      self,
      ...
    }:
    {
      # reuse the single flake-wide nixpkgs instance instead of re-evaluating per machine
      nixpkgs.pkgs = lib.mkDefault self.pkgs.${config.nixpkgs.hostPlatform.system};
    };
}
