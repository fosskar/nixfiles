{
  nixfiles.features.gpu.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      hardware.graphics.enable = true;

      environment.systemPackages = [
        pkgs.clinfo
        pkgs.vulkan-tools
        pkgs.libva-utils
      ];

      users.groups.video.members = lib.mkAfter config.users.groups.wheel.members;
    };
}
