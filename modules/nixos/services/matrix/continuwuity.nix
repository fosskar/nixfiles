{
  flake.modules.nixos.matrix =
    {
      flake-self,
      config,
      lib,
      pkgs,
      ...
    }:
    let
      serviceName = "matrix";
      serverName = "fosskar.de";
      publicHost = "${serviceName}.${flake-self.domains.public}";
      listenPort = lib.head config.services.matrix-continuwuity.settings.global.port;
      listenUrl = "http://127.0.0.1:${toString listenPort}";
      oidcDiscoveryUrl = "https://auth.${flake-self.domains.public}";
    in
    {
      # separate generators so adding secrets does not rotate existing ones
      clan.core.vars.generators.continuwuity-oidc = {
        files."oauth-client-secret" = { };
        files."oauth-client-secret-hash" = {
          owner = "authelia-main";
          group = "authelia-main";
        };
        runtimeInputs = [
          pkgs.pwgen
          pkgs.authelia
        ];
        script = ''
          SECRET=$(pwgen -s 64 1)
          echo -n "$SECRET" > "$out/oauth-client-secret"
          authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/oauth-client-secret-hash"
        '';
      };

      clan.core.vars.generators.continuwuity-metrics = {
        files."token" = { };
        files."env" = { };
        runtimeInputs = [ pkgs.pwgen ];
        script = ''
          TOKEN=$(pwgen -s 48 1)
          printf '%s' "$TOKEN" > "$out/token"
          printf 'CONTINUWUITY_PROMETHEUS_METRICS_TOKEN=%s\n' "$TOKEN" > "$out/env"
        '';
      };

      services.authelia.instances.main.settings.identity_providers.oidc = {
        # continuwuity reads claims only from id_token and never calls /userinfo
        claims_policies.continuwuity.id_token = [
          "name"
          "preferred_username"
        ];
        clients = [
          {
            client_id = "continuwuity";
            client_name = "Continuwuity";
            client_secret = "{{ secret \"${
              config.clan.core.vars.generators.continuwuity-oidc.files."oauth-client-secret-hash".path
            }\" }}";
            public = false;
            consent_mode = "implicit";
            authorization_policy = "users";
            claims_policy = "continuwuity";
            # continuwuity always sends an S256 PKCE challenge (oidc/mod.rs begin_session)
            require_pkce = true;
            pkce_challenge_method = "S256";
            # redirect target: get_client_domain() (= well_known.client) + ROUTE_PREFIX/oidc/complete
            redirect_uris = [ "https://${publicHost}/_continuwuity/oidc/complete" ];
            scopes = [
              "openid"
              "profile"
            ];
            response_types = [ "code" ];
            grant_types = [ "authorization_code" ];
            # openidconnect-rs default
            token_endpoint_auth_method = "client_secret_basic";
          }
        ];
      };

      services.matrix-continuwuity = {
        enable = true;
        # nixos-unstable lags calver releases; drop back to pkgs.matrix-continuwuity once caught up.
        # patch: upstream forces oauth-exclusive when oidc is set, breaking password
        # login for non-OAuth clients (Grid); hybrid keeps both auth paths
        package = pkgs.small.matrix-continuwuity.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ./oauth-hybrid.patch ];
        });
        settings.global = {
          # apex ${serverName} is also proxied here so continuwuity serves /.well-known/matrix/{server,client}
          server_name = serverName;

          # all interfaces: netbird-proxy on gateway targets this port over wt0 (LAN stays closed via firewall)
          address = [ "0.0.0.0" ];

          # netbird-proxy forwards the real client address in X-Real-Ip; fall back
          # to direct for local callers (gatus, matrix-alert-hook)
          accepted_ip_sources = [
            "x_real_ip"
            "direct"
          ];

          # legacy UIA registration closed; OIDC still creates shadow accounts for
          # Authelia users-policy members
          allow_registration = false;

          new_user_displayname_suffix = "";

          # nixpkgs overrides upstream's default down to matrix.org only; restore redundancy
          trusted_servers = [
            "continuwuity.org"
            "continuwuity.rocks"
            "matrix.org"
          ];

          # profile GET is unauthenticated by default; require auth to stop
          # display-name/avatar scraping of local users
          require_auth_for_profile_requests = true;

          # room for family photos/short videos; also caps incoming federated media
          max_request_size = 100000000;

          # online RocksDB backup target under /tank/backup (sanoid snapshots +
          # nightly 03:00 borgbackup); triggered on SIGUSR2 by continuwuity-backup.timer
          database_backup_path = "/tank/backup/continuwuity";
          database_backups_to_keep = 3;
          admin_signal_execute = [ "server backup-database" ];

          # database sits on znixos/persist (ZFS with zstd compression): upstream
          # advises disabling direct I/O on ZFS, and ZFS already compresses blocks
          rocksdb_direct_io = false;
          rocksdb_compression_algo = "none";
          rocksdb_wal_compression = "none";

          # scraped locally by VictoriaMetrics; bearer token passed via EnvironmentFile
          # so it stays out of /nix/store/continuwuity.toml
          allow_prometheus_metrics = true;

          # no global ipv6 on this host; skip useless AAAA lookups
          ip_lookup_strategy = 1;

          # default 10 re-asks every SERVFAIL ten times; resolved forwards each
          # retry, so the startup netburst to dead federation servers flooded
          # the router with ~7k SERVFAIL in 3 minutes
          dns_attempts = 1;

          # nixbox has ram to spare; larger caches speed up state
          # resolution and large room joins
          cache_capacity_modifier = 2.0;

          # served by continuwuity itself for apex ${serverName} delegation to
          # ${publicHost}:443; well_known.client also sets the OIDC redirect base URL
          well_known = {
            client = "https://${publicHost}";
            server = "${publicHost}:443";
            # without an explicit contact, /.well-known/matrix/support lists all #admins members
            support_mxid = "@fosskar:${serverName}";
          };

          # delegated auth via authelia. oauth-hybrid.patch makes this mode
          # effective with oidc set (upstream would force exclusive): oidc
          # clients use delegated auth, password clients (Grid) use UIA.
          # default prompt_for_localpart = true stays on purpose so family
          # links existing accounts by confirming the matrix password once.
          oauth.compatibility_mode = "hybrid";
          oauth.oidc = {
            discovery_url = oidcDiscoveryUrl;
            client_id = "continuwuity";
            client_secret_file = "/run/credentials/continuwuity.service/oauth-client-secret";
            provider_name = "Authelia";
          };
        };
      };

      # oidc discovery hits authelia through gateway/netbird-proxy over wt0, and
      # authelia-main is Type=simple; order after both and wait until the issuer answers
      systemd.services.continuwuity = {
        after = [
          "authelia-main.service"
          "netbird.service"
        ];
        wants = [
          "authelia-main.service"
          "netbird.service"
        ];
        preStart = ''
          for _ in $(${pkgs.coreutils}/bin/seq 1 30); do
            if ${pkgs.curl}/bin/curl -fsS --max-time 2 "${oidcDiscoveryUrl}/.well-known/openid-configuration" >/dev/null 2>&1; then
              exit 0
            fi
            ${pkgs.coreutils}/bin/sleep 2
          done
        '';
        serviceConfig = {
          EnvironmentFile = config.clan.core.vars.generators.continuwuity-metrics.files."env".path;
          LoadCredential = [
            "oauth-client-secret:${
              config.clan.core.vars.generators.continuwuity-oidc.files."oauth-client-secret".path
            }"
          ];
          # required for the backup target: ProtectSystem=strict makes /tank read-only
          ReadWritePaths = [ "/tank/backup/continuwuity" ];
        };
      };

      systemd.tmpfiles.rules = [ "d /tank/backup/continuwuity 0700 continuwuity continuwuity -" ];

      # trigger an online RocksDB backup before nixbox's 03:00 borgbackup job
      systemd.services.continuwuity-backup = {
        description = "Trigger online Continuwuity database backup";
        after = [ "continuwuity.service" ];
        requires = [ "continuwuity.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.systemd}/bin/systemctl kill --signal=SIGUSR2 --kill-who=main continuwuity.service";
        };
      };

      systemd.timers.continuwuity-backup = {
        description = "Nightly online Continuwuity database backup";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "02:30";
          Persistent = true;
        };
      };

      systemd.services.victoriametrics.serviceConfig.LoadCredential =
        lib.mkIf config.services.victoriametrics.enable
          [
            "continuwuity-metrics-token:${
              config.clan.core.vars.generators.continuwuity-metrics.files."token".path
            }"
          ];

      services.victoriametrics.prometheusConfig.scrape_configs =
        lib.mkIf config.services.victoriametrics.enable
          [
            {
              job_name = "continuwuity";
              scrape_interval = "30s";
              metrics_path = "/_continuwuity/metrics";
              bearer_token_file = "/run/credentials/victoriametrics.service/continuwuity-metrics-token";
              static_configs = [
                {
                  targets = [ "127.0.0.1:${toString listenPort}" ];
                  labels = {
                    machine = config.networking.hostName;
                    source = "local";
                    type = "continuwuity";
                  };
                }
              ];
            }
          ];

      services.homepage-dashboard.services = [
        {
          "communication" = [
            {
              "Continuwuity" = {
                href = "https://${publicHost}";
                icon = "sh-continuwuity";
                siteMonitor = listenUrl;
              };
            }
          ];
        }
      ];

      services.gatus.settings.endpoints = [
        {
          name = "Continuwuity";
          url = "https://${publicHost}/_matrix/client/versions";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
        {
          name = "Continuwuity delegation";
          url = "https://${serverName}/.well-known/matrix/server";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [
            "[STATUS] == 200"
            "[BODY] == pat(*${publicHost}:443*)"
          ];
        }
      ];

      # DynamicUser service: state lives in /var/lib/private/continuwuity,
      # covered by host-level /var/lib or /var/lib/private preservation.
    };
}
