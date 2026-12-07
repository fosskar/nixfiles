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
      serviceName = "scryer";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 8092;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
      stateDir = "/var/lib/private/${serviceName}";
    in
    {
      config = {
        # --- service ---

        systemd.services.scryer = {
          description = "Scryer media manager";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          unitConfig.RequiresMountsFor = [ mediaRoot ];
          environment = {
            HOME = stateDir;
            SCRYER_BIND = "${listenAddress}:${toString listenPort}";
            SCRYER_DB_PATH = "${stateDir}/scryer.db";
            SCRYER_MOVIES_PATH = "${mediaRoot}/movies";
            SCRYER_SERIES_PATH = "${mediaRoot}/tv";
            SCRYER_RATE_LIMIT_TRUSTED_PROXY_IPS = "127.0.0.1,::1";
            SCRYER_AUTH_ENABLED = "false";
            TZ = "Europe/Berlin";
          };
          serviceConfig = {
            ExecStart = lib.getExe pkgs.local.scryer;
            DynamicUser = true;
            SupplementaryGroups = [ "media" ];
            # DynamicUser implies ProtectSystem=strict
            ReadWritePaths = [
              "${mediaRoot}/movies"
              "${mediaRoot}/tv"
              "${mediaRoot}/downloads"
            ];
            StateDirectory = serviceName;
            WorkingDirectory = stateDir;
            UMask = "0002";
            Restart = "on-failure";
          };
        };

        # separate sabnzbd categories so parallel testing never collides with
        # sonarr/radarr queues
        services.sabnzbd.settings.categories = lib.mkIf config.services.sabnzbd.enable (
          lib.genAttrs
            [
              "scryer-movies"
              "scryer-tv"
            ]
            (name: {
              inherit name;
            })
        );

        # --- tinyauth ---

        services.tinyauth.settings = lib.mkIf config.services.tinyauth.enable {
          APPS_SCRYER_CONFIG_DOMAIN = localHost;
          APPS_SCRYER_OAUTH_GROUPS = "admin";
          APPS_SCRYER_PATH_ALLOW = "^/(graphql|health|mcp|api).*";
        };

        # --- homepage ---

        services.homepage-dashboard.services = [
          {
            "arr-stack" = [
              {
                "Scryer" = {
                  href = "https://${localHost}";
                  icon = "https://${localHost}/favicon.ico";
                  description = "movies, series, anime";
                  siteMonitor = "${listenUrl}/health";
                };
              }
            ];
          }
        ];

        # --- gatus ---

        services.gatus.settings.endpoints = [
          {
            name = "Scryer";
            # backend check on purpose: the edge is forward-auth, tinyauth answers 302 without reaching the service
            url = "${listenUrl}/health";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        # --- caddy ---

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
          reverse_proxy ${listenUrl}
        '';

        # --- backup ---

        clan.core.state.scryer = {
          folders = [ "/var/backup/scryer" ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.sqlite
                pkgs.coreutils
              ]
            }
            mkdir -p /var/backup/scryer
            if [ -f ${stateDir}/scryer.db ]; then
              sqlite3 -nofollow ${stateDir}/scryer.db ".timeout 120000" ".backup '/var/backup/scryer/scryer.db'"
            fi
          '';
        };
      };
    };
}
