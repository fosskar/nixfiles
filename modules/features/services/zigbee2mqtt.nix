let
  frontendPort = 8099;
in
{
  nixfiles.features.zigbee2mqtt = {
    # lan only: the router does not let nixbox (srv) reach this port, so no siteMonitor
    exports.homepage = host: [
      {
        "admin" = [
          {
            "Zigbee2MQTT" = {
              href = "http://${host.lan}:${toString frontendPort}";
              icon = "sh-zigbee2mqtt";
              description = "zigbee, smart home";
            };
          }
        ];
      }
    ];

    nixos =
      {
        config,
        lib,
        pkgs,
        utils,
        ...
      }:
      let
        cfg = config.services.zigbee2mqtt;
        serialPort = cfg.settings.serial.port or "";
        serialDeviceUnit =
          if lib.hasPrefix "/" serialPort then "${utils.escapeSystemdPath serialPort}.device" else null;
      in
      {
        clan.core.vars.generators.zigbee2mqtt = {
          dependencies = [ "mosquitto" ];
          prompts.network-key = {
            description = "zigbee network key, 16 comma-separated numbers (advanced.network_key)";
            persist = true;
          };
          files.network-key.deploy = false;
          files."secret.yaml".owner = "zigbee2mqtt";
          runtimeInputs = [
            pkgs.jq
            pkgs.openssl
          ];
          script = ''
            cp "$prompts/network-key" "$out/network-key"
            {
              printf 'network_key: [%s]\n' "$(cat "$prompts/network-key")"
              printf 'password: %s\n' "$(jq -R . < "$in/mosquitto/addons-password")"
              printf 'auth_token: %s\n' "$(openssl rand -hex 32)"
            } > "$out/secret.yaml"
          '';
        };

        services.zigbee2mqtt = {
          enable = true;
          # do not hang 90s on SIGTERM if mosquitto closed the socket mid-shutdown
          # https://redirect.github.com/Koenkk/zigbee2mqtt/issues/33873
          package = pkgs.zigbee2mqtt.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [ ./zigbee2mqtt-mqtt-disconnect.patch ];
          });
          settings = {
            # without it zigbee2mqtt migrates the regenerated file on every start
            version = 5;
            mqtt = {
              user = "addons";
              password = "!secret password";
            };
            serial.adapter = "ember";
            advanced = {
              network_key = "!secret network_key";
              # journald captures stdout; file logs would duplicate in /persist
              log_output = [ "console" ];
              log_level = "warning";
            };
            frontend = {
              enabled = true;
              port = frontendPort;
              auth_token = "!secret auth_token";
            };
          };
        };

        # wait for usb serial device before DeviceAllow; TRVs read local time from TZ
        # partOf ensures systemd stops zigbee2mqtt before mosquitto (including during switch-to-configuration)
        systemd.services.zigbee2mqtt = {
          after =
            lib.optional (serialDeviceUnit != null) serialDeviceUnit
            ++ lib.optional config.services.mosquitto.enable "mosquitto.service";
          requires = lib.optional (serialDeviceUnit != null) serialDeviceUnit;
          wants = lib.optional config.services.mosquitto.enable "mosquitto.service";
          partOf = lib.optional config.services.mosquitto.enable "mosquitto.service";
          environment.TZ = "Europe/Berlin";
        };

        systemd.tmpfiles.rules = [
          "L+ ${cfg.dataDir}/secret.yaml - - - - ${
            config.clan.core.vars.generators.zigbee2mqtt.files."secret.yaml".path
          }"
        ];

        networking.firewall.allowedTCPPorts = [ frontendPort ];
      };
  };
}
