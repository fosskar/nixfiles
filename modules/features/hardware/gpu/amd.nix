{
  nixfiles.features.gpu.amd = {
    includes.gpu = true;

    nixos =
      { pkgs, ... }:
      {
        hardware = {
          graphics.enable32Bit = true;

          amdgpu = {
            initrd.enable = true;
            opencl.enable = true;
          };
        };

        environment.systemPackages = [
          pkgs.mesa-demos
          pkgs.radeontop
        ];

        services.xserver.videoDrivers = [ "modesetting" ];
      };
  };

  nixfiles.features.gpu.amd.overclock.nixos = {
    hardware.amdgpu.overdrive.enable = true;
    services.lact.enable = true;
    preservation.preserveAt."/persist".directories = [ "/etc/lact" ];
  };
}
