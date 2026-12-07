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
      serviceName = "shelfmark";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 8084;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
      cfg = config.services.shelfmark;
      generator = config.clan.core.vars.generators.shelfmark;
    in
    {
      config = {
        # --- oidc ---

        clan.core.vars.generators.shelfmark = {
          files."oauth-client-secret-hash" = {
            owner = "authelia-main";
            group = "authelia-main";
            restartUnits = [ "authelia-main.service" ];
          };
          # read by root through LoadCredential
          files."oauth-client-secret".restartUnits = [ "shelfmark.service" ];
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

        # catalog for search; a token with read:catalog and read:me:content
        # from hardcover.app/account/api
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
            description = "scryer newznab client api key (https://scryer.${flake-self.domains.local}, Indexers -> Client management)";
            type = "hidden";
            persist = true;
          };
          files.api-key.restartUnits = [ "shelfmark.service" ];
        };

        clan.core.vars.generators.audiobookshelf-api.files.api-key.restartUnits = [ "shelfmark.service" ];

        # shelfmark reads groups from the id_token and fetches userinfo only
        # when the token lacks a username or email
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

        # --- service ---

        services.shelfmark = {
          enable = true;
          openFirewall = false;
          environment = {
            FLASK_HOST = listenAddress;
            FLASK_PORT = listenPort;
            TMP_DIR = "${mediaRoot}/downloads/shelfmark";

            # audiobook and combined searches fall back to this provider
            METADATA_PROVIDER = "hardcover";
            HARDCOVER_ENABLED = "true";

            # header link to silo, which serves the downloaded books
            AUDIOBOOK_LIBRARY_URL = "https://media.${flake-self.domains.local}";
            # marks audiobooks already in the library. audiobookshelf scans the
            # same folders; silo's compatible api only issues 24 h tokens
            LIBRARY_CHECK_AUDIOBOOKSHELF_ENABLED = "true";
            AUDIOBOOKSHELF_URL = "http://127.0.0.1:${toString config.services.audiobookshelf.port}/audiobookshelf";

            # ebooks only; audiobooks use SUPPORTED_AUDIOBOOK_FORMATS. pdf is
            # left out: fixed pages read badly on a kindle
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
            # weaver exposes an nzbget-compatible api on :8093
            NZBGET_URL = "http://127.0.0.1:8093";
            NZBGET_USERNAME = "weaver";
            # content-based category for both ebooks and audiobooks; shelfmark
            # sorts finished files into /tank/media/books/{ebooks,audiobooks}
            NZBGET_CATEGORY = "books";

            # authelia's admin group maps to shelfmark admins, everyone else
            # the users policy lets in becomes a normal user. without local
            # auth no local admin is needed; lockout recovery is AUTH_METHOD=none
            AUTH_METHOD = "oidc";
            OIDC_DISCOVERY_URL = "https://auth.${flake-self.domains.public}/.well-known/openid-configuration";
            OIDC_CLIENT_ID = serviceName;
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
            # the api keys exist only at runtime, so they are read at start
            ExecStart = lib.mkForce (
              pkgs.writeShellScript "shelfmark-start" ''
                set -eu
                NEWZNAB_API_KEY=$(< "$CREDENTIALS_DIRECTORY/newznab-api-key")
                NZBGET_PASSWORD=$(< "$CREDENTIALS_DIRECTORY/weaver-api-key")
                OIDC_CLIENT_SECRET=$(< "$CREDENTIALS_DIRECTORY/oauth-client-secret")
                HARDCOVER_API_KEY=$(< "$CREDENTIALS_DIRECTORY/hardcover-api-key")
                AUDIOBOOKSHELF_TOKEN=$(< "$CREDENTIALS_DIRECTORY/audiobookshelf-api-key")
                export NEWZNAB_API_KEY NZBGET_PASSWORD OIDC_CLIENT_SECRET HARDCOVER_API_KEY AUDIOBOOKSHELF_TOKEN
                # the smtp server for email output; each user picks email
                # output and their recipient, such as a kindle, in the ui
                export EMAIL_SMTP_HOST="$SMTP_HOST" EMAIL_SMTP_PORT="$SMTP_PORT" \
                  EMAIL_SMTP_USERNAME="$SMTP_USERNAME" EMAIL_SMTP_PASSWORD="$SMTP_PASSWORD" \
                  EMAIL_FROM="$SMTP_FROM"
                # gunicorn's control socket defaults to $HOME/.gunicorn, which is
                # read-only here, and nothing uses gunicornc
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

        # --- homepage ---

        services.homepage-dashboard.services = [
          {
            "apps" = [
              {
                "Shelfmark" = {
                  href = "https://${localHost}";
                  icon = "sh-shelfmark";
                  description = "book and audiobook requests";
                  siteMonitor = listenUrl;
                };
              }
            ];
          }
        ];

        # --- gatus ---

        services.gatus.settings.endpoints = [
          {
            name = "Shelfmark";
            url = "${listenUrl}/api/health";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        # --- caddy ---

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy ${listenUrl}
        '';

        # --- backup ---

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
}
