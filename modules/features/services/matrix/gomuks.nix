{ nixfiles, ... }:
let
  serviceName = "gomuks";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  publicHost = "${serviceName}.${nixfiles.domains.public}";
  listenPort = 29325;
  stateDir = "/var/lib/gomuks";
  cacheDir = "/var/cache/gomuks";
  serviceUser = "gomuks";
in
{
  nixfiles.features.matrix.gomuks = {
    exports.homepage = [
      {
        "apps" = [
          {
            "Gomuks" = {
              href = "https://${localHost}";
              icon = "sh-matrix";
              description = "matrix chat";
              siteMonitor = "http://127.0.0.1:${toString listenPort}";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Gomuks";
        url = "https://${localHost}";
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
        pythonEnv = pkgs.python3.withPackages (ps: [ ps.pyyaml ]);
        configureScript = pkgs.writeScript "gomuks-configure" ''
          #!${pythonEnv}/bin/python3
          import os
          import yaml

          state_dir = "${stateDir}"
          config_dir = os.path.join(state_dir, "config")
          config_path = os.path.join(config_dir, "config.yaml")
          cred_path = os.path.join(os.environ["CREDENTIALS_DIRECTORY"], "password-hash")

          os.makedirs(config_dir, mode=0o700, exist_ok=True)

          cfg = {}
          if os.path.exists(config_path):
              with open(config_path, "r", encoding="utf-8") as f:
                  loaded = yaml.safe_load(f)
                  if isinstance(loaded, dict):
                      cfg = loaded

          with open(cred_path, "r", encoding="utf-8") as f:
              password_hash = f.read().strip()

          web = cfg.get("web")
          if not isinstance(web, dict):
              web = {}
          web["listen_address"] = "0.0.0.0:${toString listenPort}"
          web["username"] = "simon"
          web["password_hash"] = password_hash
          web["origin_patterns"] = [
              "${localHost}",
              "${publicHost}",
              "localhost:*",
          ]
          cfg["web"] = web

          cfg["logging"] = {
              "min_level": "info",
              "writers": [
                  {
                      "type": "stdout",
                      "format": "pretty",
                  }
              ],
          }

          tmp_path = config_path + ".tmp"
          with open(tmp_path, "w", encoding="utf-8") as f:
              yaml.safe_dump(cfg, f, sort_keys=False)
          os.chmod(tmp_path, 0o600)
          os.replace(tmp_path, config_path)
        '';
      in
      {
        clan.core.vars.generators.gomuks = {
          files = {
            "password".deploy = false;
            "password-hash".restartUnits = [ "gomuks.service" ];
          };
          runtimeInputs = [
            pkgs.pwgen
            pkgs.apacheHttpd
            pkgs.gnused
          ];
          script = ''
            PASSWORD=$(pwgen -s 48 1)
            printf '%s' "$PASSWORD" > "$out/password"
            htpasswd -bnBC 12 "" "$PASSWORD" | tr -d ':\n' | sed 's/^\$2y\$/$2a$/' > "$out/password-hash"
          '';
        };

        users.users.${serviceUser} = {
          isSystemUser = true;
          group = serviceUser;
          home = stateDir;
        };
        users.groups.${serviceUser} = { };

        systemd.services.gomuks = {
          description = "gomuks Matrix web client backend";
          wantedBy = [ "multi-user.target" ];
          after = [
            "network-online.target"
          ]
          ++ lib.optional config.services.matrix-continuwuity.enable "continuwuity.service";
          wants = [
            "network-online.target"
          ]
          ++ lib.optional config.services.matrix-continuwuity.enable "continuwuity.service";
          environment = {
            GOMUKS_ROOT = stateDir;
            GOMUKS_CACHE_HOME = cacheDir;
            GOMUKS_TMPDIR = "${cacheDir}/tmp";
          };
          serviceConfig = {
            User = serviceUser;
            Group = serviceUser;
            StateDirectory = "gomuks";
            StateDirectoryMode = "0700";
            CacheDirectory = "gomuks";
            CacheDirectoryMode = "0700";
            LoadCredential = [
              "password-hash:${config.clan.core.vars.generators.gomuks.files."password-hash".path}"
            ];
            ExecStartPre = "${configureScript}";
            ExecStart = lib.getExe pkgs.gomuks-web;
            Restart = "on-failure";
            RestartSec = "5s";
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectControlGroups = true;
            LockPersonality = true;
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            UMask = "0077";
          };
        };

        # No tinyauth: gomuks-desktop (remote mode) and the Android app auth directly via /_gomuks/auth
        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy 127.0.0.1:${toString listenPort}
        '';

        clan.core.state.gomuks = {
          folders = [ "/var/backup/gomuks" ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.sqlite
                pkgs.coreutils
              ]
            }
            mkdir -p /var/backup/gomuks
            if [ -f ${stateDir}/data/gomuks.db ]; then
              sqlite3 -nofollow ${stateDir}/data/gomuks.db ".timeout 120000" ".backup '/var/backup/gomuks/gomuks.db'"
            fi
            if [ -f ${stateDir}/config/config.yaml ]; then
              cp -f ${stateDir}/config/config.yaml /var/backup/gomuks/config.yaml
            fi
          '';
        };

        preservation.preserveAt."/persist".directories = [
          {
            directory = stateDir;
            user = serviceUser;
            group = serviceUser;
            mode = "0700";
          }
        ];
      };
  };
}
