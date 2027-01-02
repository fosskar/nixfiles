{ nixfiles, ... }:
let
  publicHost = "auth.${nixfiles.domains.public}";
  listenPort = 1411;
in
{
  nixfiles.features.pocket-id = {
    optionPaths.nixos = [ "local.pocket-id" ];

    exports.homepage = [
      {
        "management" = [
          {
            "Pocket ID" = {
              href = "https://${publicHost}";
              icon = "sh-pocket-id";
              description = "identity, accounts";
              siteMonitor = "http://127.0.0.1:${toString listenPort}/healthz";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Pocket ID";
        url = "http://127.0.0.1:${toString listenPort}/healthz";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 204" ];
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
        cfg = config.local.pocket-id;
        smtpEnabled = config.clan.core.vars.generators ? smtp;
        confidentialClients = lib.filterAttrs (_: c: !c.isPublic) cfg.clients;

        resolveIcon =
          icon:
          if icon == null then
            {
              logoUrl = null;
              darkLogoUrl = null;
            }
          else if lib.hasPrefix "sh-" icon then
            let
              raw = lib.removePrefix "sh-" icon;
              ext = if lib.hasSuffix ".png" raw then "png" else "svg";
              stem = lib.removeSuffix ".${ext}" raw;
              isLight = lib.hasSuffix "-light" stem;
              base = lib.removeSuffix "-light" stem;
              cdn = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/${ext}";
            in
            {
              logoUrl = "${cdn}/${base}.${ext}";
              darkLogoUrl = if isLight then "${cdn}/${stem}.${ext}" else null;
            }
          else
            {
              logoUrl = icon;
              darkLogoUrl = null;
            };

        spec = {
          baseUrl = "http://127.0.0.1:${toString listenPort}";
          groups = lib.mapAttrs (_: g: {
            inherit (g) friendlyName customClaims;
          }) cfg.groups;
          clients = lib.mapAttrs (
            id: c:
            let
              resolved = resolveIcon c.icon;
            in
            {
              inherit (c)
                name
                callbackURLs
                logoutCallbackURLs
                launchURL
                isPublic
                pkceEnabled
                skipConsent
                allowedGroups
                accessTokenDurationMinutes
                refreshTokenDurationMinutes
                secretEnvKey
                ;
              logoUrl = if c.logoUrl != null then c.logoUrl else resolved.logoUrl;
              darkLogoUrl = if c.darkLogoUrl != null then c.darkLogoUrl else resolved.darkLogoUrl;
              secretCredential = if c.isPublic then null else "secret-${id}";
            }
          ) cfg.clients;
        };

        specFile = pkgs.writeText "pocket-id-provision.json" (builtins.toJSON spec);

        provisionScript =
          pkgs.writers.writePython3 "pocket-id-provision"
            {
              flakeIgnore = [
                "E501"
                "W503"
              ];
            }
            ''
              import hashlib
              import json
              import os
              import pathlib
              import time
              import urllib.error
              import urllib.parse
              import urllib.request

              STATE_PATH = pathlib.Path("/var/lib/pocket-id/provision-state.json")


              def read_secret_file(path, env_key=None):
                  raw = pathlib.Path(path).read_text(encoding="utf-8")
                  if not env_key:
                      return raw.strip()
                  for line in raw.splitlines():
                      stripped = line.strip()
                      if not stripped or stripped.startswith("#") or "=" not in stripped:
                          continue
                      key, value = stripped.split("=", 1)
                      if key.strip() == env_key:
                          value = value.strip()
                          if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
                              value = value[1:-1]
                          return value
                  raise RuntimeError(f"Key {env_key!r} not found in credential file {path}")


              def wait_ready(base_url, attempts=60):
                  url = f"{base_url}/healthz"
                  for _ in range(attempts):
                      try:
                          with urllib.request.urlopen(url, timeout=5) as resp:
                              if 200 <= resp.status < 300:
                                  return
                      except Exception:
                          pass
                      time.sleep(1)
                  raise RuntimeError(f"Timed out waiting for {url}")


              def make_api(base_url, api_key):
                  def request(method, path, data=None):
                      url = f"{base_url}{path}"
                      headers = {
                          "X-API-KEY": api_key,
                          "Accept": "application/json",
                      }
                      body = None
                      if data is not None:
                          body = json.dumps(data).encode("utf-8")
                          headers["Content-Type"] = "application/json"
                      req = urllib.request.Request(url, data=body, headers=headers, method=method)
                      try:
                          with urllib.request.urlopen(req, timeout=30) as resp:
                              payload = resp.read()
                              if resp.status == 204 or not payload:
                                  return None
                              return json.loads(payload.decode("utf-8"))
                      except urllib.error.HTTPError as exc:
                          err_body = exc.read().decode("utf-8", errors="replace")
                          raise RuntimeError(f"{method} {path} failed ({exc.code}): {err_body}") from exc

                  def list_paginated(path):
                      items = []
                      page = 1
                      while True:
                          query = urllib.parse.urlencode(
                              {
                                  "pagination[limit]": 200,
                                  "pagination[page]": page,
                              }
                          )
                          res = request("GET", f"{path}?{query}")
                          if isinstance(res, list):
                              items.extend(res)
                              break
                          data = res.get("data") or []
                          items.extend(data)
                          pagination = res.get("pagination") or {}
                          total_pages = pagination.get("totalPages") or 1
                          if page >= total_pages or not data:
                              break
                          page += 1
                      return items

                  return request, list_paginated


              def load_state():
                  if not STATE_PATH.exists():
                      return {}
                  try:
                      data = json.loads(STATE_PATH.read_text(encoding="utf-8"))
                      return data if isinstance(data, dict) else {}
                  except Exception:
                      return {}


              def save_state(state):
                  STATE_PATH.parent.mkdir(parents=True, exist_ok=True)
                  tmp_path = STATE_PATH.with_name(f"{STATE_PATH.name}.tmp")
                  fd = os.open(tmp_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                  try:
                      with os.fdopen(fd, "w", encoding="utf-8") as fh:
                          json.dump(state, fh, indent=2, sort_keys=True)
                          fh.write("\n")
                          fh.flush()
                          os.fsync(fh.fileno())
                  except Exception:
                      tmp_path.unlink(missing_ok=True)
                      raise
                  os.replace(tmp_path, STATE_PATH)


              def main():
                  spec_path = os.environ["POCKET_ID_PROVISION_SPEC"]
                  cred_dir = os.environ["CREDENTIALS_DIRECTORY"]
                  spec = json.loads(pathlib.Path(spec_path).read_text(encoding="utf-8"))
                  base_url = spec["baseUrl"].rstrip("/")
                  api_key = read_secret_file(os.path.join(cred_dir, "api-key"))

                  wait_ready(base_url)
                  api_request, list_paginated = make_api(base_url, api_key)

                  existing_groups = {
                      g["name"]: g for g in list_paginated("/api/admin/user-groups")
                  }
                  group_ids = {}
                  for gname, gspec in sorted(spec["groups"].items()):
                      existing = existing_groups.get(gname)
                      if existing is None:
                          created = api_request(
                              "POST",
                              "/api/admin/user-groups",
                              {
                                  "name": gname,
                                  "friendlyName": gspec["friendlyName"],
                              },
                          )
                          existing = created
                          print(f"created group {gname}")
                      elif existing.get("friendlyName") != gspec["friendlyName"]:
                          existing = api_request(
                              "PATCH",
                              f"/api/admin/user-groups/{existing['id']}",
                              {
                                  "friendlyName": gspec["friendlyName"],
                              },
                          )
                          print(f"updated group {gname}")
                      gid = existing["id"]
                      group_ids[gname] = gid

                      desired_claims = gspec.get("customClaims") or {}
                      if desired_claims:
                          current_claims = {
                              c["key"]: c["value"] for c in (existing.get("customClaims") or [])
                          }
                          merged = dict(current_claims)
                          merged.update(desired_claims)
                          if merged != current_claims:
                              payload = [
                                  {"key": k, "value": v} for k, v in sorted(merged.items())
                              ]
                              api_request("PUT", f"/api/admin/custom-claims/user-group/{gid}", payload)
                              print(f"updated custom claims for group {gname}")

                  existing_clients = {
                      c["id"]: c for c in list_paginated("/api/admin/clients")
                  }
                  state = load_state()
                  state_dirty = False

                  for cid, cspec in sorted(spec["clients"].items()):
                      desired = {
                          "name": cspec["name"],
                          "callbackURLs": list(cspec["callbackURLs"]),
                          "logoutCallbackURLs": list(cspec["logoutCallbackURLs"]),
                          "isPublic": bool(cspec["isPublic"]),
                          "pkceEnabled": bool(cspec["pkceEnabled"]),
                          "skipConsent": bool(cspec["skipConsent"]),
                          "isGroupRestricted": len(cspec["allowedGroups"]) > 0,
                          "accessTokenDurationMinutes": int(cspec["accessTokenDurationMinutes"]),
                          "refreshTokenDurationMinutes": int(cspec["refreshTokenDurationMinutes"]),
                      }
                      if cspec["launchURL"] is not None:
                          desired["launchURL"] = cspec["launchURL"]

                      quoted_cid = urllib.parse.quote(cid, safe="")
                      if cid not in existing_clients:
                          current = api_request("POST", "/api/admin/clients", {"id": cid, **desired})
                          print(f"created client {cid}")
                      else:
                          current = api_request("GET", f"/api/admin/clients/{quoted_cid}")
                          needs_update = False
                          for key, val in desired.items():
                              cur_val = current.get(key)
                              if key in ("callbackURLs", "logoutCallbackURLs") and cur_val is None:
                                  cur_val = []
                              if cur_val != val:
                                  needs_update = True
                                  break
                          if needs_update:
                              current = api_request(
                                  "PATCH",
                                  f"/api/admin/clients/{quoted_cid}",
                                  desired,
                              )
                              print(f"updated client {cid}")

                      desired_gids = sorted(group_ids[g] for g in cspec["allowedGroups"])
                      current_gids = sorted(
                          g["id"] for g in (current.get("allowedUserGroups") or [])
                      )
                      if desired_gids != current_gids:
                          api_request(
                              "PUT",
                              f"/api/admin/clients/{quoted_cid}/allowed-user-groups",
                              {"userGroupIds": desired_gids},
                          )
                          print(f"updated allowed groups for client {cid}")

                      entry = dict(state.get(cid)) if isinstance(state.get(cid), dict) else {}
                      desired_logo = cspec.get("logoUrl")
                      desired_dark_logo = cspec.get("darkLogoUrl")
                      need_logo = desired_logo is not None and (
                          not current.get("hasLogo") or entry.get("logoUrl") != desired_logo
                      )
                      need_dark_logo = desired_dark_logo is not None and (
                          not current.get("hasDarkLogo")
                          or entry.get("darkLogoUrl") != desired_dark_logo
                      )
                      if need_logo or need_dark_logo:
                          logo_patch = {}
                          if need_logo:
                              logo_patch["logoUrl"] = desired_logo
                          if need_dark_logo:
                              logo_patch["darkLogoUrl"] = desired_dark_logo
                          api_request(
                              "PATCH",
                              f"/api/admin/clients/{quoted_cid}",
                              logo_patch,
                          )
                          if need_logo:
                              entry["logoUrl"] = desired_logo
                          if need_dark_logo:
                              entry["darkLogoUrl"] = desired_dark_logo
                          state[cid] = entry
                          state_dirty = True
                          print(f"updated logo for client {cid}")

                      if not cspec["isPublic"]:
                          secret_path = os.path.join(cred_dir, cspec["secretCredential"])
                          secret = read_secret_file(secret_path, cspec.get("secretEnvKey"))
                          if not secret or len(secret) < 16:
                              raise RuntimeError(
                                  f"Secret for client {cid!r} is missing or shorter than 16 characters"
                              )
                          desired_sha = hashlib.sha256(secret.encode("utf-8")).hexdigest()
                          quoted_cid = urllib.parse.quote(cid, safe="")
                          existing_secrets = api_request("GET", f"/api/admin/clients/{quoted_cid}/secrets") or []
                          prev = state.get(cid)
                          prev_id = prev.get("secretId") if isinstance(prev, dict) else None
                          has_matching = (
                              isinstance(prev, dict)
                              and prev.get("sha256") == desired_sha
                              and any(
                                  s.get("id") == prev_id and s.get("isActive", True)
                                  for s in existing_secrets
                              )
                          )
                          if has_matching:
                              for s in existing_secrets:
                                  if s.get("id") != prev_id:
                                      api_request(
                                          "DELETE",
                                          f"/api/admin/clients/{quoted_cid}/secrets/{s['id']}",
                                      )
                          else:
                              created_secret = api_request(
                                  "POST",
                                  f"/api/admin/clients/{quoted_cid}/secrets",
                                  {"secret": secret},
                              )
                              new_id = created_secret["id"]
                              for s in existing_secrets:
                                  if s.get("id") != new_id:
                                      api_request(
                                          "DELETE",
                                          f"/api/admin/clients/{quoted_cid}/secrets/{s['id']}",
                                      )
                              entry.update({"secretId": new_id, "sha256": desired_sha})
                              state[cid] = entry
                              state_dirty = True
                              print(f"reconciled secret for client {cid}")

                  if state_dirty:
                      save_state(state)


              if __name__ == "__main__":
                  main()
            '';
      in
      {
        imports = nixfiles.exports.pocket-id or [ ];

        options.local.pocket-id = {
          groups = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }:
                {
                  options = {
                    friendlyName = lib.mkOption {
                      type = lib.types.str;
                      default = name;
                    };
                    customClaims = lib.mkOption {
                      type = lib.types.attrsOf lib.types.str;
                      default = { };
                    };
                  };
                }
              )
            );
            default = { };
          };

          clients = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }:
                {
                  options = {
                    name = lib.mkOption {
                      type = lib.types.str;
                      default = name;
                    };
                    callbackURLs = lib.mkOption {
                      type = lib.types.listOf lib.types.str;
                      default = [ ];
                    };
                    logoutCallbackURLs = lib.mkOption {
                      type = lib.types.listOf lib.types.str;
                      default = [ ];
                    };
                    launchURL = lib.mkOption {
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                    };
                    icon = lib.mkOption {
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                      description = "Homepage-style icon (`sh-<slug>`, `sh-<slug>-light`, `sh-<slug>.png`, or `https://...`) resolved to logoUrl/darkLogoUrl.";
                    };
                    logoUrl = lib.mkOption {
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                    };
                    darkLogoUrl = lib.mkOption {
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                    };
                    isPublic = lib.mkOption {
                      type = lib.types.bool;
                      default = false;
                    };
                    pkceEnabled = lib.mkOption {
                      type = lib.types.bool;
                      default = true;
                    };
                    skipConsent = lib.mkOption {
                      type = lib.types.bool;
                      default = true;
                    };
                    allowedGroups = lib.mkOption {
                      type = lib.types.listOf lib.types.str;
                      default = [ ];
                    };
                    accessTokenDurationMinutes = lib.mkOption {
                      type = lib.types.ints.positive;
                      default = 60;
                    };
                    refreshTokenDurationMinutes = lib.mkOption {
                      type = lib.types.ints.positive;
                      default = 43200;
                    };
                    secretFile = lib.mkOption {
                      type = lib.types.nullOr lib.types.path;
                      default = null;
                    };
                    secretEnvKey = lib.mkOption {
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                    };
                  };
                }
              )
            );
            default = { };
          };
        };

        config = {
          assertions = lib.concatLists (
            lib.mapAttrsToList (
              id: c:
              [
                {
                  assertion = c.isPublic || c.secretFile != null;
                  message = "local.pocket-id.clients.${id}: confidential clients must set secretFile";
                }
              ]
              ++ map (g: {
                assertion = cfg.groups ? ${g};
                message = "local.pocket-id.clients.${id}: allowedGroups references undeclared group '${g}'";
              }) c.allowedGroups
            ) cfg.clients
          );

          local.pocket-id.groups = {
            admin.friendlyName = "Admins";
            user.friendlyName = "Users";
            media.friendlyName = "Media";
          };

          clan.core.vars.generators.pocket-id = {
            files.encryption-key.restartUnits = [ "pocket-id.service" ];
            files.api-key.restartUnits = [
              "pocket-id.service"
              "pocket-id-provision.service"
            ];
            runtimeInputs = [
              pkgs.coreutils
              pkgs.openssl
            ];
            script = ''
              openssl rand -hex 32 | tr -d '\n' > "$out/encryption-key"
              openssl rand -hex 32 | tr -d '\n' > "$out/api-key"
            '';
          };

          clan.core.vars.generators.smtp.files = lib.mkIf smtpEnabled {
            username.restartUnits = [ "pocket-id.service" ];
            password.restartUnits = [ "pocket-id.service" ];
          };

          services.pocket-id = {
            enable = true;
            package = pkgs.small.pocket-id;
            settings = {
              APP_URL = "https://${publicHost}";
              TRUST_PROXY = true;
              # netbird-proxy dials nixbox:1411 directly over wt0
              HOST = "0.0.0.0";
              PORT = listenPort;
              # 30 days (matches authelia session expiration; DBSC binds cookies to device)
              SESSION_DURATION = 43200;
              AUTO_CREATE_CLIENT_SECRET = false;
              EMAILS_VERIFIED = true;
              ALLOW_USER_SIGNUPS = "disabled";
              EMAIL_LOGIN_CODES_FOR_ADMINS = false;
              ANALYTICS_DISABLED = true;
              VERSION_CHECK_DISABLED = true;
            }
            // lib.optionalAttrs smtpEnabled {
              SMTP_ENABLED = true;
              SMTP_HOST = nixfiles.features.smtp.meta.host;
              SMTP_PORT = nixfiles.features.smtp.meta.port;
              SMTP_FROM = nixfiles.features.smtp.meta.from;
              SMTP_TLS = "starttls";
              EMAIL_LOGIN_CODES = "enabled";
            };
            credentials = {
              ENCRYPTION_KEY = config.clan.core.vars.generators.pocket-id.files.encryption-key.path;
              STATIC_API_KEY = config.clan.core.vars.generators.pocket-id.files.api-key.path;
            }
            // lib.optionalAttrs smtpEnabled {
              SMTP_USER = config.clan.core.vars.generators.smtp.files.username.path;
              SMTP_PASSWORD = config.clan.core.vars.generators.smtp.files.password.path;
            };
          };

          # upstream nixpkgs pocket-id credential wrapper triggers shellcheck SC2155
          systemd.services.pocket-id.enableStrictShellChecks = false;

          systemd.services.pocket-id-provision = {
            enable = cfg.clients != { } || cfg.groups != { };
            description = "Provision Pocket ID groups and OIDC clients";
            after = [ "pocket-id.service" ];
            requires = [ "pocket-id.service" ];
            wantedBy = [ "multi-user.target" ];
            restartTriggers = [ specFile ];
            environment.POCKET_ID_PROVISION_SPEC = specFile;
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              User = config.services.pocket-id.user;
              Group = config.services.pocket-id.group;
              StateDirectory = "pocket-id";
              LoadCredential = [
                "api-key:${config.clan.core.vars.generators.pocket-id.files.api-key.path}"
              ]
              ++ lib.mapAttrsToList (id: c: "secret-${id}:${c.secretFile}") confidentialClients;
              ExecStart = provisionScript;
            };
          };

          clan.core.state.pocket-id.folders = [ "/var/lib/pocket-id" ];
        };
      };
  };
}
