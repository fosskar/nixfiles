{
  nixfiles.features.workstation.nixos = {
    boot = {
      kernelParams = [
        "nowatchdog"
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
