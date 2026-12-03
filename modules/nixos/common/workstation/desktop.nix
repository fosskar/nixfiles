{
  flake.modules.nixos.workstation =
    { lib, pkgs, ... }:
    {
      time.timeZone = "Europe/Berlin";
      services.xserver.xkb.layout = "de";

      security = {
        polkit.enable = true;
        sudo-rs.wheelNeedsPassword = false;
      };

      # dconf - settings backend for GTK/GNOME apps
      programs.dconf.enable = true;

      # gvfs: network shares/MTP/trash for non-kde file managers
      services.gvfs.enable = lib.mkDefault true;

      # gnome-disks - disk management GUI (uses gvfs/udisks)
      programs.gnome-disks.enable = lib.mkDefault true;

      # nixpkgs' graphical-desktop.nix defaults speech-dispatcher on for any
      # graphical session (screen-reader support); its closure is 1.3 GB of
      # espeak-ng and mbrola voices and nothing here speaks
      services.speechd.enable = false;

      environment = {
        systemPackages = [
          pkgs.brightnessctl
          pkgs.proton-pass-cli
        ];
        sessionVariables.PROTON_PASS_LINUX_KEYRING = "dbus";
      };
    };
}
