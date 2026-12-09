{
  flake.modules.nixos.workstation =
    { lib, pkgs, ... }:
    {
      hardware.bluetooth = {
        enable = lib.mkDefault true;
        package = pkgs.bluez5-experimental;
        settings.General = {
          JustWorksRepairing = "always";
          Experimental = true;
        };
      };
    };
}
