{
  nixfiles.features.workstation.nixos =
    { lib, pkgs, ... }:
    {
      time.timeZone = "Europe/Berlin";
      services.xserver.xkb.layout = "de";

      security.sudo-rs.wheelNeedsPassword = false;

      programs.dconf.enable = true;
      services.gvfs.enable = lib.mkDefault true;
      programs.gnome-disks.enable = lib.mkDefault true;

      # graphical-desktop.nix defaults speechd on (1.3 GB of espeak-ng/mbrola voices)
      services.speechd.enable = false;

      environment = {
        systemPackages = [
          pkgs.brightnessctl
          pkgs.pdfcraft
          pkgs.photocraft
          pkgs.proton-pass-cli
          pkgs.vectorcraft
        ];
        sessionVariables.PROTON_PASS_LINUX_KEYRING = "dbus";
      };
    };
}
