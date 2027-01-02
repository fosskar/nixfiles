{ nixfiles, ... }:
let
  serviceName = "audiobookshelf";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 13378;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
  icon = "sh-audiobookshelf";
in
{
  nixfiles.features.arr-stack.audiobookshelf = {
    exports.homepage = [
      {
        "apps" = [
          {
            "Audiobookshelf" = {
              href = "https://${localHost}";
              inherit icon;
              description = "audiobooks, podcasts";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Audiobookshelf";
        url = "https://${localHost}/healthcheck";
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
        shareListenPort = 13379;
      in
      {
        config = {
          clan.core.vars.generators.audiobookshelf = {
            files."oauth-client-secret-hash" = {
              owner = "authelia-main";
              group = "authelia-main";
              restartUnits = [ "authelia-main.service" ];
            };
            files."oauth-client-secret".restartUnits = [
              "pocket-id-provision.service"
              "audiobookshelf-settings-sync.service"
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

          services.authelia.instances.main.settings.identity_providers.oidc.clients = [
            {
              client_id = serviceName;
              client_name = "Audiobookshelf";
              client_secret = "{{ secret \"${
                config.clan.core.vars.generators.audiobookshelf.files."oauth-client-secret-hash".path
              }\" }}";
              consent_mode = "implicit";
              authorization_policy = "media";
              require_pkce = true;
              pkce_challenge_method = "S256";
              redirect_uris = [
                "https://${localHost}/audiobookshelf/auth/openid/callback"
                "https://${localHost}/audiobookshelf/auth/openid/mobile-redirect"
                "audiobookshelf://oauth"
              ];
              scopes = [
                "openid"
                "profile"
                "email"
                "groups"
              ];
            }
          ];

          local.pocket-id.clients.${serviceName} = {
            name = "Audiobookshelf";
            launchURL = "https://${localHost}/audiobookshelf";
            inherit icon;
            allowedGroups = [
              "media"
              "user"
              "admin"
            ];
            callbackURLs = [
              "https://${localHost}/audiobookshelf/auth/openid/callback"
              "https://${localHost}/audiobookshelf/auth/openid/mobile-redirect"
              "audiobookshelf://oauth"
              "audiobooth://oauth"
            ];
            secretFile = config.clan.core.vars.generators.audiobookshelf.files."oauth-client-secret".path;
          };

          services.audiobookshelf = {
            enable = true;
            host = listenAddress;
            port = listenPort;
            openFirewall = false;
            group = "media";
          };

          systemd.services.audiobookshelf = {
            unitConfig.RequiresMountsFor = [ "/tank/media" ];
            serviceConfig.UMask = "0002";
          };

          clan.core.vars.generators.audiobookshelf-api = {
            prompts.api-key = {
              description = "audiobookshelf admin api key (settings > api keys)";
              type = "hidden";
              persist = true;
            };
            files.api-key.restartUnits = [ "audiobookshelf-settings-sync.service" ];
          };

          clan.core.vars.generators.smtp.files."smtp-env".restartUnits = [
            "audiobookshelf-settings-sync.service"
          ];

          systemd.services.audiobookshelf-settings-sync = {
            description = "sync smtp and oidc settings into audiobookshelf";
            after = [ "audiobookshelf.service" ];
            requires = [ "audiobookshelf.service" ];
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              Restart = "on-failure";
              RestartSec = 10;
              DynamicUser = true;
              EnvironmentFile = config.clan.core.vars.generators.smtp.files."smtp-env".path;
              LoadCredential = [
                "api-key:${config.clan.core.vars.generators.audiobookshelf-api.files.api-key.path}"
                "oauth-client-secret:${
                  config.clan.core.vars.generators.audiobookshelf.files."oauth-client-secret".path
                }"
              ];
              ProtectSystem = "strict";
              ProtectHome = true;
              PrivateDevices = true;
              NoNewPrivileges = true;
              RestrictAddressFamilies = [
                "AF_INET"
                "AF_INET6"
              ];
              CapabilityBoundingSet = "";
              ExecStart = pkgs.writeShellScript "audiobookshelf-settings-sync" ''
                set -eu
                export PATH=${
                  lib.makeBinPath [
                    pkgs.coreutils
                    pkgs.curl
                    pkgs.jq
                  ]
                }

                # keep secrets out of /proc/<pid>/cmdline
                umask 077
                printf 'Authorization: Bearer %s\n' "$(cat "$CREDENTIALS_DIRECTORY/api-key")" > /tmp/api-key.header
                base=${listenUrl}/audiobookshelf

                curl -sfS --retry 60 --retry-delay 2 --retry-max-time 120 --retry-all-errors "$base/status" >/dev/null

                # port 587 is starttls, so secure stays off
                jq -n \
                  --arg host "$SMTP_HOST" --argjson port "$SMTP_PORT" \
                  --arg user "$SMTP_USER" --arg from "$SMTP_FROM" \
                  '{host: $host, port: $port, secure: false, rejectUnauthorized: true, user: $user, pass: $ENV.SMTP_PASSWORD, fromAddress: $from}' \
                  | curl -sfS -X PATCH -H @/tmp/api-key.header -H 'Content-Type: application/json' \
                      --data-binary @- "$base/api/emails/settings" >/dev/null

                jq -n \
                  --arg issuer "https://auth.${nixfiles.domains.public}" \
                  --arg clientId "${serviceName}" \
                  --rawfile clientSecret "$CREDENTIALS_DIRECTORY/oauth-client-secret" \
                  '{
                    authActiveAuthMethods: ["local", "openid"],
                    authOpenIDIssuerURL: $issuer,
                    authOpenIDAuthorizationURL: ($issuer + "/authorize"),
                    authOpenIDTokenURL: ($issuer + "/api/oidc/token"),
                    authOpenIDUserInfoURL: ($issuer + "/api/oidc/userinfo"),
                    authOpenIDJwksURL: ($issuer + "/.well-known/jwks.json"),
                    authOpenIDLogoutURL: null,
                    authOpenIDClientID: $clientId,
                    authOpenIDClientSecret: ($clientSecret | rtrimstr("\n")),
                    authOpenIDTokenSigningAlgorithm: "RS256",
                    authOpenIDButtonText: "Login with Pocket ID",
                    authOpenIDAutoLaunch: false,
                    authOpenIDAutoRegister: true,
                    authOpenIDMatchExistingBy: "username",
                    authOpenIDMobileRedirectURIs: ["audiobookshelf://oauth", "audiobooth://oauth"],
                    authOpenIDGroupClaim: "groups",
                    authOpenIDSubfolderForRedirectURLs: "/audiobookshelf"
                  }' \
                  | curl -sfS -X PATCH -H @/tmp/api-key.header -H 'Content-Type: application/json' \
                      --data-binary @- "$base/api/auth-settings" >/dev/null
                echo "updated audiobookshelf email and oidc settings"
              '';
            };
          };

          # login rate limit keys on X-Client-IP before X-Forwarded-For
          services.caddy.virtualHosts = {
            ${localHost}.extraConfig = ''
              reverse_proxy ${listenUrl} {
                header_up X-Client-IP {remote_host}
              }
            '';
            # share-only listener for NetBird public exposure (see docs/netbird-exposure.md)
            "http://:${toString shareListenPort}".extraConfig = ''
              @share path /audiobookshelf/share/* /audiobookshelf/public/share/* /audiobookshelf/_nuxt/* /audiobookshelf/favicon.ico /audiobookshelf/icon* /audiobookshelf/ios_icon.png /audiobookshelf/book_placeholder.jpg /audiobookshelf/fonts/* /audiobookshelf/strings/*
              handle @share {
                reverse_proxy ${listenUrl}
              }
              respond 404
            '';
          };

          clan.core.state.audiobookshelf = {
            folders = [ "/var/backup/audiobookshelf" ];
            preBackupScript = ''
              export PATH=${
                lib.makeBinPath [
                  pkgs.sqlite
                  pkgs.coreutils
                ]
              }
              mkdir -p /var/backup/audiobookshelf
              sqlite3 -nofollow /var/lib/audiobookshelf/config/absdatabase.sqlite ".backup '/var/backup/audiobookshelf/absdatabase.sqlite'"
            '';
          };
        };
      };
  };
}
