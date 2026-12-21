{ nixfiles, ... }:
let
  serviceName = "droppedneedle";
  localHost = "music.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 8688;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.arr-stack.droppedneedle = {
    exports.homepage = [
      {
        "apps" = [
          {
            "DroppedNeedle" = {
              href = "https://${localHost}";
              icon = "https://${localHost}/logo_icon.png";
              description = "music";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "DroppedNeedle";
        url = "https://${localHost}/health";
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
        # droppedneedle rejects symlinks; DynamicUser makes /var/lib/<svc> a symlink
        stateDir = "/var/lib/private/${serviceName}";
        musicDir = "/tank/media/music";
        oidcRedirectUri = "https://${localHost}/api/v3/auth/oidc/callback";
      in
      {
        config = {
          clan.core.vars.generators.droppedneedle = {
            files = {
              # also pasted into web UI (stored in db); deployed for pocket-id-provision
              "oidc-client-secret".restartUnits = [ "pocket-id-provision.service" ];
              "oidc-client-secret-hash" = {
                owner = "authelia-main";
                group = "authelia-main";
                restartUnits = [ "authelia-main.service" ];
              };
            };
            runtimeInputs = [
              pkgs.pwgen
              pkgs.authelia
            ];
            script = ''
              pwgen -s 64 1 | tr -d '\n' > "$out/oidc-client-secret"
              authelia crypto hash generate pbkdf2 --password "$(cat "$out/oidc-client-secret")" | tail -1 | cut -d' ' -f2 > "$out/oidc-client-secret-hash"
            '';
          };

          services.authelia.instances.main.settings.identity_providers.oidc.clients = [
            {
              client_id = serviceName;
              client_name = "DroppedNeedle";
              client_secret = "{{ secret \"${
                config.clan.core.vars.generators.droppedneedle.files."oidc-client-secret-hash".path
              }\" }}";
              consent_mode = "implicit";
              authorization_policy = "users";
              require_pkce = true;
              pkce_challenge_method = "S256";
              redirect_uris = [ oidcRedirectUri ];
              scopes = [
                "openid"
                "profile"
                "email"
              ];
              token_endpoint_auth_method = "client_secret_post";
            }
          ];

          local.pocket-id.clients.${serviceName} = {
            name = "DroppedNeedle";
            launchURL = "https://${localHost}";
            logoUrl = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/png/droppedneedle.png";
            allowedGroups = [
              "user"
              "admin"
            ];
            callbackURLs = [ oidcRedirectUri ];
            secretFile = config.clan.core.vars.generators.droppedneedle.files."oidc-client-secret".path;
          };

          systemd.services.droppedneedle = {
            description = "DroppedNeedle";
            wantedBy = [ "multi-user.target" ];
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            unitConfig.RequiresMountsFor = [ "/tank/media" ];
            # python plugins run through python3 from PATH
            path = [ pkgs.python3 ];
            environment = {
              ROOT_APP_DIR = stateDir;
              BIND_HOST = listenAddress;
              PORT = toString listenPort;
              # unset marks server as dev build and nags for updates
              COMMIT_TAG = "v${pkgs.local.droppedneedle.version}";
              TZ = "Europe/Berlin";
            };
            serviceConfig = {
              ExecStart = lib.getExe pkgs.local.droppedneedle;
              DynamicUser = true;
              SupplementaryGroups = [ "media" ];
              ReadWritePaths = [
                musicDir
                "/tank/media/downloads/complete"
              ];
              StateDirectory = serviceName;
              WorkingDirectory = stateDir;
              UMask = "0002";
              Restart = "on-failure";
            };
          };

          # block plex login: unconfigured plex auth accepts any plex.tv account
          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            @plexlogin path /api/v3/auth/plex /api/v3/auth/plex/*
            respond @plexlogin 403
            reverse_proxy ${listenUrl}
          '';

          clan.core.state.droppedneedle = {
            folders = [ "/var/backup/droppedneedle" ];
            preBackupScript = ''
              export PATH=${
                lib.makeBinPath [
                  pkgs.sqlite
                  pkgs.coreutils
                ]
              }
              mkdir -p /var/backup/droppedneedle
              sqlite3 -nofollow ${stateDir}/cache/library.db ".backup '/var/backup/droppedneedle/library.db'"
              rm -rf /var/backup/droppedneedle/config
              cp -rP ${stateDir}/config /var/backup/droppedneedle/
            '';
          };
        };
      };
  };
}
