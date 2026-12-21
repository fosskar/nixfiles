{ nixfiles, ... }:
let
  publicHost = "idm.${nixfiles.domains.public}";
  listenPort = 1411;
in
{
  nixfiles.features.pocket-id = {
    exports.homepage = [
      {
        "management" = [
          {
            "Pocket ID" = {
              href = "https://${publicHost}";
              icon = "sh-pocket-id";
              description = "identity, accounts";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Pocket ID";
        url = "http://127.0.0.1:${toString listenPort}/healthz";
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
        smtpEnabled = config.clan.core.vars.generators ? smtp;
      in
      {
        clan.core.vars.generators.pocket-id = {
          files.encryption-key.restartUnits = [ "pocket-id.service" ];
          files.api-key.restartUnits = [ "pocket-id.service" ];
          runtimeInputs = [
            pkgs.coreutils
            pkgs.openssl
          ];
          script = ''
            openssl rand -hex 32 | tr -d '\n' > "$out/encryption-key"
            openssl rand -hex 32 | tr -d '\n' > "$out/api-key"
          '';
        };

        clan.core.vars.generators.smtp.files = lib.mkIf smtpEnabled {
          username.restartUnits = [ "pocket-id.service" ];
          password.restartUnits = [ "pocket-id.service" ];
        };

        services.pocket-id = {
          enable = true;
          package = pkgs.local.pocket-id;
          settings = {
            APP_URL = "https://${publicHost}";
            TRUST_PROXY = true;
            # netbird-proxy dials nixbox:1411 directly over wt0
            HOST = "0.0.0.0";
            PORT = listenPort;
          }
          // lib.optionalAttrs smtpEnabled {
            SMTP_ENABLED = true;
            SMTP_HOST = nixfiles.features.smtp.meta.host;
            SMTP_PORT = nixfiles.features.smtp.meta.port;
            SMTP_FROM = nixfiles.features.smtp.meta.from;
            SMTP_TLS = "starttls";
          };
          credentials = {
            ENCRYPTION_KEY = config.clan.core.vars.generators.pocket-id.files.encryption-key.path;
            STATIC_API_KEY = config.clan.core.vars.generators.pocket-id.files.api-key.path;
          }
          // lib.optionalAttrs smtpEnabled {
            SMTP_USER = config.clan.core.vars.generators.smtp.files.username.path;
            SMTP_PASSWORD = config.clan.core.vars.generators.smtp.files.password.path;
          };
        };

        # upstream nixpkgs pocket-id credential wrapper triggers shellcheck SC2155
        systemd.services.pocket-id.enableStrictShellChecks = false;

        clan.core.state.pocket-id.folders = [ "/var/lib/pocket-id" ];
      };
  };
}
