# lldap over file-based auth: user management via web UI,
# keeps personal data (family names etc.) out of nix store and git
{
  flake.modules.nixos.lldap =
    {
      flake-self,
      config,
      lib,
      pkgs,
      ...
    }:
    let
      serviceName = "ldap";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 17170;
      listenUrl = "http://${listenAddress}:${toString listenPort}";

      autheliaOidc = lib.attrByPath [
        "services"
        "authelia"
        "instances"
        "main"
        "settings"
        "identity_providers"
        "oidc"
      ] { } config;

      usedPolicyNames = lib.unique (
        lib.filter builtins.isString (
          map (client: client.authorization_policy or null) (autheliaOidc.clients or [ ])
        )
      );

      allPolicies = autheliaOidc.authorization_policies or { };

      extractPolicyGroups =
        policyName:
        let
          rules = (allPolicies.${policyName} or { }).rules or [ ];
          subjects = lib.concatMap (
            rule:
            let
              subj = rule.subject or [ ];
            in
            if builtins.isList subj then lib.flatten subj else [ subj ]
          ) rules;
        in
        lib.concatMap (
          subj:
          if builtins.isString subj && lib.hasPrefix "group:" subj then
            [ (lib.removePrefix "group:" subj) ]
          else
            [ ]
        ) subjects;

      autheliaGroups = lib.concatMap extractPolicyGroups usedPolicyNames;

      tinyauthSettings = lib.attrByPath [ "services" "tinyauth" "settings" ] { } config;
      tinyauthGroups = lib.concatLists (
        lib.mapAttrsToList (
          name: value:
          if lib.hasPrefix "APPS_" name && lib.hasSuffix "_OAUTH_GROUPS" name && builtins.isString value then
            lib.filter (g: g != "") (lib.splitString "," value)
          else
            [ ]
        ) tinyauthSettings
      );

      ensuredGroups = lib.sort builtins.lessThan (
        lib.unique (autheliaGroups ++ tinyauthGroups ++ config.nixfiles.lldap.groups)
      );

      ensureGroupsScript = pkgs.writeShellApplication {
        name = "lldap-ensure-groups";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
        ];
        text = ''
          set -euo pipefail

          url="${listenUrl}"
          password="$(cat "$CREDENTIALS_DIRECTORY/password")"
          desired_groups='${builtins.toJSON ensuredGroups}'

          # wait for lldap's http endpoint to come up
          for _ in $(seq 1 30); do
            if curl -fsS -o /dev/null "$url"; then
              break
            fi
            sleep 1
          done

          login_payload="$(jq -nc --arg u "admin" --arg p "$password" '{username: $u, password: $p}')"
          token="$(
            curl -fsS -X POST "$url/auth/simple/login" \
              -H "Content-Type: application/json" \
              -d "$login_payload" \
              | jq -er '.token'
          )"

          existing_json="$(
            curl -fsS -X POST "$url/api/graphql" \
              -H "Authorization: Bearer $token" \
              -H "Content-Type: application/json" \
              -d '{"query":"{ groups { displayName } }"}'
          )"

          if jq -e '.errors and (.errors | length > 0)' >/dev/null <<<"$existing_json"; then
            echo "lldap graphql query failed: $existing_json" >&2
            exit 1
          fi

          missing_groups="$(
            jq -rn \
              --argjson desired "$desired_groups" \
              --argjson existing "$(jq '.data.groups | map(.displayName)' <<<"$existing_json")" \
              '$desired - $existing | .[]'
          )"

          if [ -z "$missing_groups" ]; then
            exit 0
          fi

          while IFS= read -r group_name; do
            [ -n "$group_name" ] || continue
            mutation_payload="$(
              jq -nc \
                --arg name "$group_name" \
                '{query: "mutation($name: String!) { createGroup(name: $name) { id displayName } }", variables: {name: $name}}'
            )"
            resp="$(
              curl -fsS -X POST "$url/api/graphql" \
                -H "Authorization: Bearer $token" \
                -H "Content-Type: application/json" \
                -d "$mutation_payload"
            )"
            if jq -e '.errors and (.errors | length > 0)' >/dev/null <<<"$resp"; then
              echo "failed to create lldap group $group_name: $resp" >&2
              exit 1
            fi
            echo "created lldap group: $group_name"
          done <<<"$missing_groups"
        '';
      };
    in
    {
      options.nixfiles.lldap.groups = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = ''
          Additional LLDAP group names to ensure exist declaratively.
          Groups referenced by active Authelia OIDC policies and Tinyauth
          apps are included automatically. Users and memberships remain
          managed in the LLDAP web UI.
        '';
      };

      config = {
        clan.core.vars.generators.lldap = {
          files = {
            "jwt-secret" = {
              restartUnits = [ "lldap.service" ];
            };
            "password" = {
              restartUnits = [ "lldap.service" ];
            };
            # kept as envfile so existing LLDAP_KEY_SEED is never rotated (rotating
            # it would invalidate every stored user password hash)
            "envfile" = {
              restartUnits = [ "lldap.service" ];
            };
          };

          runtimeInputs = [ pkgs.pwgen ];
          script = ''
            pwgen -s 64 1 | tr -d '\n' > "$out/jwt-secret"
            pwgen -s 32 1 | tr -d '\n' > "$out/password"

            KEYSEED="$(pwgen -s 32 1)"
            echo "LLDAP_KEY_SEED=$KEYSEED" > "$out/envfile"
          '';
        };

        services.lldap = {
          enable = true;

          settings = {
            ldap_base_dn = "dc=nixbox,dc=local";
            ldap_host = "127.0.0.1";
            ldap_user_email = "admin@${flake-self.domains.public}";

            http_host = listenAddress;
            http_port = listenPort;
            http_url = "https://${localHost}";

            force_ldap_user_pass_reset = "always";
          };

          # via environment, not settings: upstream's start script checks only
          # settings.jwt_secret and $LLDAP_JWT_SECRET_FILE, so moving this to
          # settings.jwt_secret_file would make it generate and export a fresh
          # ./jwt_secret_file that overrides settings
          environment = {
            LLDAP_JWT_SECRET_FILE = "/run/credentials/lldap.service/jwt-secret";
            LLDAP_LDAP_USER_PASS_FILE = "/run/credentials/lldap.service/password";
          };

          environmentFile = config.clan.core.vars.generators.lldap.files."envfile".path;
        };

        systemd.services.lldap.serviceConfig.LoadCredential = [
          "jwt-secret:${config.clan.core.vars.generators.lldap.files."jwt-secret".path}"
          "password:${config.clan.core.vars.generators.lldap.files."password".path}"
        ];

        # declaratively ensure referenced groups exist in lldap without touching
        # users, memberships, or deleting any extra groups created in the UI
        systemd.services.lldap-ensure-groups = lib.mkIf (ensuredGroups != [ ]) {
          description = "Ensure declarative LLDAP groups exist";
          after = [ "lldap.service" ];
          requires = [ "lldap.service" ];
          partOf = [ "lldap.service" ];
          wantedBy = [
            "multi-user.target"
            "lldap.service"
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            DynamicUser = true;
            LoadCredential = [
              "password:${config.clan.core.vars.generators.lldap.files."password".path}"
            ];
            ExecStart = lib.getExe ensureGroupsScript;
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
            ];
          };
        };

        services.homepage-dashboard.services = [
          {
            "management" = [
              {
                "LLDAP" = {
                  href = "https://${localHost}";
                  icon = "sh-lldap-light";
                  description = "ldap, users";
                  siteMonitor = listenUrl;
                };
              }
            ];
          }
        ];

        services.gatus.settings.endpoints = [
          {
            name = "LLDAP";
            # backend check on purpose: the edge is forward-auth, tinyauth answers 302 without reaching the service
            url = listenUrl;
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        # lldap does not throttle failed logins and checks the same passwords
        # authelia uses as first factor, so forward-auth must sit in front
        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
          header {
            Strict-Transport-Security "max-age=31536000; includeSubDomains"
            X-Content-Type-Options "nosniff"
            X-Frame-Options "SAMEORIGIN"
            X-Robots-Tag "noindex, nofollow, nosnippet, noarchive"
            X-Download-Options "noopen"
            X-Permitted-Cross-Domain-Policies "none"
          }
          reverse_proxy ${listenUrl}
        '';

        services.tinyauth.settings = lib.mkIf config.services.tinyauth.enable {
          APPS_LDAP_CONFIG_DOMAIN = localHost;
          APPS_LDAP_OAUTH_GROUPS = "user,admin";
        };

        clan.core.state.lldap = {
          folders = [ "/var/backup/lldap" ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.sqlite
                pkgs.coreutils
              ]
            }
            mkdir -p /var/backup/lldap
            if [ -f /var/lib/private/lldap/users.db ]; then
              sqlite3 -nofollow /var/lib/private/lldap/users.db ".timeout 120000" ".backup '/var/backup/lldap/users.db'"
            fi
          '';
        };
      };
    };
}
