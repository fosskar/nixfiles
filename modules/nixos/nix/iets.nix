{
  nixfiles.features.iets.nixos =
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
