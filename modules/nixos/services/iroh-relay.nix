{ config, ... }:
let
  domain = "relay.${config.flake.domains.public}";
in
{
  nixfiles.features.irohRelay = {
    exports.gatus = [
      {
        name = "Iroh Relay";
        url = "https://${domain}/ping";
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
        # bind 0.0.0.0 for netbird-proxy (wt0); firewall keeps 3340 closed on wan
        bindAddr = "0.0.0.0:3340";
        metricsAddr = "127.0.0.1:9095";
        configFile = (pkgs.formats.toml { }).generate "iroh-relay.toml" {
          enable_relay = true;
          http_bind_addr = bindAddr;
          enable_quic_addr_discovery = false;
          enable_metrics = true;
          metrics_bind_addr = metricsAddr;
          # placeholder selects SharedToken mode; IROH_RELAY_ACCESS_TOKEN replaces it at runtime
          access.shared_token = [ "overridden-by-env" ];
        };
      in
      {
        clan.core.vars.generators.iroh-relay = {
          files.access-token.deploy = false;
          files.env.restartUnits = [ "iroh-relay.service" ];
          runtimeInputs = [ pkgs.openssl ];
          script = ''
            token=$(openssl rand -hex 32)
            printf '%s' "$token" > "$out/access-token"
            printf 'IROH_RELAY_ACCESS_TOKEN=%s\n' "$token" > "$out/env"
          '';
        };

        systemd.services.iroh-relay = {
          description = "iroh relay server";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            EnvironmentFile = config.clan.core.vars.generators.iroh-relay.files.env.path;
            ExecStart = "${lib.getExe pkgs.iroh-relay} --config-path ${configFile}";
            Restart = "on-failure";
            RestartSec = "5s";
            DynamicUser = true;
            CapabilityBoundingSet = [ "" ];
            AmbientCapabilities = [ "" ];
            LockPersonality = true;
            MemoryDenyWriteExecute = true;
            NoNewPrivileges = true;
            PrivateDevices = true;
            PrivateTmp = true;
            ProtectClock = true;
            ProtectControlGroups = true;
            ProtectHome = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectSystem = "strict";
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
            ];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            SystemCallArchitectures = "native";
            SystemCallFilter = [
              "@system-service"
              "~@privileged"
              "~@resources"
            ];
            UMask = "0077";
          };
        };

        services.telegraf.extraConfig.inputs.prometheus = lib.mkIf config.services.telegraf.enable [
          {
            urls = [ "http://${metricsAddr}/metrics" ];
          }
        ];
      };
  };
}
