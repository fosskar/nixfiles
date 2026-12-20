{
  nixfiles.profiles.workstation.nixos =
    {
      lib,
      config,
      ...
    }:
    {
      assertions = [
        {
          assertion = config.programs.nh.enable -> config.programs.nh.flake != null;
          message = "programs.nh.flake must be set when nh is enabled";
        }
      ];

      # direnv gc roots: keep build-time deps of dev shells alive
      nix.settings.keep-outputs = lib.mkDefault true;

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
