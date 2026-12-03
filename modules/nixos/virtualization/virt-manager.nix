{ config, ... }:
let
  libvirtModule = config.flake.modules.nixos.libvirt;
in
{
  flake.modules.nixos.virtManager =
    { config, lib, ... }:
    {
      imports = [ libvirtModule ];

      programs.virt-manager.enable = true;

      users.groups.libvirtd.members = lib.mkAfter config.users.groups.wheel.members;

      virtualisation.spiceUSBRedirection.enable = true;
    };
}
