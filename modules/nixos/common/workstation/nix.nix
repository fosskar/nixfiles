{
  flake.modules.nixos.workstation =
    {
      lib,
      config,
      inputs,
      ...
    }:
    {
      # srvos.desktop already sets nix.daemonCPUSchedPolicy = "idle"

      assertions = [
        {
          assertion = config.programs.nh.enable -> config.programs.nh.flake != null;
          message = "programs.nh.flake must be set when nh is enabled";
        }
      ];

      # cross-build for aarch64 (e.g. nix-on-droid, ha-green)
      boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

      # allow running unpatched binaries (editor LSPs, AppImages, etc.)
      programs.nix-ld.enable = true;

      nix.settings = {
        nix-path = [ "nixpkgs=${inputs.nixpkgs}" ];
        # direnv gc roots: keep build-time deps of dev shells alive
        keep-outputs = lib.mkDefault true;
      };

      # envfs: fuse mount on /usr/bin that resolves shebangs dynamically
      # makes #!/usr/bin/python3, #!/usr/bin/env bash, etc. work for unpatched scripts
      services.envfs.enable = lib.mkDefault true;

      # nh - nix helper for desktop users (flake path set in users/simon)
      programs.nh = {
        enable = lib.mkDefault true;
        clean = {
          enable = lib.mkDefault true;
          extraArgs = lib.mkDefault "--keep 5 --keep-since 3d";
        };
      };
    };
}
