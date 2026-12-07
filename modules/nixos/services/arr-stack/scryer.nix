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
      serviceName = "scryer";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 8092;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
      stateDir = "/var/lib/private/${serviceName}";
      jsonFormat = pkgs.formats.json { };

      syncSabnzbd = config.services.sabnzbd.enable;
      syncProwlarr = config.services.prowlarr.enable;
      syncSilo = (config.systemd.services ? silo) && (config.clan.core.vars.generators ? silo-api);
      syncEnabled = syncSabnzbd || syncProwlarr || syncSilo;

      syncSpec = jsonFormat.generate "scryer-sync.json" {
        graphqlUrl = "${listenUrl}/graphql";
        healthUrl = "${listenUrl}/health";
        disabledFacets = [ "ANIME" ];
        autoUpdatePluginPatches = true;
        sabnzbd = lib.optionalAttrs syncSabnzbd {
          host = "localhost";
          port = toString config.services.sabnzbd.settings.misc.port;
          apiKeyFile = "/run/arr-api-keys/sabnzbd/api-key";
          categories = {
            MOVIE = "movies";
            SERIES = "tv";
          };
        };
        prowlarr = lib.optionalAttrs syncProwlarr {
          baseUrl = "http://127.0.0.1:${toString config.services.prowlarr.settings.server.port}";
          apiKeyFile = "/run/arr-api-keys/prowlarr/api-key";
        };
        silo = lib.optionalAttrs syncSilo {
          baseUrl = "http://127.0.0.1:8097";
          events = [
            "import_complete"
            "upgrade"
            "rename"
            "file_deleted"
            "file_deleted_for_upgrade"
            "title_moved"
          ];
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


        def wait_ready(url):
            last_err = None
            for _ in range(60):
                try:
                    with urllib.request.urlopen(url, timeout=10) as resp:
                        if resp.status == 200:
                            return
                except Exception as err:
                    last_err = err
                time.sleep(2)
            raise SystemExit(f"scryer not ready at {url}: {last_err}")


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
          beginInstallPlugin(pluginId: $pluginId) { pluginId status }
        }
        """

        LIST_NOTIFICATION_CHANNELS = """
        query ListNotificationChannels {
          notificationChannels {
            id
            name
            channelType
            isEnabled
          }
        }
        """

        CREATE_NOTIFICATION_CHANNEL = """
        mutation CreateNotificationChannel($input: CreateNotificationChannelInput!) {
          createNotificationChannel(input: $input) { id name }
        }
        """

        UPDATE_NOTIFICATION_CHANNEL = """
        mutation UpdateNotificationChannel($input: UpdateNotificationChannelInput!) {
          updateNotificationChannel(input: $input) { id name }
        }
        """

        LIST_NOTIFICATION_SUBSCRIPTIONS = """
        query ListNotificationSubscriptions {
          notificationSubscriptions {
            id
            channelId
            eventType
            scope
            isEnabled
          }
        }
        """

        CREATE_NOTIFICATION_SUBSCRIPTION = """
        mutation CreateNotificationSubscription($input: CreateNotificationSubscriptionInput!) {
          createNotificationSubscription(input: $input) { id eventType }
        }
        """


        def sync_sabnzbd(url, api_key, cfg):
            clients = graphql(url, api_key, LIST_CLIENTS)["downloadClientConfigs"]
            existing = next((c for c in clients if c["clientType"] == "sabnzbd"), None)
            base_cfg = existing_non_secret_config(existing["config"]) if existing else []
            merged = merge_config(
                base_cfg,
                [
                    {"key": "host", "stringValue": cfg["host"]},
                    {"key": "port", "stringValue": cfg["port"]},
                    {"key": "use_ssl", "boolValue": False},
                    {"key": "api_key", "secretValue": read_secret(cfg["apiKeyFile"])},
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
                            "name": "SABnzbd",
                            "clientType": "sabnzbd",
                            "isEnabled": True,
                            "config": merged,
                        }
                    },
                )["createDownloadClientConfig"]
                client_id = res["id"]
                print(f"created download client {res['name']} ({client_id})")

            for scope, category in (cfg.get("categories") or {}).items():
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
                print(f"set {scope} routing category to {category}")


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

            channels = graphql(url, api_key, LIST_NOTIFICATION_CHANNELS)["notificationChannels"]
            existing = next(
                (c for c in channels if c["channelType"] == "jellyfin" and c["name"] == "Silo"),
                None,
            )
            channel_cfg = [
                {"key": "base_url", "stringValue": cfg["baseUrl"]},
                {"key": "api_key", "secretValue": silo_api_key},
            ]
            if existing:
                channel_id = existing["id"]
                graphql(
                    url,
                    api_key,
                    UPDATE_NOTIFICATION_CHANNEL,
                    {"input": {"id": channel_id, "isEnabled": True, "config": channel_cfg}},
                )
                print(f"updated notification channel Silo ({channel_id})")
            else:
                res = graphql(
                    url,
                    api_key,
                    CREATE_NOTIFICATION_CHANNEL,
                    {
                        "input": {
                            "name": "Silo",
                            "channelType": "jellyfin",
                            "isEnabled": True,
                            "config": channel_cfg,
                        }
                    },
                )["createNotificationChannel"]
                channel_id = res["id"]
                print(f"created notification channel Silo ({channel_id})")

            subs = graphql(url, api_key, LIST_NOTIFICATION_SUBSCRIPTIONS)["notificationSubscriptions"]
            existing_events = {
                s["eventType"] for s in subs if s.get("channelId") == channel_id and s.get("scope") == "global"
            }
            for event_type in cfg["events"]:
                if event_type not in existing_events:
                    graphql(
                        url,
                        api_key,
                        CREATE_NOTIFICATION_SUBSCRIPTION,
                        {
                            "input": {
                                "channelId": channel_id,
                                "eventType": event_type,
                                "scope": "global",
                                "isEnabled": True,
                            }
                        },
                    )
                    print(f"subscribed Silo channel to {event_type}")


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
            if spec.get("sabnzbd"):
                sync_sabnzbd(spec["graphqlUrl"], scryer_key, spec["sabnzbd"])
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
        # --- service ---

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
            # DynamicUser implies ProtectSystem=strict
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

        # --- sync ---

        clan.core.vars.generators.scryer-api = lib.mkIf syncEnabled {
          prompts.api-key = {
            description = "scryer admin api key (https://${localHost}, Settings -> Profile -> API keys, never expires)";
            type = "hidden";
            persist = true;
          };
          files.api-key.restartUnits = [ "scryer-sync.service" ];
        };

        systemd.services.scryer-sync = lib.mkIf syncEnabled {
          description = "sync download clients and indexers into scryer";
          after = [
            "scryer.service"
          ]
          ++ lib.optional syncSabnzbd "sabnzbd-api.service"
          ++ lib.optional syncProwlarr "prowlarr-api.service";
          requires = [
            "scryer.service"
          ]
          ++ lib.optional syncSabnzbd "sabnzbd-api.service"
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

        # --- tinyauth ---

        services.tinyauth.settings = lib.mkIf config.services.tinyauth.enable {
          APPS_SCRYER_CONFIG_DOMAIN = localHost;
          APPS_SCRYER_OAUTH_GROUPS = "admin";
          APPS_SCRYER_PATH_ALLOW = "^/(graphql|health|mcp|api).*";
        };

        # --- homepage ---

        services.homepage-dashboard.services = [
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

        # --- gatus ---

        services.gatus.settings.endpoints = [
          {
            name = "Scryer";
            # backend check on purpose: the edge is forward-auth, tinyauth answers 302 without reaching the service
            url = "${listenUrl}/health";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        # --- caddy ---

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
          reverse_proxy ${listenUrl}
        '';

        # --- backup ---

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
}
