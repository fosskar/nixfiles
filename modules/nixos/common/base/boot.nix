{
  nixfiles.features.base.nixos =
    { lib, ... }:
    {
      boot = {
        initrd.availableKernelModules = [
          "ahci"
          "xhci_pci"
          "sd_mod"
          "sr_mod"
        ];

        kernelParams = [ "logo.nologo" ];

        # nix >=2.30 builds in /nix/var/nix/builds, not /tmp, so tmpfs is safe on builders
        tmp.useTmpfs = lib.mkDefault true;

        loader.generationsDir.copyKernels = true;
      };
    };
}
