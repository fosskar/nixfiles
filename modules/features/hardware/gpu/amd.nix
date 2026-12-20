{
  nixfiles.features.gpu.amd.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      hardware = {
        graphics = {
          enable = true;
          enable32Bit = true;
        };

        amdgpu = {
          initrd.enable = true;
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
    };

  nixfiles.features.gpu.amd.overclock.nixos = {
    hardware.amdgpu.overdrive.enable = true;
    services.lact.enable = true;
    preservation.preserveAt."/persist".directories = [ "/etc/lact" ];
  };
}
