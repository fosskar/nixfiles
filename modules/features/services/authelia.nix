{ config, ... }:
let
  serviceName = "auth";
  publicHost = "${serviceName}.${config.flake.domains.public}";
  listenAddress = "0.0.0.0";
  listenPort = 9091;
  listenUrl = "http://127.0.0.1:${toString listenPort}";
in
{
  nixfiles.features.authelia = {
    exports.homepage = [
      {
        "management" = [
          {
            "Authelia" = {
              href = "https://${publicHost}";
              icon = "sh-authelia";
              description = "sso, login, 2fa";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Authelia";
        url = "https://${publicHost}";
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
        secretsPermission = {
          owner = "authelia-main";
          group = "authelia-main";
          restartUnits = [ "authelia-main.service" ];
        };
        smtpEnabled = config.clan.core.vars.generators ? smtp;
      in
      {
        imports = flake-self.nixfiles.exports.authelia or [ ];

        config = {
          clan.core.vars.generators.authelia = {
            files = {
              "jwt-secret" = secretsPermission;
              "session-secret" = secretsPermission;
              "hmac-secret" = secretsPermission;
              "jwks-private-key" = secretsPermission;
              "lldap-password" = secretsPermission;
              "storage-encryption-key" = secretsPermission;
            };

            runtimeInputs = [
              pkgs.authelia
              pkgs.pwgen
            ];
            script = ''
              pwgen -s 64 1 | tr -d '\n' > "$out/jwt-secret"
              pwgen -s 64 1 | tr -d '\n' > "$out/session-secret"
              pwgen -s 64 1 | tr -d '\n' > "$out/hmac-secret"
              pwgen -s 64 1 | tr -d '\n' > "$out/storage-encryption-key"
              pwgen -s 32 1 | tr -d '\n' > "$out/lldap-password"

              authelia crypto certificate rsa generate \
                --common-name "${publicHost}" \
                --bits 4096 \
                --file.private-key jwks-private-key \
                --file.certificate jwks-certificate \
                --directory "$TMPDIR"
              mv "$TMPDIR/jwks-private-key" "$out/jwks-private-key"
            '';
          };

          clan.core.vars.generators.smtp.files."smtp-env".restartUnits = lib.mkIf smtpEnabled [
            "authelia-main.service"
          ];

          services.authelia.instances.main = {
            enable = true;
            secrets = {
              jwtSecretFile = config.clan.core.vars.generators.authelia.files."jwt-secret".path;
              sessionSecretFile = config.clan.core.vars.generators.authelia.files."session-secret".path;
              storageEncryptionKeyFile =
                config.clan.core.vars.generators.authelia.files."storage-encryption-key".path;
              oidcHmacSecretFile = config.clan.core.vars.generators.authelia.files."hmac-secret".path;
              oidcIssuerPrivateKeyFile = config.clan.core.vars.generators.authelia.files."jwks-private-key".path;
            };

            environmentVariables = {
              AUTHELIA_AUTHENTICATION_BACKEND_LDAP_PASSWORD_FILE =
                config.clan.core.vars.generators.authelia.files."lldap-password".path;
            };

            settings = {
              theme = "dark";
              default_2fa_method = "totp";
              # the nixpkgs default is debug, which logs every check
              log.level = "info";

              webauthn = {
                enable_passkey_login = true;
                experimental_enable_passkey_uv_two_factors = true;
                experimental_enable_passkey_upgrade = true;
                display_name = "Authelia";
                selection_criteria.discoverability = "required";
              };

              totp = {
                issuer = flake-self.domains.public;
                # sha1 for new enrollments; keep SHA512 allowed for existing ones
                algorithm = "sha1";
                allowed_algorithms = [
                  "SHA1"
                  "SHA512"
                ];
              };

              server.address = "tcp://${listenAddress}:${toString listenPort}";

              authentication_backend.ldap = {
                implementation = "lldap";
                address = "ldap://127.0.0.1:3890";
                base_dn = "dc=nixbox,dc=local";
                user = "uid=authelia,ou=people,dc=nixbox,dc=local";
              };

              session = {
                same_site = "lax";
                expiration = "1M";
                # kept equal to expiration: omitting inactivity falls back to authelia's 5m default
                inactivity = "1M";
                remember_me = "3M";
                redis = {
                  host = config.services.redis.servers.authelia.unixSocket;
                  port = 0;
                };
                cookies = [
                  {
                    # scoped to portal host; *.nx3.eu forward-auth goes via tinyauth oidc
                    domain = publicHost;
                    # avoid colliding with legacy domain-wide authelia_session cookies
                    name = "authelia_session_portal";
                    authelia_url = "https://${publicHost}";
                  }
                ];
              };

              regulation = {
                modes = [
                  "user"
                  "ip"
                ];
                max_retries = 5;
                find_time = "10m";
                ban_time = "15m";
              };

              # authelia requires at least one rule when default_policy is deny
              access_control = {
                default_policy = "deny";
                rules = [
                  {
                    domain = [ publicHost ];
                    subject = [ "group:admin" ];
                    policy = "two_factor";
                  }
                ];
              };

              identity_providers.oidc = {
                cors = {
                  allowed_origins_from_client_redirect_uris = true;
                  endpoints = [
                    "authorization"
                    "token"
                    "userinfo"
                    "revocation"
                  ];
                };

                claims_policies.groups_in_id_token.id_token = [ "groups" ];

                authorization_policies = {
                  media = {
                    default_policy = "deny";
                    rules = [
                      {
                        policy = "two_factor";
                        subject = [
                          "group:media"
                          "group:user"
                          "group:admin"
                        ];
                      }
                    ];
                  };

                  users = {
                    default_policy = "deny";
                    rules = [
                      {
                        policy = "two_factor";
                        subject = [
                          "group:user"
                          "group:admin"
                        ];
                      }
                    ];
                  };

                  admins = {
                    default_policy = "deny";
                    rules = [
                      {
                        policy = "two_factor";
                        subject = [ "group:admin" ];
                      }
                    ];
                  };
                };
              };

              identity_validation.elevated_session.require_second_factor = true;

              storage.local.path = "/var/lib/authelia-main/db.sqlite3";

              notifier = lib.mkMerge [
                { disable_startup_check = true; }
                (lib.mkIf smtpEnabled {
                  smtp = {
                    address = ''submission://{{ env "SMTP_HOST" }}:{{ env "SMTP_PORT" }}'';
                    username = ''{{ env "SMTP_USER" }}'';
                    password = ''{{ env "SMTP_PASSWORD" }}'';
                    sender = ''Authelia <{{ env "SMTP_FROM" }}>'';
                    identifier = config.networking.hostName;
                    subject = "[Authelia] {title}";
                  };
                })
                (lib.mkIf (!smtpEnabled) {
                  filesystem.filename = "/var/lib/authelia-main/notifications.txt";
                })
              ];
            };
          };

          systemd.services.authelia-main = {
            after = [
              "redis-authelia.service"
            ]
            ++ lib.optional config.services.lldap.enable "lldap.service";
            wants = [
              "redis-authelia.service"
            ]
            ++ lib.optional config.services.lldap.enable "lldap.service";
            serviceConfig.EnvironmentFile =
              lib.mkIf smtpEnabled
                config.clan.core.vars.generators.smtp.files."smtp-env".path;
          };

          services.redis.servers.authelia = {
            enable = true;
            user = "authelia-main";
          };

          clan.core.state.authelia = {
            folders = [ "/var/backup/authelia" ];
            preBackupScript = ''
              export PATH=${
                lib.makeBinPath [
                  pkgs.sqlite
                  pkgs.coreutils
                ]
              }
              mkdir -p /var/backup/authelia
              if [ -f /var/lib/authelia-main/db.sqlite3 ]; then
                sqlite3 -nofollow /var/lib/authelia-main/db.sqlite3 ".timeout 120000" ".backup '/var/backup/authelia/db.sqlite3'"
              fi
            '';
          };
        };
      };
  };
}
