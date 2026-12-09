{ pkgs, ... }:
{
  # spare 1TB disk unused by zpool (so hd-idle ignores it); park after ~10min to save ~5W
  services.udev.extraRules = ''
    ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", ENV{ID_SERIAL_SHORT}=="Z9CBK75S", RUN+="${pkgs.hdparm}/bin/hdparm -S 120 /dev/%k"
  '';
}
