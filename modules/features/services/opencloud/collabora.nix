{ nixfiles, ... }:
let
  officeHost = "collabora.${nixfiles.domains.local}";
in
{
  nixfiles.features.opencloud.collabora = {
    exports.gatus = [
      {
        name = "Collabora";
        url = "https://${officeHost}/hosting/discovery";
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
        pkgs,
        ...
      }:
      let
        localHost = lib.removePrefix "https://" config.services.opencloud.url;
        collaboraPort = 9980;
        # bind-mounted to /usr/share/fonts/collabora so coolwsd-systemplate-setup copies them into the jail
        collaboraFonts = pkgs.symlinkJoin {
          name = "collabora-fonts";
          paths = [
            pkgs.liberation_ttf
            pkgs.dejavu_fonts
            pkgs.carlito
            pkgs.caladea
          ];
        };
      in
      {
        services.collabora-online = {
          enable = true;
          port = collaboraPort;
          aliasGroups = [ { host = "https://${localHost}:443"; } ];
          settings = {
            logging.level_startup = "warning";
            net.listen = "loopback";
            ssl.enable = false;
            ssl.termination = true;
          };
        };

        # wait for coolwsd to serve /hosting/discovery before opencloud starts
        systemd.services.coolwsd-systemplate-setup = {
          unitConfig.RequiresMountsFor = [ "/usr/share/fonts/collabora" ];
          restartTriggers = [ collaboraFonts ];
        };
        systemd.services.coolwsd = {
          requires = [ "coolwsd-systemplate-setup.service" ];
          partOf = [ "coolwsd-systemplate-setup.service" ];
          serviceConfig.ExecStartPost =
            "${lib.getExe pkgs.curl} -gsf -o /dev/null --retry 60 --retry-connrefused --retry-delay 1 "
            + "http://[::1]:${toString collaboraPort}/hosting/discovery";
        };

        fileSystems."/usr/share/fonts/collabora" = {
          device = "${collaboraFonts}/share/fonts";
          fsType = "none";
          options = [ "bind" ];
        };

        services.opencloud.environment = {
          COLLABORATION_APP_NAME = "CollaboraOnline";
          COLLABORATION_APP_PRODUCT = "Collabora";
          COLLABORATION_APP_ADDR = "https://${officeHost}";
          COLLABORATION_WOPI_SRC = "https://${localHost}";
          # collabora doesn't support WOPI proof keys
          COLLABORATION_APP_PROOF_DISABLE = "true";
        };

        # collaboration service refuses startup when document server unreachable
        systemd.services.opencloud = {
          after = [ "coolwsd.service" ];
          wants = [ "coolwsd.service" ];
        };

        # coolwsd with net.proto=all + net.listen=loopback binds [::1] only
        services.caddy.virtualHosts.${officeHost}.extraConfig = ''
          reverse_proxy http://[::1]:${toString collaboraPort}
        '';
      };
  };
}
