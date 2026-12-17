{ nixfiles, ... }:
{
  nixfiles.features.virtManager.includes = [ nixfiles.features.libvirt ];
  nixfiles.features.virtManager.nixos =
    { config, lib, ... }:
    {
      programs.virt-manager.enable = true;

      users.groups.libvirtd.members = lib.mkAfter config.users.groups.wheel.members;

      virtualisation.spiceUSBRedirection.enable = true;
    };
}
