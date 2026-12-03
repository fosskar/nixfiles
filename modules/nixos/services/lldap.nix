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
    in
    {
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
}
