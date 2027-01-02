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
          DEFAULT_PERMISSIONS = [
              "library_download",
              "book_request_access",
              "book_request_auto_approve",
              "email_send",
              "kobo_sync",
              "koreader_sync",
              "opds_access",
          ]


          def read_cred(name):
              with open(os.path.join(CRED_DIR, name), "r", encoding="utf-8") as f:
                  return f.read().strip()


          def unwrap(res, key):
              if isinstance(res, list):
                  return res
              if isinstance(res, dict):
                  return res.get(key) or res.get("items") or []
              return []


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
              try:
                  with urllib.request.urlopen(req, timeout=timeout) as resp:
                      raw = resp.read().decode("utf-8")
                      return json.loads(raw) if raw else None
              except urllib.error.HTTPError as e:
                  err_body = e.read().decode("utf-8", errors="replace")
                  e.err_body = err_body
                  raise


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
          newznab_key = read_cred("newznab-api-key")
          weaver_key = read_cred("weaver-api-key")
          hardcover_key = read_cred("hardcover-api-key")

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
                  err_body = getattr(e, "err_body", "")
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
                  "defaultPermissionNames": DEFAULT_PERMISSIONS,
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

          # libraries
          libraries = unwrap(
              request_json("/libraries", headers=auth_headers),
              "libraries",
          )
          existing_folders = {
              f.get("path") if isinstance(f, dict) else f
              for lib in libraries
              for f in (lib.get("folders") or [])
          }
          desired_libraries = [
              {
                  "name": "Ebooks",
                  "icon": "book-open",
                  "folders": ["${mediaRoot}/books/ebooks"],
                  "watch": True,
                  "organizationMode": "book_per_folder",
                  "coverAspectRatio": "2/3",
                  "fileWriteEnabled": True,
                  "fileWriteWriteCover": True,
                  "fileWriteEpubEnabled": True,
                  "allowedFormats": [
                      "epub",
                      "kepub",
                      "pdf",
                      "mobi",
                      "azw3",
                      "azw",
                      "fb2",
                  ],
              },
              {
                  "name": "Audiobooks",
                  "icon": "headphones",
                  "folders": ["${mediaRoot}/books/audiobooks"],
                  "watch": True,
                  "organizationMode": "book_per_folder",
                  "coverAspectRatio": "1/1",
                  "fileWriteEnabled": True,
                  "fileWriteWriteCover": True,
                  "fileWriteAudioEnabled": True,
                  "allowedFormats": [
                      "m4b",
                      "mp3",
                      "m4a",
                      "opus",
                      "ogg",
                      "flac",
                  ],
              },
          ]
          existing_by_name = {
              lib.get("name"): lib for lib in libraries if lib.get("name")
          }
          for lib_spec in desired_libraries:
              folder = lib_spec["folders"][0]
              existing_lib = existing_by_name.get(lib_spec["name"])
              if existing_lib is not None:
                  write_patch = {
                      k: v
                      for k, v in lib_spec.items()
                      if k.startswith("fileWrite")
                  }
                  if any(
                      existing_lib.get(k) != v for k, v in write_patch.items()
                  ):
                      request_json(
                          f"/libraries/{existing_lib['id']}",
                          method="PATCH",
                          headers=auth_headers,
                          data=write_patch,
                      )
                      print(f"enabled write-back on {lib_spec['name']}")
                  continue
              if folder in existing_folders:
                  continue
              request_json(
                  "/libraries",
                  method="POST",
                  headers=auth_headers,
                  data=lib_spec,
              )
              print(f"created library {lib_spec['name']}")

          # default library access and user backfill
          libraries = unwrap(
              request_json("/libraries", headers=auth_headers),
              "libraries",
          )
          all_library_ids = sorted(
              lib["id"] for lib in libraries if "id" in lib
          )
          if all_library_ids:
              request_json(
                  "/app-settings/default-library-access",
                  method="PUT",
                  headers=auth_headers,
                  data={"libraryIds": all_library_ids},
              )
              print(f"set default library access: {all_library_ids}")

          users = unwrap(
              request_json("/users", headers=auth_headers),
              "users",
          )
          default_perm_set = set(DEFAULT_PERMISSIONS)
          for u in users:
              if u.get("isSuperuser") or not u.get("active", True):
                  continue
              uid = u["id"]
              if all_library_ids:
                  cur_libs = request_json(
                      f"/users/{uid}/libraries",
                      headers=auth_headers,
                  )
                  cur_lib_ids = set(
                      cur_libs
                      if isinstance(cur_libs, list)
                      else (cur_libs or {}).get("libraryIds", [])
                  )
                  merged_libs = sorted(cur_lib_ids | set(all_library_ids))
                  if merged_libs != sorted(cur_lib_ids):
                      request_json(
                          f"/users/{uid}/libraries",
                          method="PUT",
                          headers=auth_headers,
                          data={"libraryIds": merged_libs},
                      )
                      print(f"granted libraries {merged_libs} to user {uid}")
              cur_perms = set(u.get("permissions") or [])
              merged_perms = sorted(cur_perms | default_perm_set)
              if merged_perms != sorted(cur_perms):
                  request_json(
                      f"/users/{uid}/permissions",
                      method="PUT",
                      headers=auth_headers,
                      data={"permissionNames": merged_perms},
                  )
                  print(f"granted default permissions to user {uid}")

          # book radar destinations and auto-grab
          lib_by_name = {lib.get("name"): lib["id"] for lib in libraries}
          destinations = {}
          if "Ebooks" in lib_by_name:
              destinations["ebook"] = {
                  "libraryId": lib_by_name["Ebooks"],
                  "folderId": None,
              }
          if "Audiobooks" in lib_by_name:
              destinations["audiobook"] = {
                  "libraryId": lib_by_name["Audiobooks"],
                  "folderId": None,
              }
          if destinations:
              request_json(
                  "/admin/book-request-automation",
                  method="PUT",
                  headers=auth_headers,
                  data={
                      "autoGrabEnabled": True,
                      "autoRetryEnabled": True,
                      "destinations": destinations,
                  },
              )
              print("updated book request destinations and automation")

          # book radar indexer: scryer (newznab)
          indexers = unwrap(
              request_json("/admin/request-indexers", headers=auth_headers),
              "indexers",
          )
          scryer_body = {
              "name": "Scryer",
              "adapterType": "newznab",
              "baseUrl": "http://127.0.0.1:8092/newznab/api",
              "credential": newznab_key,
              "enabled": True,
              "allowPrivateAddress": True,
              "categories": {
                  "ebook": [7000, 7020],
                  "audiobook": [3030],
              },
          }
          scryer_row = next(
              (idx for idx in indexers if idx.get("name") == "Scryer"),
              None,
          )
          if scryer_row:
              request_json(
                  f"/admin/request-indexers/{scryer_row['id']}",
                  method="PUT",
                  headers=auth_headers,
                  data=scryer_body,
              )
              print("updated scryer indexer")
          else:
              request_json(
                  "/admin/request-indexers",
                  method="POST",
                  headers=auth_headers,
                  data=scryer_body,
              )
              print("created scryer indexer")

          # book radar download client: weaver (nzbget api)
          clients = unwrap(
              request_json("/admin/download-clients", headers=auth_headers),
              "clients",
          )
          weaver_body = {
              "name": "Weaver",
              "adapterType": "nzbget",
              "baseUrl": "http://127.0.0.1:8093",
              "username": "weaver",
              "password": weaver_key,
              "enabled": True,
              "category": "ebooks",
              "audiobookCategory": "audiobooks",
              "removeCompletedDownloads": True,
              "allowPrivateAddress": True,
              "pathMappings": [
                  {
                      "remotePath": "${mediaRoot}/downloads/complete",
                      "localPath": "${mediaRoot}/downloads/complete",
                  }
              ],
          }
          weaver_row = next(
              (c for c in clients if c.get("name") == "Weaver"),
              None,
          )
          if weaver_row:
              request_json(
                  f"/admin/download-clients/{weaver_row['id']}",
                  method="PUT",
                  headers=auth_headers,
                  data=weaver_body,
              )
              print("updated weaver download client")
          else:
              request_json(
                  "/admin/download-clients",
                  method="POST",
                  headers=auth_headers,
                  data=weaver_body,
              )
              print("created weaver download client")

          # smtp email provider
          email_providers = unwrap(
              request_json("/email/providers", headers=auth_headers),
              "providers",
          )
          smtp_body = {
              "name": "Mailbox",
              "host": os.environ["SMTP_HOST"],
              "port": int(os.environ["SMTP_PORT"]),
              "username": os.environ["SMTP_USER"],
              "password": os.environ["SMTP_PASSWORD"],
              "fromName": "BookOrbit",
              "fromAddress": os.environ["SMTP_FROM"],
              "auth": True,
              "ssl": False,
              "startTls": True,
              "tlsRejectUnauthorized": True,
          }
          smtp_row = next(
              (p for p in email_providers if p.get("name") == "Mailbox"),
              None,
          )
          if smtp_row:
              smtp_res = request_json(
                  f"/email/providers/{smtp_row['id']}",
                  method="PUT",
                  headers=auth_headers,
                  data=smtp_body,
              )
              smtp_id = smtp_row["id"]
              print("updated smtp provider")
          else:
              smtp_res = request_json(
                  "/email/providers",
                  method="POST",
                  headers=auth_headers,
                  data=smtp_body,
              )
              smtp_id = smtp_res["id"]
              print("created smtp provider")

          request_json(
              f"/email/providers/{smtp_id}/default",
              method="PATCH",
              headers=auth_headers,
          )
          request_json(
              f"/email/providers/{smtp_id}/system",
              method="PATCH",
              headers=auth_headers,
          )
          if not (smtp_res or {}).get("isShared"):
              request_json(
                  f"/email/providers/{smtp_id}/share",
                  method="PATCH",
                  headers=auth_headers,
              )

          # metadata providers
          meta_providers = {
              "amazon": {"enabled": True, "domain": "amazon.de"},
              "audible": {"enabled": True, "domain": "de"},
              "audnexus": {"enabled": True},
              "kobo": {"enabled": True, "country": "de", "language": "de"},
          }
          if hardcover_key:
              meta_providers["hardcover"] = {
                  "enabled": True,
                  "apiKey": hardcover_key,
              }
          request_json(
              "/metadata-preferences/providers",
              method="PUT",
              headers=auth_headers,
              data=meta_providers,
          )
          print("updated metadata providers")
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

          clan.core.vars.generators.bookorbit-hardcover = {
            prompts.api-key = {
              description = "hardcover api token (https://hardcover.app/account/api, hc_pat_...)";
              type = "hidden";
              persist = true;
            };
            files.api-key.restartUnits = [ "bookorbit-sync.service" ];
          };

          clan.core.vars.generators.scryer-newznab.files.api-key.restartUnits = [
            "bookorbit-sync.service"
          ];
          clan.core.vars.generators.weaver-api.files.api-key.restartUnits = [
            "bookorbit-sync.service"
          ];
          clan.core.vars.generators.smtp.files."smtp-env".restartUnits = [
            "bookorbit-sync.service"
          ];

          systemd.services.bookorbit-sync = {
            description = "bootstrap bookorbit admin and sync oidc, libraries, requests, and smtp";
            after = [
              "bookorbit.service"
              "pocket-id-provision.service"
              "scryer.service"
              "weaver.service"
            ];
            wants = [
              "bookorbit.service"
              "pocket-id-provision.service"
              "scryer.service"
              "weaver.service"
            ];
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              Restart = "on-failure";
              RestartSec = 30;
              DynamicUser = true;
              EnvironmentFile = config.clan.core.vars.generators.smtp.files."smtp-env".path;
              LoadCredential = [
                "oauth-client-secret:${generator.files."oauth-client-secret".path}"
                "setup-bootstrap-token:${generator.files."setup-bootstrap-token".path}"
                "admin-password:${generator.files."admin-password".path}"
                "newznab-api-key:${config.clan.core.vars.generators.scryer-newznab.files.api-key.path}"
                "weaver-api-key:${config.clan.core.vars.generators.weaver-api.files.api-key.path}"
                "hardcover-api-key:${config.clan.core.vars.generators.bookorbit-hardcover.files.api-key.path}"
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
