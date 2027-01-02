{ nixfiles, ... }:
let
  serviceName = "bookorbit";
  localHost = "books.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 3040;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
  icon = "sh-bookorbit.png";
in
{
  nixfiles.features.arr-stack.bookorbit = {
    exports.homepage = [
      {
        "apps" = [
          {
            "BookOrbit" = {
              href = "https://${localHost}";
              inherit icon;
              description = "ebooks, audiobooks";
              siteMonitor = "${listenUrl}/api/v1/health";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "BookOrbit";
        url = "${listenUrl}/api/v1/health";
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
        mediaRoot = "/tank/media";
        dataDir = "/var/lib/bookorbit";
        generator = config.clan.core.vars.generators.bookorbit;
      in
      {
        config = {
          clan.core.vars.generators.bookorbit = {
            files = {
              "oauth-client-secret".restartUnits = [
                "pocket-id-provision.service"
              ];
              "setup-bootstrap-token" = { };
              "env" = {
                owner = "bookorbit";
                group = "bookorbit";
                restartUnits = [ "bookorbit.service" ];
              };
            };
            runtimeInputs = [
              pkgs.openssl
              pkgs.pwgen
            ];
            script = ''
              pwgen -s 64 1 | tr -d '\n' > "$out/oauth-client-secret"
              openssl rand -hex 32 | tr -d '\n' > "$out/setup-bootstrap-token"

              {
                echo "JWT_SECRET=$(openssl rand -hex 32)"
                echo "SETUP_BOOTSTRAP_TOKEN=$(cat "$out/setup-bootstrap-token")"
                echo "EMAIL_ENCRYPTION_KEY=$(openssl rand -hex 32)"
                echo "MIGRATION_ENCRYPTION_KEY=$(openssl rand -hex 32)"
                echo "BOOK_REQUEST_ENCRYPTION_KEY=$(openssl rand -hex 32)"
                echo "AI_ENCRYPTION_KEY=$(openssl rand -hex 32)"
                echo "NOTIFICATION_ENCRYPTION_KEY=$(openssl rand -hex 32)"
                echo "PODCAST_ENCRYPTION_KEY=$(openssl rand -hex 32)"
              } > "$out/env"
            '';
          };

          local.pocket-id.clients.${serviceName} = {
            name = "BookOrbit";
            launchURL = "https://${localHost}";
            inherit icon;
            allowedGroups = [
              "media"
              "user"
              "admin"
            ];
            callbackURLs = [
              "https://${localHost}/oauth2-callback"
              "bookorbit://oauth2-callback"
            ];
            secretFile = generator.files."oauth-client-secret".path;
          };

          services.postgresql.extensions = ps: [ ps.pgvector ];

          clan.core.postgresql.enable = true;
          clan.core.postgresql.users.bookorbit = { };
          clan.core.postgresql.databases.bookorbit = {
            create.options.OWNER = "bookorbit";
            restore.stopOnRestore = [
              "bookorbit.service"
              "bookorbit-migrate.service"
            ];
          };

          # pgvector is untrusted so the db owner cannot create it in migrations
          systemd.services.bookorbit-postgresql-extensions = {
            description = "create postgresql extensions for bookorbit";
            after = [ "postgresql.service" ];
            requires = [ "postgresql.service" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              User = "postgres";
              ExecStart = "${lib.getExe' config.services.postgresql.package "psql"} -d bookorbit -c 'CREATE EXTENSION IF NOT EXISTS \"uuid-ossp\"; CREATE EXTENSION IF NOT EXISTS pg_trgm; CREATE EXTENSION IF NOT EXISTS unaccent; CREATE EXTENSION IF NOT EXISTS vector;'";
            };
          };

          services.bookorbit = {
            enable = true;
            openFirewall = false;
            createDatabaseLocally = false;
            environmentFile = generator.files."env".path;
            environment = {
              HOST = listenAddress;
              PORT = listenPort;
              APP_URL = "https://${localHost}";
              DATABASE_URL = "postgresql:///bookorbit?host=/run/postgresql&user=bookorbit";
              LIBRARY_BROWSE_ROOT = "${mediaRoot}/books";
              BOOK_DOCK_PATH = "${dataDir}/book-dock";
              NODE_ENV = "production";
            };
          };

          systemd.services.bookorbit-migrate = {
            after = [ "bookorbit-postgresql-extensions.service" ];
            requires = [ "bookorbit-postgresql-extensions.service" ];
          };

          systemd.services.bookorbit = {
            after = [ "bookorbit-postgresql-extensions.service" ];
            requires = [ "bookorbit-postgresql-extensions.service" ];
            unitConfig.RequiresMountsFor = [ mediaRoot ];
            serviceConfig = {
              SupplementaryGroups = [ "media" ];
              # PrivateUsers maps supplementary group media to nobody, blocking /tank/media/books
              PrivateUsers = lib.mkForce false;
              UMask = lib.mkForce "0002";
            };
          };

          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            reverse_proxy ${listenUrl}
          '';

          preservation.preserveAt."/persist".directories = [
            {
              directory = dataDir;
              user = "bookorbit";
              group = "bookorbit";
            }
          ];
        };
      };
  };
}
