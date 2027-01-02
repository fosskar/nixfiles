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
        syncScript = pkgs.writers.writePython3 "bookorbit-sync" { } ''
          import json
          import os
          import time
          import urllib.error
          import urllib.request

          BASE = "${listenUrl}/api/v1"
          CRED_DIR = os.environ["CREDENTIALS_DIRECTORY"]
          SLUG = "pocket-id"


          def read_cred(name):
              with open(os.path.join(CRED_DIR, name), "r", encoding="utf-8") as f:
                  return f.read().strip()


          def request_json(path, method="GET", data=None, headers=None, timeout=30):
              hdrs = dict(headers or {})
              body = None
              if data is not None:
                  body = json.dumps(data).encode("utf-8")
                  hdrs["Content-Type"] = "application/json"
              req = urllib.request.Request(
                  f"{BASE}{path}",
                  data=body,
                  headers=hdrs,
                  method=method,
              )
              with urllib.request.urlopen(req, timeout=timeout) as resp:
                  raw = resp.read().decode("utf-8")
                  return json.loads(raw) if raw else None


          def wait_ready(attempts=60):
              for _ in range(attempts):
                  try:
                      request_json("/health", timeout=5)
                      return
                  except Exception:
                      time.sleep(1)
              raise RuntimeError("timed out waiting for bookorbit /api/v1/health")


          wait_ready()

          admin_password = read_cred("admin-password")
          setup_token = read_cred("setup-bootstrap-token")
          oidc_secret = read_cred("oauth-client-secret")

          status = request_json("/auth/setup-status")
          if status.get("needsSetup"):
              res = request_json(
                  "/auth/setup",
                  method="POST",
                  headers={"x-setup-token": setup_token},
                  data={
                      "username": "simon",
                      "name": "Simon",
                      "email": "simon@${nixfiles.domains.public}",
                      "password": admin_password,
                  },
              )
              token = res["accessToken"]
              print("bookorbit initial superuser created")
          else:
              try:
                  res = request_json(
                      "/auth/login",
                      method="POST",
                      data={"username": "simon", "password": admin_password},
                  )
                  token = res["accessToken"]
              except urllib.error.HTTPError as e:
                  if e.code in (401, 403):
                      public_providers = (
                          request_json("/app-settings/oidc/providers/public")
                          or []
                      )
                      if any(p.get("slug") == SLUG for p in public_providers):
                          print(
                              "bookorbit oidc already configured and local"
                              " auth unavailable; skipping sync"
                          )
                          raise SystemExit(0)
                  err_body = e.read().decode("utf-8", errors="replace")
                  raise RuntimeError(
                      f"bookorbit login failed ({e.code}): {err_body}"
                  ) from e

          auth_headers = {"Authorization": f"Bearer {token}"}
          provider_body = {
              "displayName": "Pocket ID",
              "enabled": True,
              "issuerUri": "https://auth.${nixfiles.domains.public}",
              "clientId": "${serviceName}",
              "clientSecret": oidc_secret,
              "scopes": "openid profile email groups",
              "claimMapping": {
                  "username": "preferred_username",
                  "name": "name",
                  "email": "email",
                  "groups": "groups",
              },
              "autoProvision": {
                  "enabled": True,
                  "allowLocalLinking": True,
                  "defaultPermissionNames": [],
              },
          }

          existing = (
              request_json("/app-settings/oidc/providers", headers=auth_headers)
              or []
          )
          if any(p.get("slug") == SLUG for p in existing):
              request_json(
                  f"/app-settings/oidc/providers/{SLUG}",
                  method="PUT",
                  headers=auth_headers,
                  data=provider_body,
              )
              print("updated bookorbit oidc provider")
          else:
              request_json(
                  "/app-settings/oidc/providers",
                  method="POST",
                  headers=auth_headers,
                  data={"slug": SLUG, **provider_body},
              )
              print("created bookorbit oidc provider")
        '';
      in
      {
        config = {
          clan.core.vars.generators.bookorbit = {
            files = {
              "oauth-client-secret".restartUnits = [
                "bookorbit-sync.service"
                "pocket-id-provision.service"
              ];
              "setup-bootstrap-token".restartUnits = [
                "bookorbit-sync.service"
              ];
              "admin-password".restartUnits = [
                "bookorbit-sync.service"
              ];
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
              # SetupDto requires upper, lower, and digit
              printf 'Aa0%s' "$(openssl rand -hex 24)" > "$out/admin-password"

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

          systemd.services.bookorbit-sync = {
            description = "bootstrap bookorbit admin and sync pocket-id oidc";
            after = [
              "bookorbit.service"
              "pocket-id-provision.service"
            ];
            wants = [
              "bookorbit.service"
              "pocket-id-provision.service"
            ];
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              Restart = "on-failure";
              RestartSec = 10;
              DynamicUser = true;
              LoadCredential = [
                "oauth-client-secret:${generator.files."oauth-client-secret".path}"
                "setup-bootstrap-token:${generator.files."setup-bootstrap-token".path}"
                "admin-password:${generator.files."admin-password".path}"
              ];
              ExecStart = syncScript;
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
