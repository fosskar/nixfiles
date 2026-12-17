{
  nixfiles.features.grub.nixos =
    { lib, ... }:
    {
      boot.loader.grub = {
        enable = true;
        copyKernels = lib.mkDefault true;
        efiSupport = lib.mkDefault true;
        efiInstallAsRemovable = lib.mkDefault true;
        splashImage = null;
      };
    };
}
