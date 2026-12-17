{ nixfiles, ... }:
let
  publicHost = "idm.${nixfiles.domains.public}";
  listenPort = 1411;
in
{
  nixfiles.features.pocket-id = {
    ports = [ listenPort ];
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
        pkgs,
        ...
      }:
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

        services.pocket-id = {
          enable = true;
          package = pkgs.local.pocket-id;
          settings = {
            APP_URL = "https://${publicHost}";
            TRUST_PROXY = true;
            # netbird-proxy dials nixbox:1411 directly over wt0
            HOST = "0.0.0.0";
            PORT = listenPort;
          };
          credentials = {
            ENCRYPTION_KEY = config.clan.core.vars.generators.pocket-id.files.encryption-key.path;
            STATIC_API_KEY = config.clan.core.vars.generators.pocket-id.files.api-key.path;
          };
        };

        # upstream nixpkgs pocket-id credential wrapper triggers shellcheck SC2155
        systemd.services.pocket-id.enableStrictShellChecks = false;

        clan.core.state.pocket-id.folders = [ "/var/lib/pocket-id" ];
      };
  };
}
