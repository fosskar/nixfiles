# shared traefik base (entrypoints, acme, logs); other modules merge in routes
{
  flake.modules.nixos.traefik =
    {
      flake-self,
      config,
      lib,
      options,
      pkgs,
      ...
    }:
    let
      inherit (flake-self.domains) acmeEmail;
      metricsAddress = "127.0.0.1:8082";
    in
    {
      options.nixfiles.traefik.localPlugins = lib.mkOption {
        type = lib.types.attrsOf lib.types.package;
        default = { };
        description = "plugin sources by module name, loaded via experimental.localPlugins";
      };

      config = {
        # traefik reads plugins-local/src/<module> relative to its working
        # directory; a store tree needs no runtime setup in the traefik-owned
        # state dir, where tmpfiles refuses root-owned paths
        systemd.services.traefik.serviceConfig.WorkingDirectory =
          lib.mkIf (config.nixfiles.traefik.localPlugins != { })
            (
              lib.mkForce (
                pkgs.linkFarm "traefik-local-plugins" (
                  lib.mapAttrsToList (moduleName: src: {
                    name = "plugins-local/src/${moduleName}";
                    path = src;
                  }) config.nixfiles.traefik.localPlugins
                )
              )
            );

        services.traefik = {
          enable = true;

          staticConfigOptions = {
            log.level = lib.mkDefault "WARN";

            entryPoints = {
              web = {
                address = ":80";
                http.redirections.entryPoint = {
                  to = "websecure";
                  scheme = "https";
                };
              };
              websecure = {
                address = ":443";
                http = {
                  middlewares = lib.optionals config.services.crowdsec.enable [ "crowdsec@file" ];
                };
                http3 = { };
                # readTimeout is 0 for netbird's grpc streams; this bounds how
                # many a single connection can hold open (default 250)
                http2.maxConcurrentStreams = 64;
              };
              metrics.address = metricsAddress;
            };

            certificatesResolvers.letsencrypt.acme = {
              email = acmeEmail;
              storage = "/var/lib/traefik/acme.json";
              tlsChallenge = { };
            };

            metrics.prometheus = {
              entryPoint = "metrics";
              buckets = [
                0.1
                0.3
                1.2
                5.0
              ];
              addEntryPointsLabels = true;
              addRoutersLabels = true;
              addServicesLabels = true;
            };

            accessLog = {
              filePath = "/var/log/traefik/access.log";
              format = "json";
            };
          };
        };

        services.telegraf.extraConfig.inputs.prometheus = lib.mkIf config.services.telegraf.enable [
          {
            urls = [ "http://${metricsAddress}/metrics" ];
          }
        ];

        services.grafana.provision.dashboards.settings.providers = [
          {
            name = "traefik";
            folder = "Security";
            options.path = ./traefik.dashboard.json;
          }
        ];

        systemd.services.traefik.serviceConfig = {
          StateDirectory = "traefik";
          ProtectSystem = lib.mkForce "strict";
          ReadWritePaths = [ "/var/log/traefik" ];
          LockPersonality = true;
          ProcSubset = "pid";
          ProtectClock = true;
          ProtectControlGroups = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectProc = "invisible";
          RemoveIPC = true;
          RestrictAddressFamilies = [
            "AF_UNIX"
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
        };

        # traefik reopens access.log on USR1; crowdsec file acquisition follows rotation
        services.logrotate.settings."/var/log/traefik/access.log" = {
          frequency = "daily";
          rotate = 7;
          compress = true;
          delaycompress = true;
          missingok = true;
          notifempty = true;
          su = "traefik traefik";
          postrotate = "systemctl kill --signal=USR1 traefik.service";
        };

        systemd.tmpfiles.rules = [
          "d /var/log/traefik 0755 traefik traefik -"
        ];

        networking.firewall = {
          allowedTCPPorts = [
            80
            443
          ];
          allowedUDPPorts = [
            443 # HTTP/3 (QUIC)
          ];
        };
      }
      // lib.optionalAttrs (options ? preservation) {
        preservation.preserveAt."/persist".directories = [
          {
            directory = "/var/lib/traefik";
            user = "traefik";
            group = "traefik";
          }
        ];
      };
    };
}
