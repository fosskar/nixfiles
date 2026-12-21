{ nixfiles, ... }:
let
  mlPort = 3003;
  serviceName = "immich";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenPort = 2283;
  listenUrl = "http://127.0.0.1:${toString listenPort}";
in
{
  nixfiles.features.immich = {
    exports.homepage = [
      {
        "apps" = [
          {
            "Immich" = {
              href = "https://${localHost}";
              icon = "sh-immich";
              description = "photos, videos";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Immich";
        url = "https://${localHost}/api/server/ping";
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
        publicHost = "${serviceName}.${nixfiles.domains.public}";
        listenAddress = "0.0.0.0";
        apiMetricsPort = 2284;
        msMetricsPort = 2285;
        mlUrl = "http://${nixfiles.hosts.nixworker.lan}:${toString mlPort}";
      in
      {
        clan.core.vars.generators.immich = {
          files = {
            "oauth-client-secret-hash" = {
              owner = "authelia-main";
              group = "authelia-main";
              restartUnits = [ "authelia-main.service" ];
            };
            "oauth-client-secret" = {
              owner = "immich";
              group = "immich";
              restartUnits = [ "pocket-id-provision.service" ];
            };
          };

          runtimeInputs = [
            pkgs.pwgen
            pkgs.authelia
          ];
          script = ''
            SECRET=$(pwgen -s 64 1)
            authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/oauth-client-secret-hash"
            echo -n "$SECRET" > "$out/oauth-client-secret"
          '';
        };

        services.authelia.instances.main.settings = {
          definitions.user_attributes.immich_role.expression = ''"admin" in groups ? "admin" : "user"'';
          identity_providers.oidc.claims_policies.immich_policy.custom_claims.immich_role.attribute =
            "immich_role";
          identity_providers.oidc.clients = [
            {
              client_id = "immich";
              client_name = "Immich";
              client_secret = "{{ secret \"${
                config.clan.core.vars.generators.immich.files."oauth-client-secret-hash".path
              }\" }}";
              consent_mode = "implicit";
              authorization_policy = "users";
              require_pkce = true;
              pkce_challenge_method = "S256";
              token_endpoint_auth_method = "client_secret_post";
              redirect_uris = [
                "https://${localHost}/auth/login"
                "https://${localHost}/user-settings"
                "https://${publicHost}/auth/login"
                "https://${publicHost}/user-settings"
                "app.immich:///oauth-callback"
              ];
              scopes = [
                "openid"
                "profile"
                "email"
                "groups"
              ];
              claims_policy = "immich_policy";
            }
          ];
        };

        local.pocket-id.groups = {
          admin.customClaims.immich_role = "admin";
          user.customClaims.immich_role = "user";
        };

        local.pocket-id.clients.immich = {
          name = "Immich";
          launchURL = "https://${publicHost}";
          logoUrl = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/svg/immich.svg";
          allowedGroups = [
            "user"
            "admin"
          ];
          callbackURLs = [
            "https://${localHost}/auth/login"
            "https://${localHost}/user-settings"
            "https://${publicHost}/auth/login"
            "https://${publicHost}/user-settings"
            "app.immich:///oauth-callback"
          ];
          secretFile = config.clan.core.vars.generators.immich.files."oauth-client-secret".path;
        };

        # photos and videos are large, written once and read sequentially
        local.zfs.datasets."tank/apps/immich".properties.recordsize = "1M";
        services.sanoid.datasets."tank/apps/immich".useTemplate = [ "standard" ];

        services.immich = {
          enable = true;
          host = listenAddress;
          port = listenPort;
          mediaLocation = "/tank/apps/immich";

          accelerationDevices = [
            "/dev/nvidia0"
            "/dev/nvidiactl"
            "/dev/nvidia-uvm"
            "/dev/nvidia-uvm-tools"
          ];

          # offloaded to immich-ml on nixworker to avoid VRAM contention
          machine-learning.enable = false;

          environment = {
            IMMICH_TELEMETRY_INCLUDE = "all";
            # default 8082 collides with homepage-dashboard on this host
            IMMICH_API_METRICS_PORT = toString apiMetricsPort;
            IMMICH_MICROSERVICES_METRICS_PORT = toString msMetricsPort;
          };

          settings = {
            server = {
              externalDomain = "https://${publicHost}";
              loginPageMessage = "henlo";
            };

            # clan.core.postgresql dumps immich before borgbackup runs
            backup.database.enabled = false;

            passwordLogin.enabled = false;

            storageTemplate.enabled = true;

            ffmpeg = {
              accel = "nvenc";
              preset = "slow";
              targetVideoCodec = "hevc";
              acceptedVideoCodecs = [
                "h264"
                "hevc"
              ];
              crf = 25;
            };

            # no external libraries configured
            library.scan.enabled = false;

            # default 03:00 collides with borgbackup-job-storagebox on tank
            integrityChecks = {
              missingFiles.cronExpression = "0 5 * * *";
              untrackedFiles.cronExpression = "0 5 * * *";
              checksumFiles.cronExpression = "0 5 * * 0";
            };

            machineLearning = {
              urls = [ mlUrl ];
              clip.modelName = "ViT-SO400M-16-SigLIP2-384__webli";
              # PP-OCRv5_mobile overflows FP16 (v2) to NaN on Intel Arc OpenVINO
              ocr.modelName = "PP-OCRv6_medium";
            };

            notifications.smtp = {
              enabled = true;
              from = "Immich <${nixfiles.features.smtp.meta.from}>";
              replyTo = nixfiles.features.smtp.meta.from;
              transport = {
                host = nixfiles.features.smtp.meta.host;
                port = nixfiles.features.smtp.meta.port;
                username._secret = config.clan.core.vars.generators.smtp.files.username.path;
                password._secret = config.clan.core.vars.generators.smtp.files.password.path;
              };
            };

            oauth = {
              enabled = true;
              buttonText = "Login with Authelia";
              clientId = "immich";
              clientSecret._secret = config.clan.core.vars.generators.immich.files."oauth-client-secret".path;
              issuerUrl = "https://auth.${nixfiles.domains.public}/.well-known/openid-configuration";
              scope = "openid profile email groups";
              roleClaim = "immich_role";
            };
          };
        };

        # nixpkgs unit only requires /var/lib/immich; guard media mount too
        systemd.services.immich-server.unitConfig.RequiresMountsFor = [
          config.services.immich.mediaLocation
        ];

        # recursive: ~61k dirs (thumbs, upload) in 2026-10, a few MB of marks
        security.audit.rules = [
          "-a always,exit -F dir=${config.services.immich.mediaLocation} -F perm=wa -F uid!=immich -k immich_tamper"
        ];

        services.victoriametrics.prometheusConfig.scrape_configs =
          lib.mkIf config.services.victoriametrics.enable
            [
              {
                job_name = "immich";
                scrape_interval = "30s";
                static_configs = [
                  {
                    targets = [
                      "127.0.0.1:${toString apiMetricsPort}"
                      "127.0.0.1:${toString msMetricsPort}"
                    ];
                    labels = {
                      machine = config.networking.hostName;
                      source = "local";
                      type = "immich";
                    };
                  }
                ];
              }
            ];

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy ${listenUrl}
          request_body {
            max_size 50GB
          }
        '';

        clan.core.postgresql.enable = true;
        clan.core.postgresql.databases.immich = {
          create.enable = false;
          restore.stopOnRestore = [
            "immich-server.service"
            "redis-immich.service"
          ];
        };

        environment.systemPackages = [ pkgs.immich-go ];
      };
  };

  # remote immich machine-learning worker running OpenVINO on nixworker's Intel Arc Pro B50
  nixfiles.features.immich.ml = {
    exports.gatus = host: [
      {
        name = "Immich ML";
        url = "http://${host.lan}:${toString mlPort}/ping";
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
        listenAddress = nixfiles.hosts.${config.networking.hostName}.lan;
        cacheDir = "/var/cache/immich-ml";
      in
      {
        systemd.services.immich-machine-learning = {
          description = "Immich machine learning (OpenVINO)";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          wantedBy = [ "multi-user.target" ];
          environment = {
            IMMICH_HOST = listenAddress;
            IMMICH_PORT = toString mlPort;
            MACHINE_LEARNING_WORKERS = "1";
            MACHINE_LEARNING_WORKER_TIMEOUT = "120";
            MACHINE_LEARNING_CACHE_FOLDER = cacheDir;
            XDG_CACHE_HOME = cacheDir;
            MACHINE_LEARNING_MODEL_REVISION = "v2";
            OCL_ICD_VENDORS = "/run/opengl-driver/etc/OpenCL/vendors";
            # gunicorn 26 needs writable $HOME/.gunicorn; DynamicUser has none
            GUNICORN_CMD_ARGS = "--no-control-socket";
          };
          serviceConfig = {
            ExecStart = lib.getExe pkgs.immich-ml;
            DynamicUser = true;
            SupplementaryGroups = [
              "render"
              "video"
            ];
            CacheDirectory = "immich-ml";
            # keep preprocessing fed under nixbot builds without starving builds or user.slice (1000)
            CPUWeight = 300;
            Restart = "on-failure";
            RestartSec = 3;

            CapabilityBoundingSet = "";
            DeviceAllow = [ "char-drm rw" ];
            DevicePolicy = "closed";
            LockPersonality = true;
            NoNewPrivileges = true;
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
              "AF_UNIX"
            ];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            UMask = "0077";
          };
        };

        # immich-ml has no authentication; only nixbox may connect
        networking.firewall.extraInputRules = ''
          ip saddr ${nixfiles.hosts.nixbox.lan} tcp dport ${toString mlPort} accept
        '';
      };
  };
}
