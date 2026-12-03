{ config, ... }:
{
  flake.modules.nixos.tunedVirtualGuest = {
    imports = [ config.flake.modules.nixos.tuned ];

    services.tuned.recommend.virtual-guest = { };

    systemd.services.tuned.restartTriggers = [ "virtual-guest" ];
  };
}
