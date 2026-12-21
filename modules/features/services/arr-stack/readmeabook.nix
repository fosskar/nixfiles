{ nixfiles, ... }:
let
  serviceName = "readmeabook";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 3030;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.arr-stack.readmeabook = {
    exports.homepage = [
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

    exports.gatus = [
      {
        name = "ReadMeABook";
        url = "${listenUrl}/api/health";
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

        syncScript = pkgs.writers.writePython3 "readmeabook-sync" { } ''
          import json
          import os
          import time
          import urllib.error
          import urllib.request

          BASE = "${listenUrl}"
          ABS_URL = "http://127.0.0.1:${toString config.services.audiobookshelf.port}/audiobookshelf"
          SCRYER_URL = "http://127.0.0.1:8092/newznab/api"
          WEAVER_URL = "http://127.0.0.1:8093"
          CRED_DIR = os.environ["CREDENTIALS_DIRECTORY"]


          def read_cred(name):
              with open(os.path.join(CRED_DIR, name), "r", encoding="utf-8") as f:
                  return f.read().strip()


          def request_json(url, method="GET", data=None, headers=None, timeout=30):
              hdrs = dict(headers or {})
              body = None
              if data is not None:
                  body = json.dumps(data).encode("utf-8")
                  hdrs["Content-Type"] = "application/json"
              req = urllib.request.Request(url, data=body, headers=hdrs, method=method)
              with urllib.request.urlopen(req, timeout=timeout) as resp:
                  return json.loads(resp.read().decode("utf-8"))


          def wait_ready(url, headers=None, attempts=60):
              for _ in range(attempts):
                  try:
                      request_json(url, headers=headers, timeout=5)
                      return
                  except Exception:
                      time.sleep(1)
              raise RuntimeError(f"timed out waiting for {url}")


          wait_ready(f"{BASE}/api/health")
          status = request_json(f"{BASE}/api/setup/status")
          if status.get("setupComplete") or status.get("setupCompleted"):
              print("readmeabook setup already complete")
              raise SystemExit(0)

          abs_token = read_cred("audiobookshelf-api-key")
          oidc_secret = read_cred("oauth-client-secret")
          newznab_key = read_cred("newznab-api-key")
          weaver_key = read_cred("weaver-api-key")

          abs_headers = {"Authorization": f"Bearer {abs_token}"}
          wait_ready(f"{ABS_URL}/api/libraries", headers=abs_headers)
          libs = request_json(
              f"{ABS_URL}/api/libraries",
              headers=abs_headers,
          ).get("libraries", [])
          book_lib = next((lib for lib in libs if lib.get("mediaType") == "book"), None)
          if not book_lib:
              raise RuntimeError("no book library found in audiobookshelf")

          payload = {
              "backendMode": "audiobookshelf",
              "audibleRegion": "de",
              "audiobookshelf": {
                  "server_url": ABS_URL,
                  "api_token": abs_token,
                  "library_id": book_lib["id"],
                  "trigger_scan_after_import": False,
              },
              "authMethod": "oidc",
              "oidc": {
                  "provider_name": "Authelia",
                  "issuer_url": "https://auth.${nixfiles.domains.public}",
                  "client_id": "${serviceName}",
                  "client_secret": oidc_secret,
                  "access_control_method": "open",
                  "access_group_claim": "groups",
                  "access_group_value": "",
                  "admin_claim_enabled": "true",
                  "admin_claim_name": "groups",
                  "admin_claim_value": "admin",
              },
              "prowlarr": {
                  "url": SCRYER_URL,
                  "api_key": newznab_key,
                  "indexers": [
                      {
                          "id": 1,
                          "name": "Scryer",
                          "protocol": "usenet",
                          "priority": 10,
                          "rssEnabled": False,
                          "audiobookCategories": [3030],
                          "ebookCategories": [7000, 7020],
                          "removeAfterProcessing": True,
                      }
                  ],
              },
              "downloadClient": [
                  {
                      "id": "weaver-nzbget",
                      "type": "nzbget",
                      "name": "Weaver",
                      "enabled": True,
                      "url": WEAVER_URL,
                      "username": "weaver",
                      "password": weaver_key,
                      "category": "audiobooks",
                  }
              ],
              "paths": {
                  "download_dir": "${mediaRoot}/downloads/complete",
                  "media_dir": "${mediaRoot}/books/audiobooks",
                  "metadata_tagging_enabled": True,
                  "chapter_merging_enabled": True,
              },
          }

          try:
              res = request_json(
                  f"{BASE}/api/setup/complete",
                  method="POST",
                  data=payload,
                  timeout=60,
              )
          except urllib.error.HTTPError as e:
              err_body = e.read().decode("utf-8", errors="replace")
              raise RuntimeError(f"setup/complete failed ({e.code}): {err_body}") from e
          print("readmeabook setup completed:", res)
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
              "oauth-client-secret".restartUnits = [
                "readmeabook-sync.service"
                "pocket-id-provision.service"
              ];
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

          clan.core.vars.generators.audiobookshelf-api.files.api-key.restartUnits = [
            "readmeabook-sync.service"
          ];
          clan.core.vars.generators.shelfmark-newznab.files.api-key.restartUnits = [
            "readmeabook-sync.service"
          ];
          clan.core.vars.generators.weaver-api.files.api-key.restartUnits = [
            "readmeabook-sync.service"
          ];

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

          local.pocket-id.clients.${serviceName} = {
            name = "ReadMeABook";
            launchURL = "https://${localHost}";
            logoUrl = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/svg/readmeabook.svg";
            allowedGroups = [
              "user"
              "admin"
            ];
            callbackURLs = [ "https://${localHost}/api/auth/oidc/callback" ];
            secretFile = generator.files."oauth-client-secret".path;
          };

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
              PUBLIC_URL = "https://${localHost}";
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

          systemd.services.readmeabook-sync = {
            description = "Configure ReadMeABook declaratively";
            after = [
              "readmeabook.service"
              "audiobookshelf.service"
              "scryer.service"
              "weaver.service"
            ];
            wants = [
              "readmeabook.service"
              "audiobookshelf.service"
              "scryer.service"
              "weaver.service"
            ];
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              DynamicUser = true;
              LoadCredential = [
                "oauth-client-secret:${generator.files."oauth-client-secret".path}"
                "audiobookshelf-api-key:${config.clan.core.vars.generators.audiobookshelf-api.files.api-key.path}"
                "newznab-api-key:${config.clan.core.vars.generators.shelfmark-newznab.files.api-key.path}"
                "weaver-api-key:${config.clan.core.vars.generators.weaver-api.files.api-key.path}"
              ];
              ExecStart = syncScript;
            };
          };

          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            reverse_proxy ${listenUrl}
          '';
        };
      };
  };
}
