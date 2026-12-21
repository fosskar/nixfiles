{ nixfiles, ... }:
let
  serviceName = "dawarich";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 17190;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.dawarich = {
    exports.homepage = [
      {
        "apps" = [
          {
            "Dawarich" = {
              href = "https://${localHost}";
              icon = "sh-dawarich";
              description = "location history, gps";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Dawarich";
        url = "https://${localHost}";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        config,
        pkgs,
        ...
      }:
      {
        clan.core.vars.generators.dawarich = {
          files."secret-key-base".restartUnits = [ "dawarich-init-credentials.service" ];
          files."oauth-client-secret-hash" = {
            owner = "authelia-main";
            group = "authelia-main";
            restartUnits = [ "authelia-main.service" ];
          };
          files."oidc-env".restartUnits = [
            "dawarich-web.service"
            "dawarich-sidekiq-all.service"
            "pocket-id-provision.service"
          ];
          runtimeInputs = [
            pkgs.openssl
            pkgs.pwgen
            pkgs.authelia
          ];
          script = ''
            openssl rand -hex 64 | tr -d '\n' > "$out/secret-key-base"

            SECRET=$(pwgen -s 64 1)
            authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/oauth-client-secret-hash"
            echo "OIDC_CLIENT_SECRET=$SECRET" > "$out/oidc-env"
          '';
        };

        services.authelia.instances.main.settings.identity_providers.oidc.clients = [
          {
            client_id = "dawarich";
            client_name = "Dawarich";
            client_secret = "{{ secret \"${
              config.clan.core.vars.generators.dawarich.files."oauth-client-secret-hash".path
            }\" }}";
            consent_mode = "implicit";
            authorization_policy = "users";
            require_pkce = true;
            pkce_challenge_method = "S256";
            redirect_uris = [ "https://${localHost}/users/auth/openid_connect/callback" ];
            scopes = [
              "openid"
              "profile"
              "email"
            ];
          }
        ];

        local.pocket-id.clients.dawarich = {
          name = "Dawarich";
          launchURL = "https://${localHost}";
          logoUrl = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/svg/dawarich.svg";
          allowedGroups = [
            "user"
            "admin"
          ];
          callbackURLs = [ "https://${localHost}/users/auth/openid_connect/callback" ];
          secretFile = config.clan.core.vars.generators.dawarich.files."oidc-env".path;
          secretEnvKey = "OIDC_CLIENT_SECRET";
        };

        clan.core.vars.generators.smtp.files."smtp-env".restartUnits = [
          "dawarich-web.service"
          "dawarich-sidekiq-all.service"
        ];

        # upstream nixpkgs unit scripts trip SC2155 and SC2046
        systemd.services.dawarich-web.enableStrictShellChecks = false;
        systemd.services.dawarich-init-db.enableStrictShellChecks = false;
        systemd.services.dawarich-sidekiq-all.enableStrictShellChecks = false;
        systemd.services.dawarich-init-credentials.enableStrictShellChecks = false;

        services.dawarich = {
          enable = true;
          localDomain = localHost;
          webPort = listenPort;
          configureNginx = false;

          secretKeyBaseFile = config.clan.core.vars.generators.dawarich.files."secret-key-base".path;

          database.createLocally = true;
          redis.createLocally = true;

          smtp = {
            host = nixfiles.features.smtp.meta.host;
            port = nixfiles.features.smtp.meta.port;
            fromAddress = nixfiles.features.smtp.meta.from;
          };

          extraEnvFiles = [
            config.clan.core.vars.generators.smtp.files."smtp-env".path
            config.clan.core.vars.generators.dawarich.files."oidc-env".path
          ];

          environment = {
            # rails server reads BINDING; puma.rb alone binds 0.0.0.0
            BINDING = listenAddress;
            TIME_ZONE = "Europe/Berlin";

            OIDC_CLIENT_ID = "dawarich";
            OIDC_ISSUER = "https://auth.${nixfiles.domains.public}";
            OIDC_REDIRECT_URI = "https://${localHost}/users/auth/openid_connect/callback";
            OIDC_PKCE_ENABLED = "true";
            OIDC_PROVIDER_NAME = "Authelia";

            OIDC_AUTO_REGISTER = "true";
            ALLOW_EMAIL_PASSWORD_LOGIN = "false";
            ALLOW_EMAIL_PASSWORD_REGISTRATION = "false";
          };
        };

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          root * ${config.services.dawarich.package}/public
          @notFound not file
          reverse_proxy @notFound ${listenUrl}
          file_server
        '';

        clan.core.postgresql.enable = true;
        clan.core.postgresql.databases.dawarich = {
          create.enable = false;
          restore.stopOnRestore = [
            "dawarich-web.service"
            "dawarich-sidekiq-all.service"
            "redis-dawarich.service"
          ];
        };
      };
  };
}
