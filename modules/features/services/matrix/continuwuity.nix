{ nixfiles, ... }:
let
  serviceName = "matrix";
  serverName = "fosskar.de";
  publicHost = "${serviceName}.${nixfiles.domains.public}";
  listenPort = 6167;
  listenUrl = "http://127.0.0.1:${toString listenPort}";
  oidcDiscoveryUrl = "https://auth.${nixfiles.domains.public}";
in
{
  nixfiles.features.matrix.includes.matrix = {
    continuwuity = true;
    gomuks = true;
  };

  nixfiles.features.matrix.continuwuity = {
    exports.homepage = [
      {
        "admin" = [
          {
            "Continuwuity" = {
              href = "https://${publicHost}";
              icon = "sh-continuwuity";
              description = "matrix server";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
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

    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      {
        # separate generators so adding secrets does not rotate existing ones
        clan.core.vars.generators.continuwuity-oidc = {
          files."oauth-client-secret".restartUnits = [
            "continuwuity.service"
            "pocket-id-provision.service"
          ];
          files."oauth-client-secret-hash" = {
            owner = "authelia-main";
            group = "authelia-main";
            restartUnits = [ "authelia-main.service" ];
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
          files."token".restartUnits = [ "victoriametrics.service" ];
          files."env".restartUnits = [ "continuwuity.service" ];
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
              consent_mode = "implicit";
              authorization_policy = "users";
              claims_policy = "continuwuity";
              require_pkce = true;
              pkce_challenge_method = "S256";
              redirect_uris = [ "https://${publicHost}/_continuwuity/oidc/complete" ];
              scopes = [
                "openid"
                "profile"
              ];
            }
          ];
        };

        local.pocket-id.clients.continuwuity = {
          name = "Continuwuity";
          logoUrl = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/svg/continuwuity.svg";
          allowedGroups = [
            "user"
            "admin"
          ];
          callbackURLs = [ "https://${publicHost}/_continuwuity/oidc/complete" ];
          secretFile = config.clan.core.vars.generators.continuwuity-oidc.files."oauth-client-secret".path;
        };

        services.matrix-continuwuity = {
          enable = true;
          # pkgs.small for calver; patch keeps hybrid password+oidc auth for non-OAuth clients (Grid)
          package = pkgs.small.matrix-continuwuity.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [ ./oauth-hybrid.patch ];
          });
          settings.global = {
            server_name = serverName;
            port = [ listenPort ];
            address = [ "0.0.0.0" ];
            accepted_ip_sources = [
              "x_real_ip"
              "direct"
            ];
            allow_registration = false;
            new_user_displayname_suffix = "";

            # nixpkgs overrides upstream's default down to matrix.org only; restore redundancy
            trusted_servers = [
              "continuwuity.org"
              "continuwuity.rocks"
              "matrix.org"
            ];

            require_auth_for_profile_requests = true;
            max_request_size = 100000000;

            database_backup_path = "/tank/backup/continuwuity";
            database_backups_to_keep = 3;
            admin_signal_execute = [ "server backup-database" ];

            # ZFS already compresses and upstream advises disabling direct I/O on ZFS
            rocksdb_direct_io = false;
            rocksdb_compression_algo = "none";
            rocksdb_wal_compression = "none";

            allow_prometheus_metrics = true;

            # no global ipv6 on this host; skip useless AAAA lookups
            ip_lookup_strategy = 1;

            # default 10 floods router with SERVFAIL retries to dead federation servers
            dns_attempts = 1;

            cache_capacity_modifier = 2.0;

            well_known = {
              client = "https://${publicHost}";
              server = "${publicHost}:443";
              # without an explicit contact, /.well-known/matrix/support lists all #admins members
              support_mxid = "@fosskar:${serverName}";
            };

            oauth.compatibility_mode = "hybrid";
            oauth.oidc = {
              discovery_url = oidcDiscoveryUrl;
              client_id = "continuwuity";
              client_secret_file = "/run/credentials/continuwuity.service/oauth-client-secret";
              provider_name = "Authelia";
            };
          };
        };

        # wait for authelia oidc over wt0; direct curl avoids pipe/pipe2 blocked by SystemCallFilter=~@ipc
        systemd.services.continuwuity = {
          after = [
            "authelia-main.service"
            "netbird.service"
          ];
          wants = [
            "authelia-main.service"
            "netbird.service"
          ];
          serviceConfig = {
            ExecStartPre = "-${pkgs.curl}/bin/curl -fsS --max-time 2 --retry 30 --retry-delay 2 --retry-all-errors --output /dev/null ${oidcDiscoveryUrl}/.well-known/openid-configuration";
            EnvironmentFile = config.clan.core.vars.generators.continuwuity-metrics.files."env".path;
            LoadCredential = [
              "oauth-client-secret:${
                config.clan.core.vars.generators.continuwuity-oidc.files."oauth-client-secret".path
              }"
            ];
            ReadWritePaths = [ "/tank/backup/continuwuity" ];
          };
        };

        systemd.tmpfiles.rules = [ "d /tank/backup/continuwuity 0700 continuwuity continuwuity -" ];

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
      };
  };
}
