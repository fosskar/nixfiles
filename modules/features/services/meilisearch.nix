{ config, ... }:
let
  listenPort = 7700;
  localHost = "meilisearch.${config.flake.domains.local}";
  writeActions = [
    "search"
    "documents.*"
    "indexes.*"
    "settings.*"
    "tasks.*"
    "stats.*"
  ];
in
{
  # shared tenant metadata exposed via flake-self for cross-host consumers
  flake.meilisearch = {
    url = "https://${localHost}";

    # fixed arbitrary uids: meilisearch derives each tenant's api key from it
    tenants = {
      silo = {
        uid = "1c0dad77-d863-45b3-b1cf-23af79aa45d3";
        indexes = [ "silo_*" ];
        actions = writeActions;
      };
      radicle-search = {
        uid = "21d5efb6-07bf-4ce7-b0d3-44f01ed84714";
        indexes = [ "radicle_*" ];
        actions = writeActions;
      };
      radicle-httpd = {
        uid = "148e4aab-a98f-42b3-b505-cf69bfd0d834";
        indexes = [ "radicle_*" ];
        actions = [ "search" ];
      };
    };

    # stays in vars store (deploy = false); host and tenants derive keys via identical clan defs
    masterGenerator = pkgs: {
      share = true;
      files.key.deploy = false;
      runtimeInputs = [ pkgs.openssl ];
      script = ''
        openssl rand -hex 32 | tr -d '\n' > "$out/key"
      '';
    };

    # prints HMAC-SHA256(master key, uid), matching the key meilisearch derives for that uid
    tenantKey =
      pkgs: tenant:
      "${pkgs.lib.getExe pkgs.python3} -c 'import hmac, sys; print(hmac.new(open(sys.argv[1], \"rb\").read(), sys.argv[2].encode(), \"sha256\").hexdigest())' \"$in/meilisearch-master/key\" ${
        config.flake.meilisearch.tenants.${tenant}.uid
      }";
  };

  nixfiles.features.meilisearch = {
    exports.gatus = [
      {
        name = "Meilisearch";
        url = "https://${localHost}/health";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        flake-self,
        config,
        lib,
        pkgs,
        ...
      }:
      let
        listenUrl = "http://127.0.0.1:${toString listenPort}";
        generators = config.clan.core.vars.generators;
        tenantKeys = lib.mapAttrsToList (name: tenant: {
          inherit name;
          inherit (tenant) uid indexes actions;
          expiresAt = null;
        }) flake-self.meilisearch.tenants;
      in
      {
        clan.core.vars.generators.meilisearch-master = flake-self.meilisearch.masterGenerator pkgs;

        clan.core.vars.generators.meilisearch = {
          dependencies = [ "meilisearch-master" ];
          files.master-key.restartUnits = [ "meilisearch.service" ];
          script = ''
            cp "$in/meilisearch-master/key" "$out/master-key"
          '';
        };

        services.meilisearch = {
          enable = true;
          listenAddress = "127.0.0.1";
          inherit listenPort;
          masterKeyFile = generators.meilisearch.files.master-key.path;
          settings = {
            env = "production";
            max_indexing_memory = "512MiB";
            max_indexing_threads = 2;
          };
        };

        # return freed mimalloc pages promptly instead of holding peak indexing RSS
        systemd.services.meilisearch.environment = {
          MIMALLOC_ARENA_EAGER_COMMIT = "0";
          MIMALLOC_PURGE_DELAY = "10";
        };

        systemd.services.meilisearch-keys = {
          description = "create the meilisearch tenant api keys";
          wantedBy = [ "multi-user.target" ];
          after = [ "meilisearch.service" ];
          requires = [ "meilisearch.service" ];
          partOf = [ "meilisearch.service" ];
          path = [
            pkgs.curl
            pkgs.jq
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            DynamicUser = true;
            LoadCredential = "master-key:${generators.meilisearch.files.master-key.path}";
            RuntimeDirectory = "meilisearch-keys";
            WorkingDirectory = "/run/meilisearch-keys";
          };
          script = ''
            api() {
              curl --silent --show-error \
                --header "Authorization: Bearer $(cat "$CREDENTIALS_DIRECTORY/master-key")" \
                --header 'Content-Type: application/json' "$@"
            }

            curl --silent --show-error --fail --retry 30 --retry-delay 1 --retry-connrefused \
              ${listenUrl}/health >/dev/null

            jq -c '.[]' ${pkgs.writeText "meilisearch-keys.json" (builtins.toJSON tenantKeys)} | while read -r key; do
              uid=$(jq -r .uid <<<"$key")
              status=$(api --output current.json --write-out '%{http_code}' "${listenUrl}/keys/$uid")
              if [ "$status" = 200 ]; then
                # actions and indexes of a key cannot be changed
                if jq -e --argjson key "$key" \
                  '.actions == $key.actions and .indexes == $key.indexes' current.json >/dev/null; then
                  continue
                fi
                api --fail-with-body --request DELETE "${listenUrl}/keys/$uid"
              elif [ "$status" != 404 ]; then
                cat current.json >&2
                exit 1
              fi
              api --fail-with-body --request POST --data-binary "$key" ${listenUrl}/keys >/dev/null
              echo "created key $(jq -r .name <<<"$key")"
            done
          '';
        };

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy ${listenUrl}
        '';
      };
  };
}
