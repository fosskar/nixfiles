{
  flake.modules.nixos.arrStack =
    {
      flake-self,
      config,
      lib,
      pkgs,
      ...
    }:
    let
      mediaRoot = "/tank/media";
      serviceName = "readmeabook";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 3030;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
      redisPort = 6389;
      dataDir = "/var/lib/readmeabook";
      cacheDir = "/var/cache/readmeabook";
      pkg = pkgs.local.readmeabook;
      generator = config.clan.core.vars.generators.readmeabook;
      databaseUrl = "postgresql://readmeabook@localhost/readmeabook?host=/run/postgresql";

      migrateScript = pkgs.writeShellScript "readmeabook-migrate" ''
        set -euo pipefail
        export PATH="${lib.makeBinPath [ config.services.postgresql.package ]}:$PATH"

        ${pkg}/bin/readmeabook-prisma db push --skip-generate --accept-data-loss

        for sql_file in ${pkg}/share/readmeabook/prisma/data-migrations/*.sql; do
          [ -f "$sql_file" ] || continue
          migration_name=$(basename "$sql_file")
          already_run=$(psql "$DATABASE_URL" -tA -c "SELECT 1 FROM _data_migrations WHERE name = '$migration_name' LIMIT 1;" 2>/dev/null || true)
          if [ "$already_run" = "1" ]; then
            continue
          fi
          ${pkg}/bin/readmeabook-prisma db execute --schema prisma/schema.prisma --file "$sql_file"
          psql "$DATABASE_URL" -c "INSERT INTO _data_migrations (name) VALUES ('$migration_name');"
        done
      '';
    in
    {
      config = {
        clan.core.vars.generators.readmeabook = {
          files = {
            "oauth-client-secret-hash" = {
              owner = "authelia-main";
              group = "authelia-main";
              restartUnits = [ "authelia-main.service" ];
            };
            # pasted into web UI (stored in db); retrieve via `clan vars get nixbox readmeabook/oauth-client-secret`
            "oauth-client-secret".deploy = false;
            "env" = {
              owner = "readmeabook";
              group = "readmeabook";
              restartUnits = [ "readmeabook.service" ];
            };
          };
          runtimeInputs = [
            pkgs.pwgen
            pkgs.openssl
            pkgs.authelia
          ];
          script = ''
            SECRET=$(pwgen -s 64 1)
            authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/oauth-client-secret-hash"
            echo -n "$SECRET" > "$out/oauth-client-secret"

            {
              echo "CONFIG_ENCRYPTION_KEY=$(openssl rand -hex 32)"
              echo "JWT_SECRET=$(openssl rand -hex 32)"
              echo "JWT_REFRESH_SECRET=$(openssl rand -hex 32)"
            } > "$out/env"
          '';
        };

        services.authelia.instances.main.settings.identity_providers.oidc.clients = [
          {
            client_id = serviceName;
            client_name = "ReadMeABook";
            client_secret = "{{ secret \"${generator.files."oauth-client-secret-hash".path}\" }}";
            consent_mode = "implicit";
            authorization_policy = "users";
            require_pkce = true;
            pkce_challenge_method = "S256";
            redirect_uris = [ "https://${localHost}/api/auth/oidc/callback" ];
            scopes = [
              "openid"
              "profile"
              "email"
              "groups"
            ];
            claims_policy = "groups_in_id_token";
          }
        ];

        users.users.readmeabook = {
          isSystemUser = true;
          group = "readmeabook";
          extraGroups = [ "media" ];
          home = dataDir;
        };
        users.groups.readmeabook = { };

        clan.core.postgresql.enable = true;
        clan.core.postgresql.users.readmeabook = { };
        clan.core.postgresql.databases.readmeabook = {
          create.options.OWNER = "readmeabook";
          restore.stopOnRestore = [ "readmeabook.service" ];
        };

        services.redis.servers.readmeabook = {
          enable = true;
          bind = "127.0.0.1";
          port = redisPort;
        };

        systemd.services.readmeabook = {
          description = "ReadMeABook audiobook request manager";
          after = [
            "network-online.target"
            "postgresql.service"
            "redis-readmeabook.service"
          ];
          wants = [ "network-online.target" ];
          requires = [
            "postgresql.service"
            "redis-readmeabook.service"
          ];
          wantedBy = [ "multi-user.target" ];
          unitConfig.RequiresMountsFor = [ mediaRoot ];
          environment = {
            DATABASE_URL = databaseUrl;
            REDIS_URL = "redis://127.0.0.1:${toString redisPort}";
            PORT = toString listenPort;
            HOSTNAME = listenAddress;
            RMAB_CACHE_DIR = cacheDir;
            NODE_ENV = "production";
          };
          serviceConfig = {
            User = "readmeabook";
            Group = "readmeabook";
            SupplementaryGroups = [ "media" ];
            StateDirectory = "readmeabook";
            CacheDirectory = "readmeabook";
            UMask = "0002";
            EnvironmentFile = generator.files."env".path;
            ExecStartPre = migrateScript;
            ExecStart = lib.getExe pkg;
            Restart = "on-failure";
            RestartSec = 5;
          };
        };

        services.homepage-dashboard.services = [
          {
            "apps" = [
              {
                "ReadMeABook" = {
                  href = "https://${localHost}";
                  icon = "sh-audiobookshelf";
                  description = "audiobook requests (audible)";
                  siteMonitor = listenUrl;
                };
              }
            ];
          }
        ];

        services.gatus.settings.endpoints = [
          {
            name = "ReadMeABook";
            url = "${listenUrl}/api/health";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy ${listenUrl}
        '';
      };
    };
}
