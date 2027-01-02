{ nixfiles, ... }:
let
  serviceName = "scryer";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 8092;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.arr-stack.scryer = {
    exports.homepage = [
      {
        "arr-stack" = [
          {
            "Scryer" = {
              href = "https://${localHost}";
              icon = "sh-scryer";
              description = "movies, series, anime";
              siteMonitor = "${listenUrl}/health";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Scryer";
        # check backend directly; edge tinyauth returns 302
        url = "${listenUrl}/health";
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
        stateDir = "/var/lib/private/${serviceName}";
        jsonFormat = pkgs.formats.json { };

        syncSabnzbd = config.services.sabnzbd.enable;
        syncWeaver = config.clan.core.vars.generators ? weaver-api;
        syncProwlarr = config.services.prowlarr.enable;
        syncSilo = config.clan.core.vars.generators ? silo-api;
        syncEnabled = syncSabnzbd || syncWeaver || syncProwlarr || syncSilo;

        syncSpec = jsonFormat.generate "scryer-sync.json" {
          graphqlUrl = "${listenUrl}/graphql";
          healthUrl = "${listenUrl}/health";
          disabledFacets = [ "ANIME" ];
          autoUpdatePluginPatches = true;
          # weaver names deobfuscated files after the job name (e.g. "Scrubs.mkv"),
          # which silo cannot match to an episode; scryer's template keeps SxxEyy,
          # and provider IDs in folder names prevent silo missing_folder_ids warnings
          mediaSettings = {
            MOVIE = {
              renameEnabled = true;
              folderTemplate = "{title} ({year}) [tmdbid-{tmdb_id}]";
            };
            SERIES = {
              renameEnabled = true;
              folderTemplate = "{title} ({year}) [tvdbid-{tvdb_id}]";
            };
          };
          sabnzbd = lib.optionalAttrs syncSabnzbd {
            host = "localhost";
            port = toString config.services.sabnzbd.settings.misc.port;
            apiKeyFile = "/run/arr-api-keys/sabnzbd/api-key";
            categories = {
              MOVIE = "movies";
              SERIES = "tv";
            };
          };
          weaver = lib.optionalAttrs syncWeaver {
            host = "127.0.0.1";
            port = "8093";
            categories = {
              MOVIE = "movies";
              SERIES = "tv";
            };
          };
          disableSabnzbd = syncWeaver && !syncSabnzbd;
          prowlarr = lib.optionalAttrs syncProwlarr {
            baseUrl = "http://127.0.0.1:${toString config.services.prowlarr.settings.server.port}";
            apiKeyFile = "/run/arr-api-keys/prowlarr/api-key";
          };
          silo = lib.optionalAttrs syncSilo {
            baseUrl = "http://127.0.0.1:8096";
            externalUrl = "https://media.${nixfiles.domains.local}";
          };
        };

        syncScript = pkgs.writeText "scryer-sync.py" ''
          import json
          import os
          import pathlib
          import sys
          import time
          import urllib.error
          import urllib.request


          def read_secret(path):
              return pathlib.Path(path).read_text().strip()


          def wait_ready(url, label="scryer"):
              last_err = None
              for _ in range(60):
                  try:
                      with urllib.request.urlopen(url, timeout=10) as resp:
                          if resp.status == 200:
                              return
                  except Exception as err:
                      last_err = err
                  time.sleep(2)
              raise SystemExit(f"{label} not ready at {url}: {last_err}")


          def graphql(url, api_key, query, variables=None):
              payload = {"query": query}
              if variables is not None:
                  payload["variables"] = variables
              req = urllib.request.Request(
                  url,
                  data=json.dumps(payload).encode(),
                  headers={
                      "Authorization": f"Bearer {api_key}",
                      "Content-Type": "application/json",
                  },
                  method="POST",
              )
              try:
                  with urllib.request.urlopen(req, timeout=30) as resp:
                      body = json.loads(resp.read())
              except urllib.error.HTTPError as err:
                  detail = err.read().decode(errors="replace").strip()
                  raise SystemExit(f"POST {url} -> HTTP {err.code}: {detail}") from err
              if body.get("errors"):
                  raise SystemExit(f"GraphQL errors: {json.dumps(body['errors'])}")
              return body["data"]


          def existing_non_secret_config(entries):
              out = []
              for item in entries or []:
                  val = item.get("value") or {}
                  typename = val.get("__typename")
                  if typename == "StringConfigValuePayload" and val.get("stringValue") is not None:
                      out.append({"key": item["key"], "stringValue": val["stringValue"]})
                  elif typename == "BoolConfigValuePayload" and val.get("boolValue") is not None:
                      out.append({"key": item["key"], "boolValue": val["boolValue"]})
                  elif typename == "IntConfigValuePayload" and val.get("intValue") is not None:
                      out.append({"key": item["key"], "intValue": val["intValue"]})
                  elif typename == "FloatConfigValuePayload" and val.get("floatValue") is not None:
                      out.append({"key": item["key"], "floatValue": val["floatValue"]})
              return out


          def merge_config(base, overrides):
              override_keys = {entry["key"] for entry in overrides}
              return [entry for entry in base if entry["key"] not in override_keys] + overrides


          LIST_CLIENTS = """
          query ListDownloadClients {
            downloadClientConfigs {
              id
              name
              clientType
              isEnabled
              config {
                key
                role
                value {
                  __typename
                  ... on StringConfigValuePayload { stringValue: value }
                  ... on BoolConfigValuePayload { boolValue: value }
                  ... on IntConfigValuePayload { intValue: value }
                  ... on FloatConfigValuePayload { floatValue: value }
                }
              }
            }
          }
          """

          CREATE_CLIENT = """
          mutation CreateDownloadClient($input: CreateDownloadClientConfigInput!) {
            createDownloadClientConfig(input: $input) { id name }
          }
          """

          UPDATE_CLIENT = """
          mutation UpdateDownloadClient($input: UpdateDownloadClientConfigInput!) {
            updateDownloadClientConfig(input: $input) { id name }
          }
          """

          LIST_INDEXERS = """
          query ListIndexers($providerType: String) {
            indexers(providerType: $providerType) {
              id
              name
              providerType
              isEnabled
              config {
                key
                role
                value {
                  __typename
                  ... on StringConfigValuePayload { stringValue: value }
                  ... on BoolConfigValuePayload { boolValue: value }
                  ... on IntConfigValuePayload { intValue: value }
                  ... on FloatConfigValuePayload { floatValue: value }
                }
              }
            }
          }
          """

          CREATE_INDEXER = """
          mutation CreateIndexer($input: CreateIndexerConfigInput!) {
            createIndexerConfig(input: $input) { id name }
          }
          """

          UPDATE_INDEXER = """
          mutation UpdateIndexer($input: UpdateIndexerConfigInput!) {
            updateIndexerConfig(input: $input) { id name }
          }
          """

          SYNC_INDEXER = """
          mutation SyncIndexer($id: ID!) {
            syncIndexerConfig(id: $id) { parentConfigId }
          }
          """

          GET_ROUTING = """
          query GetRouting($scope: ContentScopeValue!) {
            downloadClientRouting(scope: $scope) {
              clientId
              enabled
              category
              recentQueuePriority
              olderQueuePriority
              removeCompleted
              removeFailed
            }
          }
          """

          UPDATE_ROUTING = """
          mutation UpdateRouting($input: UpdateDownloadClientRoutingInput!) {
            updateDownloadClientRouting(input: $input) { clientId category }
          }
          """

          UPDATE_GENERAL = """
          mutation UpdateGeneralSettings($input: UpdateGeneralSettingsInput!) {
            updateGeneralSettings(input: $input) { disabledFacets }
          }
          """

          UPDATE_MEDIA = """
          mutation UpdateMediaSettings($input: UpdateMediaSettingsInput!) {
            updateMediaSettings(input: $input) { scope renameEnabled }
          }
          """

          UPDATE_PLUGIN_AUTO_UPDATE = """
          mutation UpdatePluginAutoUpdate($input: UpdatePluginAutoUpdateSettingsInput!) {
            updatePluginAutoUpdateSettings(input: $input) { enabled }
          }
          """

          LIST_PLUGINS = """
          query ListPlugins {
            plugins { id isInstalled isEnabled }
          }
          """

          BEGIN_INSTALL_PLUGIN = """
          mutation BeginInstallPlugin($pluginId: ID!) {
            beginInstallPlugin(pluginId: $pluginId) { pluginId state }
          }
          """

          LIST_MEDIA_SERVERS = """
          query ListMediaServers {
            mediaServerConnections {
              id
              provider
              displayName
              baseUrl
              enabled
            }
          }
          """

          CREATE_MEDIA_SERVER = """
          mutation CreateMediaServer($input: CreateMediaServerConnectionInput!) {
            createMediaServerConnection(input: $input) { id displayName }
          }
          """

          UPDATE_MEDIA_SERVER = """
          mutation UpdateMediaServer($input: UpdateMediaServerConnectionInput!) {
            updateMediaServerConnection(input: $input) { id displayName }
          }
          """


          def sync_download_client(url, api_key, client_type, display_name, host, port, client_api_key, categories):
              clients = graphql(url, api_key, LIST_CLIENTS)["downloadClientConfigs"]
              existing = next((c for c in clients if c["clientType"] == client_type), None)
              base_cfg = existing_non_secret_config(existing["config"]) if existing else []
              merged = merge_config(
                  base_cfg,
                  [
                      {"key": "host", "stringValue": host},
                      {"key": "port", "stringValue": port},
                      {"key": "use_ssl", "boolValue": False},
                      {"key": "api_key", "secretValue": client_api_key},
                  ],
              )
              if existing:
                  client_id = existing["id"]
                  graphql(
                      url,
                      api_key,
                      UPDATE_CLIENT,
                      {"input": {"id": client_id, "isEnabled": True, "config": merged}},
                  )
                  print(f"updated download client {existing['name']} ({client_id})")
              else:
                  res = graphql(
                      url,
                      api_key,
                      CREATE_CLIENT,
                      {
                          "input": {
                              "name": display_name,
                              "clientType": client_type,
                              "isEnabled": True,
                              "config": merged,
                          }
                      },
                  )["createDownloadClientConfig"]
                  client_id = res["id"]
                  print(f"created download client {res['name']} ({client_id})")

              for scope, category in (categories or {}).items():
                  entries = graphql(url, api_key, GET_ROUTING, {"scope": scope})["downloadClientRouting"]
                  updated = []
                  found = False
                  for entry in entries:
                      if entry["clientId"] == client_id:
                          entry = {**entry, "enabled": True, "category": category}
                          found = True
                      updated.append(entry)
                  if not found:
                      updated.append(
                          {
                              "clientId": client_id,
                              "enabled": True,
                              "category": category,
                              "recentQueuePriority": None,
                              "olderQueuePriority": None,
                              "removeCompleted": True,
                              "removeFailed": True,
                          }
                      )
                  graphql(
                      url,
                      api_key,
                      UPDATE_ROUTING,
                      {"input": {"scope": scope, "entries": updated}},
                  )
                  print(f"set {scope} routing category to {category} ({display_name})")


          def disable_download_client(url, api_key, client_type):
              clients = graphql(url, api_key, LIST_CLIENTS)["downloadClientConfigs"]
              for c in clients:
                  if c["clientType"] == client_type and c.get("isEnabled"):
                      graphql(
                          url,
                          api_key,
                          UPDATE_CLIENT,
                          {"input": {"id": c["id"], "isEnabled": False}},
                      )
                      print(f"disabled download client {c['name']} ({c['id']})")


          def sync_prowlarr(url, api_key, cfg):
              indexers = graphql(url, api_key, LIST_INDEXERS, {"providerType": "prowlarr"})["indexers"]
              existing = next((i for i in indexers if i["providerType"] == "prowlarr"), None)
              base_cfg = existing_non_secret_config(existing["config"]) if existing else []
              url_key = "base_url"
              if existing:
                  for item in existing.get("config") or []:
                      if item.get("role") == "CONNECTION_URL":
                          url_key = item["key"]
                          break
              merged = merge_config(
                  base_cfg,
                  [
                      {"key": url_key, "stringValue": cfg["baseUrl"]},
                      {"key": "api_key", "secretValue": read_secret(cfg["apiKeyFile"])},
                  ],
              )
              if existing:
                  indexer_id = existing["id"]
                  graphql(
                      url,
                      api_key,
                      UPDATE_INDEXER,
                      {"input": {"id": indexer_id, "isEnabled": True, "config": merged}},
                  )
                  print(f"updated indexer {existing['name']} ({indexer_id})")
              else:
                  res = graphql(
                      url,
                      api_key,
                      CREATE_INDEXER,
                      {
                          "input": {
                              "name": "Prowlarr",
                              "providerType": "prowlarr",
                              "isEnabled": True,
                              "config": merged,
                          }
                      },
                  )["createIndexerConfig"]
                  indexer_id = res["id"]
                  print(f"created indexer {res['name']} ({indexer_id})")

              graphql(url, api_key, SYNC_INDEXER, {"id": indexer_id})
              print(f"synced prowlarr indexers ({indexer_id})")


          def sync_silo(url, api_key, cfg, silo_api_key):
              plugins = graphql(url, api_key, LIST_PLUGINS)["plugins"]
              jf = next((p for p in plugins if p["id"] == "jellyfin"), None)
              if not jf or not jf["isInstalled"]:
                  graphql(url, api_key, BEGIN_INSTALL_PLUGIN, {"pluginId": "jellyfin"})
                  for _ in range(60):
                      time.sleep(2)
                      plugins = graphql(url, api_key, LIST_PLUGINS)["plugins"]
                      jf = next((p for p in plugins if p["id"] == "jellyfin"), None)
                      if jf and jf["isInstalled"]:
                          break
                  else:
                      raise SystemExit("timed out waiting for jellyfin plugin install")
                  print("installed jellyfin/silo notification plugin")

              # scryer probes /System/Info/Public on create/update; wait for silo
              wait_ready(f"{cfg['baseUrl'].rstrip('/')}/System/Info/Public", label="silo")

              servers = graphql(url, api_key, LIST_MEDIA_SERVERS)["mediaServerConnections"]
              existing = next(
                  (s for s in servers if s["provider"] == "JELLYFIN" and s["displayName"] == "Silo"),
                  None,
              )
              if existing:
                  graphql(
                      url,
                      api_key,
                      UPDATE_MEDIA_SERVER,
                      {
                          "input": {
                              "id": existing["id"],
                              "baseUrl": cfg["baseUrl"],
                              "externalUrl": cfg["externalUrl"],
                              "apiKey": silo_api_key,
                              "enabled": True,
                          }
                      },
                  )
                  print(f"updated media server Silo ({existing['id']})")
              else:
                  res = graphql(
                      url,
                      api_key,
                      CREATE_MEDIA_SERVER,
                      {
                          "input": {
                              "provider": "JELLYFIN",
                              "displayName": "Silo",
                              "baseUrl": cfg["baseUrl"],
                              "externalUrl": cfg["externalUrl"],
                              "apiKey": silo_api_key,
                              "enabled": True,
                          }
                      },
                  )["createMediaServerConnection"]
                  print(f"created media server Silo ({res['id']})")


          def main():
              spec = json.loads(pathlib.Path(sys.argv[1]).read_text())
              cred_dir = pathlib.Path(os.environ["CREDENTIALS_DIRECTORY"])
              scryer_key = read_secret(cred_dir / "api-key")

              wait_ready(spec["healthUrl"])

              if "disabledFacets" in spec:
                  graphql(
                      spec["graphqlUrl"],
                      scryer_key,
                      UPDATE_GENERAL,
                      {"input": {"disabledFacets": spec["disabledFacets"]}},
                  )
                  print(f"synced disabledFacets={spec['disabledFacets']}")
              if "autoUpdatePluginPatches" in spec:
                  graphql(
                      spec["graphqlUrl"],
                      scryer_key,
                      UPDATE_PLUGIN_AUTO_UPDATE,
                      {"input": {"enabled": spec["autoUpdatePluginPatches"]}},
                  )
                  print(f"synced autoUpdatePluginPatches={spec['autoUpdatePluginPatches']}")
              for scope, fields in spec.get("mediaSettings", {}).items():
                  graphql(
                      spec["graphqlUrl"],
                      scryer_key,
                      UPDATE_MEDIA,
                      {"input": {"scope": scope, **fields}},
                  )
                  print(f"synced {scope} media settings {fields}")
              if spec.get("sabnzbd"):
                  cfg = spec["sabnzbd"]
                  sync_download_client(
                      spec["graphqlUrl"],
                      scryer_key,
                      "sabnzbd",
                      "SABnzbd",
                      cfg["host"],
                      cfg["port"],
                      read_secret(cfg["apiKeyFile"]),
                      cfg.get("categories"),
                  )
              if spec.get("weaver"):
                  cfg = spec["weaver"]
                  sync_download_client(
                      spec["graphqlUrl"],
                      scryer_key,
                      "weaver",
                      "Weaver",
                      cfg["host"],
                      cfg["port"],
                      read_secret(cred_dir / "weaver-api-key"),
                      cfg.get("categories"),
                  )
              if spec.get("disableSabnzbd"):
                  disable_download_client(spec["graphqlUrl"], scryer_key, "sabnzbd")
              if spec.get("prowlarr"):
                  sync_prowlarr(spec["graphqlUrl"], scryer_key, spec["prowlarr"])
              if spec.get("silo"):
                  silo_key = read_secret(cred_dir / "silo-api-key")
                  sync_silo(spec["graphqlUrl"], scryer_key, spec["silo"], silo_key)


          if __name__ == "__main__":
              main()
        '';
      in
      {
        config = {
          systemd.services.scryer = {
            description = "Scryer media manager";
            wantedBy = [ "multi-user.target" ];
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            unitConfig.RequiresMountsFor = [ mediaRoot ];
            environment = {
              HOME = stateDir;
              SCRYER_BIND = "${listenAddress}:${toString listenPort}";
              SCRYER_DB_PATH = "${stateDir}/scryer.db";
              SCRYER_MOVIES_PATH = "${mediaRoot}/movies";
              SCRYER_SERIES_PATH = "${mediaRoot}/tv";
              SCRYER_RATE_LIMIT_TRUSTED_PROXY_IPS = "127.0.0.1,::1";
              SCRYER_AUTH_ENABLED = "false";
              TZ = "Europe/Berlin";
            };
            serviceConfig = {
              ExecStart = lib.getExe pkgs.local.scryer;
              DynamicUser = true;
              SupplementaryGroups = [ "media" ];
              ReadWritePaths = [
                "${mediaRoot}/movies"
                "${mediaRoot}/tv"
                "${mediaRoot}/downloads"
              ];
              StateDirectory = serviceName;
              WorkingDirectory = stateDir;
              UMask = "0002";
              Restart = "on-failure";
            };
          };

          clan.core.vars.generators.scryer-api = {
            prompts.api-key = {
              description = "scryer admin api key (https://${localHost}, Settings -> Profile -> API keys, never expires)";
              type = "hidden";
              persist = true;
            };
            files.api-key.restartUnits = [ "scryer-sync.service" ];
          };

          clan.core.vars.generators.scryer-newznab = {
            prompts.api-key = {
              description = "scryer newznab client api key (https://${localHost}, Indexers -> Client management)";
              type = "hidden";
              persist = true;
            };
            files.api-key = { };
          };

          systemd.services.scryer-sync = lib.mkIf syncEnabled {
            description = "sync download clients and indexers into scryer";
            after = [
              "scryer.service"
            ]
            ++ lib.optional syncSabnzbd "sabnzbd-api.service"
            ++ lib.optional syncWeaver "weaver.service"
            ++ lib.optional syncProwlarr "prowlarr-api.service"
            ++ lib.optional syncSilo "silo.service";
            requires = [
              "scryer.service"
            ]
            ++ lib.optional syncSabnzbd "sabnzbd-api.service"
            ++ lib.optional syncWeaver "weaver.service"
            ++ lib.optional syncProwlarr "prowlarr-api.service";
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              Restart = "on-failure";
              RestartSec = 10;
              DynamicUser = true;
              SupplementaryGroups =
                lib.optional syncSabnzbd "sabnzbd-api" ++ lib.optional syncProwlarr "prowlarr-api";
              LoadCredential = [
                "api-key:${config.clan.core.vars.generators.scryer-api.files.api-key.path}"
              ]
              ++ lib.optional syncWeaver "weaver-api-key:${config.clan.core.vars.generators.weaver-api.files.api-key.path}"
              ++ lib.optional syncSilo "silo-api-key:${config.clan.core.vars.generators.silo-api.files.api-key.path}";
              ProtectSystem = "strict";
              ProtectHome = true;
              PrivateDevices = true;
              NoNewPrivileges = true;
              RestrictAddressFamilies = [
                "AF_INET"
                "AF_INET6"
              ];
              CapabilityBoundingSet = "";
              ExecStart = "${lib.getExe pkgs.python3} -B ${syncScript} ${syncSpec}";
            };
          };

          services.tinyauth.settings = lib.mkIf config.services.tinyauth.enable {
            APPS_SCRYER_CONFIG_DOMAIN = localHost;
            APPS_SCRYER_OAUTH_GROUPS = "admin";
            APPS_SCRYER_PATH_ALLOW = "^/(graphql|health|mcp|api).*";
          };

          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
            reverse_proxy ${listenUrl}
          '';

          clan.core.state.scryer = {
            folders = [ "/var/backup/scryer" ];
            preBackupScript = ''
              export PATH=${
                lib.makeBinPath [
                  pkgs.sqlite
                  pkgs.coreutils
                ]
              }
              mkdir -p /var/backup/scryer
              if [ -f ${stateDir}/scryer.db ]; then
                sqlite3 -nofollow ${stateDir}/scryer.db ".timeout 120000" ".backup '/var/backup/scryer/scryer.db'"
              fi
            '';
          };
        };
      };
  };
}
