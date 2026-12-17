{
  nixfiles.features.workstation.nixos =
    {
      lib,
      config,
      inputs,
      ...
    }:
    {
      assertions = [
        {
          assertion = config.programs.nh.enable -> config.programs.nh.flake != null;
          message = "programs.nh.flake must be set when nh is enabled";
        }
      ];

      boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

      programs.nix-ld.enable = true;

      nix.settings = {
        nix-path = [ "nixpkgs=${inputs.nixpkgs}" ];
        # direnv gc roots: keep build-time deps of dev shells alive
        keep-outputs = lib.mkDefault true;
      };

      services.envfs.enable = lib.mkDefault true;

      programs.nh = {
        enable = lib.mkDefault true;
        clean = {
          enable = lib.mkDefault true;
          extraArgs = lib.mkDefault "--keep 5 --keep-since 3d";
        };
      };
    };
}
