{ nixfiles, ... }:
{
  nixfiles.features.virt-manager.includes = [ nixfiles.features.libvirt ];
  nixfiles.features.virt-manager.nixos =
    { config, lib, ... }:
    {
      programs.virt-manager.enable = true;

      users.groups.libvirtd.members = lib.mkAfter config.users.groups.wheel.members;

      virtualisation.spiceUSBRedirection.enable = true;
    };
}
