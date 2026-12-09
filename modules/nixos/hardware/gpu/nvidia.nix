{
  flake.modules.nixos.nvidiaGpu =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      nixpkgs.config = {
        allowUnsupportedSystem = lib.mkForce false;
        cudaCapabilities = [ "12.0" ];
      };

      nix.settings = {
        substituters = [ "https://cache.nixos-cuda.org" ];
        trusted-public-keys = [
          "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
        ];
      };

      # default cudaCapabilities so cache.nixos-cuda.org hits instead of rebuilding torch/whisper
      _module.args.cudaPkgs = import pkgs.path {
        inherit (pkgs.stdenv.hostPlatform) system;
        config = {
          allowUnfree = true;
          cudaSupport = true;
        };
      };

      boot.kernelParams = [ "pci=realloc" ];

      hardware.graphics.enable = true;

      environment.systemPackages = [
        pkgs.clinfo
        pkgs.vulkan-tools
        pkgs.libva-utils
        pkgs.nvtop
      ];

      users.groups.video.members = lib.mkAfter config.users.groups.wheel.members;

      hardware.nvidia = {
        # beta 595.45.04 does not build against linux 7.2 (https://redirect.github.com/NixOS/nixpkgs/issues/554125)
        branch = "new_feature";

        # blackwell+ requires open modules
        open = true;
        modesetting.enable = true;
        nvidiaPersistenced = true;
      };

      hardware.nvidia-container-toolkit.enable = true;

      # defer switch to reboot to avoid driver/library version mismatch
      system.switch.inhibitors.nvidia-driver = config.hardware.nvidia.package.version;

      services.xserver.videoDrivers = [ "nvidia" ];
    };
}
