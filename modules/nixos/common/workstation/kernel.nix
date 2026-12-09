{
  flake.modules.nixos.workstation = {
    boot = {
      kernelParams = [
        "nowatchdog"
        "boot.shell_on_fail"
        "8250.nr_uarts=0"
      ];

      # watchdog modules
      blacklistedKernelModules = [
        "sp5100_tco"
        "iTCO_wdt"
      ];
    };
  };
}
