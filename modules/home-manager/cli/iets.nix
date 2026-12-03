{
  flake.modules.homeManager.iets =
    {
      inputs,
      pkgs,
      ...
    }:
    {
      home.packages = [
        inputs.iets.packages.${pkgs.stdenv.hostPlatform.system}.default
      ];
    };
}
