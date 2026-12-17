{
  nixfiles.features.powertop.nixos =
    { pkgs, ... }:
    {
      powerManagement.powertop.enable = true;
      environment.systemPackages = [ pkgs.powertop ];
    };
}
