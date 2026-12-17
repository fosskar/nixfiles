{ nixfiles, ... }:
let
  serviceName = "ldap";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 17170;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.lldap = {
    ports = [ listenPort ];
    exports.homepage = [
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

    exports.gatus = [
      {
        name = "LLDAP";
        # check backend directly; edge tinyauth returns 302
        url = listenUrl;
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
        clan.core.vars.generators.lldap = {
          files = {
            "jwt-secret" = {
              restartUnits = [ "lldap.service" ];
            };
            "password" = {
              restartUnits = [ "lldap.service" ];
            };
            # keep envfile unrotated: changing LLDAP_KEY_SEED invalidates stored password hashes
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
            ldap_user_email = "admin@${nixfiles.domains.public}";

            http_host = listenAddress;
            http_port = listenPort;
            http_url = "https://${localHost}";

            force_ldap_user_pass_reset = "always";
          };

          # must use environment, not settings, or upstream start script generates a fresh jwt_secret_file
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

        # lldap has no login throttling; keep forward-auth in front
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
