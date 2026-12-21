{ nixfiles, ... }:
let
  serviceName = "shelfmark";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 8084;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
  icon = "sh-shelfmark";
in
{
  nixfiles.features.arr-stack.shelfmark = {
    exports.homepage = [
      {
        "apps" = [
          {
            "Shelfmark" = {
              href = "https://${localHost}";
              inherit icon;
              description = "book and audiobook requests";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Shelfmark";
        url = "${listenUrl}/api/health";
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
        cfg = config.services.shelfmark;
        generator = config.clan.core.vars.generators.shelfmark;
      in
      {
        config = {
          clan.core.vars.generators.shelfmark = {
            files."oauth-client-secret-hash" = {
              owner = "authelia-main";
              group = "authelia-main";
              restartUnits = [ "authelia-main.service" ];
            };
            files."oauth-client-secret".restartUnits = [
              "shelfmark.service"
              "pocket-id-provision.service"
            ];
            runtimeInputs = [
              pkgs.pwgen
              pkgs.authelia
            ];
            script = ''
              SECRET=$(pwgen -s 64 1)
              authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/oauth-client-secret-hash"
              echo -n "$SECRET" > "$out/oauth-client-secret"
            '';
          };

          clan.core.vars.generators.shelfmark-hardcover = {
            prompts.api-key = {
              description = "hardcover api token (hc_pat_...)";
              type = "hidden";
              persist = true;
            };
            files.api-key.restartUnits = [ "shelfmark.service" ];
          };

          clan.core.vars.generators.shelfmark-newznab = {
            prompts.api-key = {
              description = "scryer newznab client api key (https://scryer.${nixfiles.domains.local}, Indexers -> Client management)";
              type = "hidden";
              persist = true;
            };
            files.api-key.restartUnits = [ "shelfmark.service" ];
          };

          clan.core.vars.generators.audiobookshelf-api.files.api-key.restartUnits = [ "shelfmark.service" ];

          services.authelia.instances.main.settings.identity_providers.oidc.clients = [
            {
              client_id = serviceName;
              client_name = "Shelfmark";
              client_secret = "{{ secret \"${generator.files."oauth-client-secret-hash".path}\" }}";
              consent_mode = "implicit";
              authorization_policy = "users";
              require_pkce = true;
              pkce_challenge_method = "S256";
              redirect_uris = [ "https://${localHost}/api/auth/oidc/callback" ];
              scopes = [
                "openid"
                "profile"
                "email"
                "groups"
              ];
              claims_policy = "groups_in_id_token";
            }
          ];

          local.pocket-id.clients.${serviceName} = {
            name = "Shelfmark";
            launchURL = "https://${localHost}";
            inherit icon;
            allowedGroups = [
              "user"
              "admin"
            ];
            callbackURLs = [ "https://${localHost}/api/auth/oidc/callback" ];
            secretFile = generator.files."oauth-client-secret".path;
          };

          services.shelfmark = {
            enable = true;
            openFirewall = false;
            environment = {
              FLASK_HOST = listenAddress;
              FLASK_PORT = listenPort;
              TMP_DIR = "${mediaRoot}/downloads/shelfmark";

              METADATA_PROVIDER = "hardcover";
              HARDCOVER_ENABLED = "true";

              AUDIOBOOK_LIBRARY_URL = "https://media.${nixfiles.domains.local}";
              # audiobookshelf scans the same folders; silo's api only issues 24h tokens
              LIBRARY_CHECK_AUDIOBOOKSHELF_ENABLED = "true";
              AUDIOBOOKSHELF_URL = "http://127.0.0.1:${toString config.services.audiobookshelf.port}/audiobookshelf";

              # omit pdf: fixed pages read badly on kindle
              SUPPORTED_FORMATS = "epub";

              # silo and audiobookshelf expect one folder per book
              INGEST_DIR = "${mediaRoot}/books/ebooks";
              FILE_ORGANIZATION = "organize";
              TEMPLATE_ORGANIZE = "{Author}/{Title}/{Title}";
              DESTINATION_AUDIOBOOK = "${mediaRoot}/books/audiobooks";
              FILE_ORGANIZATION_AUDIOBOOK = "organize";

              PROWLARR_ENABLED = "false";
              NEWZNAB_ENABLED = "true";
              NEWZNAB_URL = "http://127.0.0.1:8092/newznab/api";
              PROWLARR_USENET_CLIENT = "nzbget";
              # weaver's nzbget-compatible api
              NZBGET_URL = "http://127.0.0.1:8093";
              NZBGET_USERNAME = "weaver";
              NZBGET_CATEGORY = "books";

              AUTH_METHOD = "oidc";
              OIDC_DISCOVERY_URL = "https://auth.${nixfiles.domains.public}/.well-known/openid-configuration";
              OIDC_CLIENT_ID = serviceName;
              OIDC_SCOPES = "openid,email,profile,groups";
              OIDC_ADMIN_GROUP = "admin";
              OIDC_USE_ADMIN_GROUP = "true";
              OIDC_AUTO_PROVISION = "true";
              OIDC_AUTO_REDIRECT = "true";
              DISABLE_LOCAL_AUTH = "true";
            };
          };

          systemd.tmpfiles.rules = [ "d ${cfg.environment.TMP_DIR} 2775 root media -" ];

          systemd.services.shelfmark = {
            after = [
              "scryer.service"
              "weaver.service"
            ];
            wants = [
              "scryer.service"
              "weaver.service"
            ];
            unitConfig.RequiresMountsFor = [ mediaRoot ];
            serviceConfig = {
              ExecStart = lib.mkForce (
                pkgs.writeShellScript "shelfmark-start" ''
                  set -eu
                  NEWZNAB_API_KEY=$(< "$CREDENTIALS_DIRECTORY/newznab-api-key")
                  NZBGET_PASSWORD=$(< "$CREDENTIALS_DIRECTORY/weaver-api-key")
                  OIDC_CLIENT_SECRET=$(< "$CREDENTIALS_DIRECTORY/oauth-client-secret")
                  HARDCOVER_API_KEY=$(< "$CREDENTIALS_DIRECTORY/hardcover-api-key")
                  AUDIOBOOKSHELF_TOKEN=$(< "$CREDENTIALS_DIRECTORY/audiobookshelf-api-key")
                  export NEWZNAB_API_KEY NZBGET_PASSWORD OIDC_CLIENT_SECRET HARDCOVER_API_KEY AUDIOBOOKSHELF_TOKEN
                  export EMAIL_SMTP_HOST="$SMTP_HOST" EMAIL_SMTP_PORT="$SMTP_PORT" \
                    EMAIL_SMTP_USERNAME="$SMTP_USERNAME" EMAIL_SMTP_PASSWORD="$SMTP_PASSWORD" \
                    EMAIL_FROM="$SMTP_FROM"
                  # $HOME/.gunicorn is read-only here
                  exec ${lib.getExe cfg.package} -b ${cfg.environment.FLASK_HOST}:${cfg.environment.FLASK_PORT} --no-control-socket
                ''
              );
              SupplementaryGroups = [
                "media"
              ];
              ReadWritePaths = [
                "${mediaRoot}/books"
                "${mediaRoot}/downloads"
              ];
              EnvironmentFile = config.clan.core.vars.generators.smtp.files."smtp-env".path;
              LoadCredential = [
                "oauth-client-secret:${generator.files."oauth-client-secret".path}"
                "audiobookshelf-api-key:${config.clan.core.vars.generators.audiobookshelf-api.files.api-key.path}"
                "hardcover-api-key:${config.clan.core.vars.generators.shelfmark-hardcover.files.api-key.path}"
                "newznab-api-key:${config.clan.core.vars.generators.shelfmark-newznab.files.api-key.path}"
                "weaver-api-key:${config.clan.core.vars.generators.weaver-api.files.api-key.path}"
              ];
              UMask = lib.mkForce "0002";
            };
          };

          clan.core.vars.generators.smtp.files."smtp-env".restartUnits = [
            "shelfmark.service"
          ];

          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            reverse_proxy ${listenUrl}
          '';

          clan.core.state.shelfmark = {
            folders = [ "/var/backup/shelfmark" ];
            preBackupScript = ''
              export PATH=${
                lib.makeBinPath [
                  pkgs.sqlite
                  pkgs.coreutils
                ]
              }
              mkdir -p /var/backup/shelfmark
              sqlite3 -nofollow /var/lib/private/shelfmark/users.db ".backup '/var/backup/shelfmark/users.db'"
              cp -P /var/lib/private/shelfmark/settings.json /var/backup/shelfmark/settings.json
            '';
          };
        };
      };
  };
}
