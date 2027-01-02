{ nixfiles, ... }:
let
  serviceName = "feed";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 8787;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
  icon = "sh-miniflux-light";
in
{
  nixfiles.features.miniflux = {
    exports.homepage = [
      {
        "apps" = [
          {
            "Miniflux" = {
              href = "https://${localHost}";
              inherit icon;
              description = "rss, feeds, news";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Miniflux";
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
        clan.core.vars.generators.miniflux = {
          files = {
            "oauth-client-secret".deploy = false;
            "credentials".restartUnits = [ "pocket-id-provision.service" ];
          };

          runtimeInputs = [ pkgs.pwgen ];
          script = ''
            SECRET=$(pwgen -s 64 1)
            echo -n "$SECRET" > "$out/oauth-client-secret"

            ADMIN_PW=$(pwgen -s 48 1)
            {
              echo "ADMIN_USERNAME=admin"
              echo "ADMIN_PASSWORD=$ADMIN_PW"
              echo "OAUTH2_CLIENT_SECRET=$SECRET"
            } > "$out/credentials"
          '';
        };

        local.pocket-id.clients.miniflux = {
          name = "Miniflux";
          launchURL = "https://${localHost}";
          inherit icon;
          allowedGroups = [
            "user"
            "admin"
          ];
          callbackURLs = [ "https://${localHost}/oauth2/oidc/callback" ];
          secretFile = config.clan.core.vars.generators.miniflux.files."credentials".path;
          secretEnvKey = "OAUTH2_CLIENT_SECRET";
        };

        services.miniflux = {
          enable = true;
          createDatabaseLocally = true;

          adminCredentialsFile = config.clan.core.vars.generators.miniflux.files."credentials".path;

          config = {
            LISTEN_ADDR = "${listenAddress}:${toString listenPort}";
            BASE_URL = "https://${localHost}";
            CLEANUP_FREQUENCY_HOURS = "48";

            OAUTH2_PROVIDER = "oidc";
            OAUTH2_CLIENT_ID = "miniflux";
            OAUTH2_REDIRECT_URL = "https://${localHost}/oauth2/oidc/callback";
            OAUTH2_OIDC_DISCOVERY_ENDPOINT = "https://auth.${nixfiles.domains.public}";
            OAUTH2_USER_CREATION = "1";
          };
        };

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy ${listenUrl}
        '';

        clan.core.postgresql.enable = true;
        clan.core.postgresql.databases.miniflux = {
          create.enable = false;
          restore.stopOnRestore = [ "miniflux.service" ];
        };
      };
  };
}
