{
  nixfiles.features.systemd-boot.nixos =
    { lib, ... }:
    {
      boot.loader.systemd-boot = {
        enable = true;
        editor = lib.mkDefault false;
      };
    };
}
