{ nixfiles, ... }:
{
  nixfiles.features.tunedVirtualGuest = {
    includes = [ nixfiles.features.tuned ];
    nixos = {
      services.tuned.recommend.virtual-guest = { };

      systemd.services.tuned.restartTriggers = [ "virtual-guest" ];
    };
  };
}
