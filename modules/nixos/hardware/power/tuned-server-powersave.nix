{ nixfiles, ... }:
{
  nixfiles.features.tunedServerPowersave = {
    includes = [ nixfiles.features.tuned ];
    nixos = {
      services.tuned.recommend.server-powersave = { };

      systemd.services.tuned.restartTriggers = [ "server-powersave" ];
    };
  };
}
