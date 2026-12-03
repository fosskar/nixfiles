{
  flake.modules.nixos.workstation =
    { lib, pkgs, ... }:
    {
      boot = {
        kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;

        kernelParams = [
          # disable watchdog timer
          "nowatchdog"

          # drop into emergency shell in initrd on boot failure
          "boot.shell_on_fail"

          # disable legacy serial port probing - no real serial ports on modern workstations
          "8250.nr_uarts=0"
        ];

        # watchdog modules not needed on workstation
        blacklistedKernelModules = [
          "sp5100_tco" # amd ryzen watchdog
          "iTCO_wdt" # intel watchdog
        ];
      };
    };
}
