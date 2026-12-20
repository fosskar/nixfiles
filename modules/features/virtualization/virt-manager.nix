{
  nixfiles.features.virt-manager.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      programs.virt-manager.enable = true;

      users.groups.libvirtd.members = lib.mkAfter config.users.groups.wheel.members;

      virtualisation.libvirtd = {
        enable = true;
        qemu.package = pkgs.qemu_kvm;
      };

      virtualisation.spiceUSBRedirection.enable = true;
    };
}
