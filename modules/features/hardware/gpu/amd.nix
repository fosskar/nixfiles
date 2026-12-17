{
  nixfiles.features.amd-gpu.nixos =
    {
      config,
      lib,
      options,
      pkgs,
      ...
    }:
    {
      config = {
        hardware = {
          graphics = {
            enable = true;
            enable32Bit = true;
          };

          amdgpu = {
            initrd.enable = true;
            overdrive.enable = true;
            opencl.enable = true;
          };
        };

        environment.systemPackages = [
          pkgs.clinfo
          pkgs.vulkan-tools
          pkgs.mesa-demos
          pkgs.libva-utils
          pkgs.radeontop
        ];

        users.groups.video.members = lib.mkAfter config.users.groups.wheel.members;

        services.xserver.videoDrivers = [ "modesetting" ];

        services.lact.enable = true;
      }
      // lib.optionalAttrs (options ? preservation) {
        preservation.preserveAt."/persist".directories = lib.mkIf config.services.lact.enable [
          "/etc/lact"
        ];
      };
    };
}
