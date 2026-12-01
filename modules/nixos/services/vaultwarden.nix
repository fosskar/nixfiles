{
  flake.modules.nixos.vaultwarden =
    {
      flake-self,
      config,
      lib,
      pkgs,
      ...
    }:
    let
      serviceName = "vault";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 8222;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
      autheliaEnabled = config.services.authelia.instances.main.enable or false;
    in
    {
      security.audit.rules = [
        "-a always,exit -F dir=/var/lib/vaultwarden -F perm=wa -F uid!=vaultwarden -k vaultwarden_tamper"
      ];

      # dashboard tile + health check via the default options (collected
      # clan-wide by the homepage/gatus collectors)
      services.homepage-dashboard.services = [
        {
          "security" = [
            {
              "Vaultwarden" = {
                href = "https://${localHost}";
                icon = "sh-vaultwarden-light";
                siteMonitor = "${listenUrl}/alive";
              };
            }
          ];
        }
      ];

      services.gatus.settings.endpoints = [
        {
          name = "Vaultwarden";
          url = "https://${localHost}/alive";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
      ];

      services.caddy.virtualHosts.${localHost}.extraConfig = ''
        header Strict-Transport-Security "max-age=31536000; includeSubDomains"
        @admin path /admin /admin/*
        handle @admin {
          ${lib.optionalString autheliaEnabled "import authelia"}
          reverse_proxy ${listenUrl}
        }
        handle {
          reverse_proxy ${listenUrl}
        }
      '';

      services.authelia.instances.main.settings.access_control.rules = lib.mkIf autheliaEnabled (
        lib.mkBefore [
          {
            domain = [ localHost ];
            resources = [ "^/admin([/?].*)?$" ];
            subject = [ "group:admin" ];
            policy = "two_factor";
          }
          {
            domain = [ localHost ];
            resources = [ "^/admin([/?].*)?$" ];
            policy = "deny";
          }
        ]
      );

      services.authelia.instances.main.settings.identity_providers.oidc.clients = [
        {
          client_id = "vaultwarden";
          client_name = "Vaultwarden";
          client_secret = "{{ secret \"${
            config.clan.core.vars.generators.vaultwarden.files."oauth-client-secret-hash".path
          }\" }}";
          public = false;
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
          response_types = [ "code" ];
          grant_types = [ "authorization_code" ];
          token_endpoint_auth_method = "client_secret_basic";
        }
      ];

      clan.core.vars.generators.vaultwarden = {
        files = {
          "oauth-client-secret-hash" = {
            owner = "authelia-main";
            group = "authelia-main";
            restartUnits = [ "authelia-main.service" ];
          };
          "admin-token".deploy = false;
          "sso.env".restartUnits = [ "vaultwarden.service" ];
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
          SSO_AUTHORITY = "https://auth.${flake-self.domains.public}";
          SSO_CLIENT_CACHE_EXPIRATION = 3600;

          # decouple vaultwarden session from sso token lifetime
          SSO_AUTH_ONLY_NOT_SESSION = true;
        };
      };

      clan.core.postgresql.enable = true;
      clan.core.postgresql.databases.vaultwarden = {
        create.enable = false;
        restore.stopOnRestore = [ "vaultwarden.service" ];
      };
      # attachments, sends and rsa_key.pem live outside the database:
      # https://github.com/dani-garcia/vaultwarden/wiki/Backing-up-your-vault
      clan.core.state.vaultwarden.folders = [ "/var/lib/vaultwarden" ];
    };
}
