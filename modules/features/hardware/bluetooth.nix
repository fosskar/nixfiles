{
  nixfiles.features.bluetooth = {
    nixos =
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

    homeManager = _: {
      services.mpris-proxy.enable = true;
    };
  };
}
