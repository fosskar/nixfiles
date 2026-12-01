let
  mlPort = 3003;
in
{
  flake.modules.nixos.immich =
    {
      flake-self,
      config,
      lib,
      pkgs,
      ...
    }:
    let
      serviceName = "immich";
      localHost = "${serviceName}.${flake-self.domains.local}";
      publicHost = "${serviceName}.${flake-self.domains.public}";
      listenAddress = "0.0.0.0";
      listenPort = 2283;
      listenUrl = "http://127.0.0.1:${toString listenPort}";
      apiMetricsPort = 2284;
      msMetricsPort = 2285;
      mlUrl = "http://${flake-self.hosts.nixworker.lan}:${toString mlPort}";
    in
    {
      clan.core.vars.generators.immich = {
        files = {
          "oauth-client-secret-hash" = {
            owner = "authelia-main";
            group = "authelia-main";
          };
          "oauth-client-secret" = {
            owner = "immich";
            group = "immich";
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

      # maps authelia group membership to the immich role claim consumed
      # via oauth.roleClaim below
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
            public = false;
            consent_mode = "implicit";
            authorization_policy = "users";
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
            response_types = [ "code" ];
            grant_types = [ "authorization_code" ];
            claims_policy = "immich_policy";
          }
        ];
      };

      # photos and videos are large, written once and read sequentially
      nixfiles.zfs.datasets."tank/apps/immich".properties.recordsize = "1M";
      services.sanoid.datasets."tank/apps/immich".useTemplate = [ "standard" ];

      services.immich = {
        enable = true;
        host = listenAddress;
        mediaLocation = "/tank/apps/immich";

        accelerationDevices = [
          "/dev/nvidia0"
          "/dev/nvidiactl"
          "/dev/nvidia-uvm"
          "/dev/nvidia-uvm-tools"
        ];

        # offloaded to immichMl on nixworker (Intel Arc Pro B50) so ML does not
        # contend for VRAM with resident llama-cpp, stt-server, and tts-server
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

          # break-glass admin login when authelia is unavailable
          passwordLogin.enabled = true;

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
            from = "Immich <${flake-self.smtp.from}>";
            replyTo = flake-self.smtp.from;
            transport = {
              host = flake-self.smtp.host;
              port = flake-self.smtp.port;
              username._secret = config.clan.core.vars.generators.smtp.files.username.path;
              password._secret = config.clan.core.vars.generators.smtp.files.password.path;
            };
          };

          oauth = {
            enabled = true;
            buttonText = "Login with Authelia";
            clientId = "immich";
            clientSecret._secret = config.clan.core.vars.generators.immich.files."oauth-client-secret".path;
            issuerUrl = "https://auth.${flake-self.domains.public}/.well-known/openid-configuration";
            scope = "openid profile email groups";
            roleClaim = "immich_role";
          };
        };
      };

      # the nixpkgs unit only requires /var/lib/immich; without this a failed
      # media mount lets immich write into the empty mount point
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

      services.homepage-dashboard.services = [
        {
          "media" = [
            {
              "Immich" = {
                href = "https://${localHost}";
                icon = "sh-immich";
                siteMonitor = listenUrl;
              };
            }
          ];
        }
      ];

      services.gatus.settings.endpoints = [
        {
          name = "Immich";
          url = "https://${localHost}/api/server/ping";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
        {
          name = "Immich (public)";
          url = "https://${publicHost}/api/server/ping";
          group = "public";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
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

  # remote immich machine-learning worker running OpenVINO on nixworker's Intel Arc Pro B50
  flake.modules.nixos.immichMl =
    {
      config,
      flake-self,
      lib,
      pkgs,
      ...
    }:
    let
      listenAddress = flake-self.hosts.${config.networking.hostName}.lan;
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
          # gunicorn 26 creates a control socket under $HOME/.gunicorn; DynamicUser has no writable home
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
        ip saddr ${flake-self.hosts.nixbox.lan} tcp dport ${toString mlPort} accept
      '';

      services.gatus.settings.endpoints = [
        {
          name = "Immich ML";
          url = "http://${listenAddress}:${toString mlPort}/ping";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
      ];
    };
}
