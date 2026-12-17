{
  nixfiles.features.upower.nixos =
    { lib, ... }:
    {
      services.upower = {
        enable = true;
        # default HybridSleep fails with protectKernelImage (nohibernate)
        criticalPowerAction = lib.mkDefault "PowerOff";
      };
    };
}
