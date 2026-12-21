{ nixfiles, ... }:
let
  serviceName = "vault";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 8222;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.vaultwarden = {
    exports.homepage = [
      {
        "apps" = [
          {
            "Vaultwarden" = {
              href = "https://${localHost}";
              icon = "sh-vaultwarden-light";
              description = "passwords, bitwarden";
              siteMonitor = "${listenUrl}/alive";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Vaultwarden";
        url = "https://${localHost}/alive";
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
      {
        security.audit.rules = [
          "-a always,exit -F dir=/var/lib/vaultwarden -F perm=wa -F uid!=vaultwarden -k vaultwarden_tamper"
        ];

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          header Strict-Transport-Security "max-age=31536000; includeSubDomains"
          @admin path /admin /admin/*
          handle @admin {
            ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
            reverse_proxy ${listenUrl}
          }
          handle {
            reverse_proxy ${listenUrl}
          }
        '';

        services.tinyauth.settings = lib.mkIf config.services.tinyauth.enable {
          APPS_VAULT_CONFIG_DOMAIN = localHost;
          APPS_VAULT_OAUTH_GROUPS = "admin";
        };

        services.authelia.instances.main.settings.identity_providers.oidc.clients = [
          {
            client_id = "vaultwarden";
            client_name = "Vaultwarden";
            client_secret = "{{ secret \"${
              config.clan.core.vars.generators.vaultwarden.files."oauth-client-secret-hash".path
            }\" }}";
            consent_mode = "implicit";
            authorization_policy = "users";
            require_pkce = true;
            pkce_challenge_method = "S256";
            redirect_uris = [ "https://${localHost}/identity/connect/oidc-signin" ];
            scopes = [
              "openid"
              "profile"
              "email"
            ];
          }
        ];

        local.pocket-id.clients.vaultwarden = {
          name = "Vaultwarden";
          launchURL = "https://${localHost}";
          logoUrl = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/svg/vaultwarden.svg";
          darkLogoUrl = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/svg/vaultwarden-light.svg";
          allowedGroups = [
            "user"
            "admin"
          ];
          callbackURLs = [ "https://${localHost}/identity/connect/oidc-signin" ];
          secretFile = config.clan.core.vars.generators.vaultwarden.files."sso.env".path;
          secretEnvKey = "SSO_CLIENT_SECRET";
        };

        clan.core.vars.generators.vaultwarden = {
          files = {
            "oauth-client-secret-hash" = {
              owner = "authelia-main";
              group = "authelia-main";
              restartUnits = [ "authelia-main.service" ];
            };
            "admin-token".deploy = false;
            "sso.env".restartUnits = [
              "vaultwarden.service"
              "pocket-id-provision.service"
            ];
          };

          runtimeInputs = [
            pkgs.pwgen
            pkgs.authelia
            pkgs.libargon2
          ];
          script = ''
            SECRET=$(pwgen -s 64 1)
            authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/oauth-client-secret-hash"

            ADMIN=$(pwgen -s 48 1)
            echo -n "$ADMIN" > "$out/admin-token"
            ADMIN_HASH=$(echo -n "$ADMIN" | argon2 "$(pwgen -s 32 1)" -e -id -k 65540 -t 3 -p 4)

            {
              echo "SSO_CLIENT_SECRET=$SECRET"
              echo "ADMIN_TOKEN='$ADMIN_HASH'"
            } > "$out/sso.env"
          '';
        };

        clan.core.vars.generators.smtp.files."smtp-env".restartUnits = [ "vaultwarden.service" ];

        services.vaultwarden = {
          enable = true;
          dbBackend = "postgresql";
          configurePostgres = true;
          environmentFile = [
            config.clan.core.vars.generators.vaultwarden.files."sso.env".path
            config.clan.core.vars.generators.smtp.files."smtp-env".path
          ];

          config = {
            DOMAIN = "https://${localHost}";
            ROCKET_ADDRESS = listenAddress;
            ROCKET_PORT = listenPort;
            IP_HEADER = "X-Forwarded-For";
            IP_HEADER_TRUSTED_PROXIES = "127.0.0.1,::1";

            SIGNUPS_ALLOWED = false;
            SHOW_PASSWORD_HINT = false;
            CLIENT_SUPPRESS_ONBOARDING = true;

            SSO_ENABLED = true;
            SSO_ONLY = false;
            SSO_SIGNUPS_ALLOWED = true;
            SSO_PKCE = true;
            SSO_CLIENT_ID = "vaultwarden";
            SSO_AUTHORITY = "https://auth.${nixfiles.domains.public}";
            SSO_CLIENT_CACHE_EXPIRATION = 3600;
            SSO_AUTH_ONLY_NOT_SESSION = true;
          };
        };

        clan.core.postgresql.enable = true;
        clan.core.postgresql.databases.vaultwarden = {
          create.enable = false;
          restore.stopOnRestore = [ "vaultwarden.service" ];
        };
        # attachments, sends, and rsa_key.pem live outside the database
        clan.core.state.vaultwarden.folders = [ "/var/lib/vaultwarden" ];
      };
  };
}
