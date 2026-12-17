{ config, inputs, ... }:
let
  localHost = "share.${config.flake.domains.local}";
  publicHost = "share.${config.flake.domains.public}";
  listenPort = 8094;
  listenUrl = "http://127.0.0.1:${toString listenPort}";
in
{
  nixfiles.features.pathshare = {
    exports.gatus = [
      {
        name = "Pathshare";
        url = "https://${publicHost}/healthz";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        config,
        lib,
        ...
      }:
      {
        imports = [ inputs.pathshare.nixosModules.default ];

        services.pathshare = {
          enable = true;
          listenAddress = "0.0.0.0:${toString listenPort}";
          publicUrl = "https://${publicHost}";
          allowRoots = [ "/tank/media" ];
          group = "wheel";
        };

        systemd.services.pathshare.serviceConfig.SupplementaryGroups = lib.optional (
          config.users.groups ? media
        ) "media";

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy ${listenUrl}
        '';
      };
  };
}
