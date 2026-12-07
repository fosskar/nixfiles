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
      serviceName = "weaver";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 8093;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
      stateDir = "/var/lib/private/${serviceName}";
      sabnzbdVars = config.clan.core.vars.generators.sabnzbd.files;
      usenetServers = [
        {
          name = "primary";
          id = 1;
          priority = 0;
        }
        {
          name = "secondary";
          id = 2;
          priority = 1;
        }
      ];
      categories = [
        "movies"
        "tv"
        "music"
        "audiobooks"
        "ebooks"
        "books"
        "podcasts"
      ];
      startScript = pkgs.writeShellScript "weaver-start" ''
        set -eu
        export PATH=${lib.makeBinPath [ pkgs.coreutils ]}
        # seed weaver.toml only on a blank state dir; weaver migrates it into
        # ${stateDir}/weaver.db and renames it to weaver.toml.migrated
        if [ ! -f "${stateDir}/weaver.db" ]; then
          umask 077
          cfg="${stateDir}/weaver.toml"
          cat > "$cfg" <<'EOF'
        data_dir = "${stateDir}"
        complete_dir = "${mediaRoot}/downloads/complete"
        intermediate_dir = "${mediaRoot}/downloads/incomplete"
        ${lib.concatStringsSep "\n" (
          lib.imap1 (id: name: ''

            [[categories]]
            id = ${toString id}
            name = "${name}"'') categories
        )}
        EOF
          ${lib.concatMapStringsSep "\n" (s: ''
            host=$(tr -d '\r\n' < "$CREDENTIALS_DIRECTORY/${s.name}-host")
            user=$(tr -d '\r\n' < "$CREDENTIALS_DIRECTORY/${s.name}-username")
            pass=$(tr -d '\r\n' < "$CREDENTIALS_DIRECTORY/${s.name}-password")
            cat >> "$cfg" <<EOF

            [[servers]]
            id = ${toString s.id}
            host = "$host"
            port = 563
            tls = true
            username = "$user"
            password = "$pass"
            connections = 25
            active = true
            priority = ${toString s.priority}
            EOF
          '') usenetServers}
        fi
        umask 0002
        exec ${lib.getExe pkgs.local.weaver} --config "${stateDir}" serve --port ${toString listenPort}
      '';
    in
    {
      config = {
        # --- secrets ---

        clan.core.vars.generators.weaver-api = {
          prompts.api-key = {
            description = "weaver api key (https://${localHost}, Settings -> API keys)";
            type = "hidden";
            persist = true;
          };
          files.api-key.restartUnits = [
            "scryer-sync.service"
          ]
          ++ lib.optional config.services.shelfmark.enable "shelfmark.service";
        };

        # --- service ---

        systemd.services.weaver = {
          description = "Weaver Usenet and torrent downloader";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          unitConfig.RequiresMountsFor = [ mediaRoot ];
          environment = {
            HOME = stateDir;
            WEAVER_HTTP_BIND_ADDRESS = listenAddress;
            WEAVER_HTTP_ALLOWED_HOSTS = "${localHost},localhost,127.0.0.1";
            WEAVER_TRUSTED_PROXIES = "127.0.0.1,::1";
            WEAVER_PASSWORD_REQUIRED = "false";
            WEAVER_COMPLETE_DIR = "${mediaRoot}/downloads/complete";
            WEAVER_INTERMEDIATE_DIR = "${mediaRoot}/downloads/incomplete";
            WEAVER_DISABLE_SELF_UPGRADE = "true";
            WEAVER_UPDATE_CHECK = "false";
            TZ = "Europe/Berlin";
          };
          serviceConfig = {
            ExecStart = startScript;
            DynamicUser = true;
            SupplementaryGroups = [ "media" ];
            # DynamicUser implies ProtectSystem=strict
            ReadWritePaths = [
              "${mediaRoot}/downloads"
            ];
            StateDirectory = serviceName;
            WorkingDirectory = stateDir;
            LoadCredential = lib.concatMap (
              s:
              map (field: "${s.name}-${field}:${sabnzbdVars."${s.name}-${field}".path}") [
                "host"
                "username"
                "password"
              ]
            ) usenetServers;
            UMask = "0002";
            TimeoutStopSec = 60;
            Restart = "on-failure";
          };
        };

        # --- tinyauth ---

        services.tinyauth.settings = lib.mkIf config.services.tinyauth.enable {
          APPS_WEAVER_CONFIG_DOMAIN = localHost;
          APPS_WEAVER_OAUTH_GROUPS = "admin";
          APPS_WEAVER_PATH_ALLOW = "^/(graphql|jsonrpc|api|health).*";
        };

        # --- homepage ---

        services.homepage-dashboard.services = [
          {
            "arr-stack" = [
              {
                "Weaver" = {
                  href = "https://${localHost}";
                  icon = "https://${localHost}/icon-192.png";
                  description = "usenet downloads";
                  siteMonitor = listenUrl;
                };
              }
            ];
          }
        ];

        # --- gatus ---

        services.gatus.settings.endpoints = [
          {
            name = "Weaver";
            # backend check on purpose: the edge is forward-auth, tinyauth answers 302 without reaching the service
            url = listenUrl;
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

        clan.core.state.weaver = {
          folders = [ "/var/backup/weaver" ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.sqlite
                pkgs.coreutils
              ]
            }
            mkdir -p /var/backup/weaver
            if [ -f ${stateDir}/weaver.db ]; then
              sqlite3 -nofollow ${stateDir}/weaver.db ".timeout 120000" ".backup '/var/backup/weaver/weaver.db'"
            fi
          '';
        };
      };
    };
}
