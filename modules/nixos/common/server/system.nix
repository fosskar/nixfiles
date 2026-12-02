{
  flake.modules.nixos.server =
    { lib, ... }:
    {
      environment.stub-ld.enable = lib.mkDefault false;

      # few generations, small /boot (srvos server profile sets the same)
      boot.loader.grub.configurationLimit = lib.mkDefault 5;
      boot.loader.systemd-boot.configurationLimit = lib.mkDefault 5;

      systemd = {
        enableEmergencyMode = false;
        targets = {
          sleep.enable = false;
          suspend.enable = false;
          hibernate.enable = false;
          hybrid-sleep.enable = false;
        };
        sleep.settings.Sleep = {
          AllowSuspend = lib.mkDefault "no";
          AllowHibernation = lib.mkDefault "no";
        };
        settings.Manager = {
          RuntimeWatchdogSec = lib.mkDefault "15s";
          RebootWatchdogSec = lib.mkDefault "30s";
          KExecWatchdogSec = lib.mkDefault "1m";
        };
        network.networks = {
          # clan sets multicastdns on these defaults without a match section
          "99-ethernet-default-dhcp".enable = lib.mkDefault false;
          "99-wireless-client-dhcp".enable = lib.mkDefault false;
        };
      };

      environment.variables.BROWSER = "echo";
      fonts.fontconfig.enable = lib.mkDefault false;

      xdg = {
        autostart.enable = lib.mkDefault false;
        icons.enable = lib.mkDefault false;
        menus.enable = lib.mkDefault false;
        mime.enable = lib.mkDefault false;
        sounds.enable = lib.mkDefault false;
      };
    };
}
