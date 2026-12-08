{
  flake.modules.nixos.iets =
    {
      inputs,
      pkgs,
      ...
    }:
    {
      environment.systemPackages = [
        inputs.iets.packages.${pkgs.stdenv.hostPlatform.system}.default
      ];
    };
}
