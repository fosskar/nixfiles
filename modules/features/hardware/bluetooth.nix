{
  nixfiles.features.bluetooth = {
    nixos =
      { lib, pkgs, ... }:
      {
        hardware.bluetooth = {
          enable = lib.mkDefault true;
          package = pkgs.bluez5-experimental;
          # keep controller available for noctalia widget without powering on at boot
          powerOnBoot = lib.mkDefault false;
          settings.General = {
            JustWorksRepairing = "always";
            Experimental = true;
          };
        };
      };

    homeManager = _: {
      services.mpris-proxy.enable = true;
    };
  };
}
