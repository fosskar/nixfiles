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

      # plain nixpkgs with cudaSupport and default capabilities so
      # cache.nixos-cuda.org hits; the host-level cudaCapabilities override
      # above would otherwise force local rebuilds of torch, faster-whisper, etc.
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
        # beta 595.45.04 does not build against linux 7.2 (nixpkgs#554125)
        branch = "new_feature";
        #package = config.boot.kernelPackages.nvidiaPackages.stable; # Default
        #package = config.boot.kernelPackages.nvidiaPackages.beta;
        #package = config.boot.kernelPackages.nvidiaPackages.production;

        # blackwell+ requires open modules
        open = true;
        modesetting.enable = true;
        nvidiaPersistenced = true;
      };

      hardware.nvidia-container-toolkit.enable = true;

      # a live switch would pair new userspace libraries with the still loaded
      # old kernel module ("Driver/library version mismatch"); clan then only
      # registers the generation for the next boot
      system.switch.inhibitors.nvidia-driver = config.hardware.nvidia.package.version;

      services.xserver.videoDrivers = [ "nvidia" ];
    };
}
