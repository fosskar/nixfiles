{ nixfiles, ... }:
let
  port = 8799;
  localHost = "pi.${nixfiles.domains.local}";
  sharePort = 8798;
  shareHost = "pi.${nixfiles.domains.public}";
  shareUnit = "pi-roam-share";
in
{
  nixfiles.features.pi-roam = {
    meta = {
      inherit port;
      host = localHost;
    };

    exports.homepage = [
      {
        "apps" = [
          {
            "Pi Roam" = {
              href = "https://${localHost}";
              icon = "https://pi.dev/favicon.svg";
              description = "agent workspace";
              siteMonitor = "https://${localHost}";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Pi Roam";
        url = "https://${localHost}/";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    exports.caddy = host: [
      {
        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy http://${host.lan}:${toString port}
        '';
      }
    ];

    nixos =
      {
        config,
        host,
        lib,
        pkgs,
        ...
      }:
      {
        # Pi Roam always binds to 127.0.0.1; forward from the host's LAN IP so Caddy on nixbox can reach it.
        systemd.sockets.pi-roam-proxy = {
          wantedBy = [ "sockets.target" ];
          socketConfig = {
            ListenStream = "${host.lan}:${toString port}";
            FreeBind = true;
          };
        };

        systemd.services.pi-roam-proxy = {
          description = "LAN-to-loopback proxy for Pi Roam";
          serviceConfig = {
            ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd --exit-idle-time=5m 127.0.0.1:${toString port}";
            DynamicUser = true;
            PrivateTmp = true;
          };
        };

        # Only the Caddy host may reach the unencrypted LAN proxy.
        networking.firewall.extraInputRules = ''
          ip saddr ${nixfiles.hosts.nixbox.lan} tcp dport ${toString port} accept
        '';

        # Public sharing through netbird-proxy: exposes only the share plugin's gate, never Pi Roam itself.
        # Off by default; the plugin starts and stops it.
        systemd.services.${shareUnit} = {
          description = "Expose the Pi Roam share gate through NetBird";
          after = [ "netbird.service" ];
          requires = [ "netbird.service" ];
          # netbird expose exits when one renewal fails. Retry here, not with Restart=, which would
          # also restart after RuntimeMaxSec. Give up when the first run ends at once: netbird refused.
          # netbird lets root expose without an owner on the profile
          script = ''
            up=
            while true; do
              began=$SECONDS
              ${
                lib.escapeShellArgs [
                  (lib.getExe' config.services.netbird.clients.default.wrapper "netbird")
                  "expose"
                  "--with-custom-domain"
                  shareHost
                  (toString sharePort)
                ]
              } || true
              if [ $((SECONDS - began)) -ge 10 ]; then
                up=1
              fi
              if [ -z "$up" ]; then
                exit 1
              fi
              echo "netbird expose ended, trying again in 30 seconds"
              sleep 30
            done
          '';
          serviceConfig = {
            Type = "exec";
            # sharing left on by accident ends by itself
            RuntimeMaxSec = "24h";
            CapabilityBoundingSet = "";
            LockPersonality = true;
            NoNewPrivileges = true;
            PrivateDevices = true;
            PrivateTmp = true;
            ProtectControlGroups = true;
            ProtectHome = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectSystem = "strict";
            RestrictAddressFamilies = [ "AF_UNIX" ];
            RestrictSUIDSGID = true;
          };
        };

        # simon, whom Pi Roam runs as, may start and stop this one unit without sudo.
        security.polkit.extraConfig = ''
          polkit.addRule(function (action, subject) {
            if (
              action.id == "org.freedesktop.systemd1.manage-units" &&
              action.lookup("unit") == "${shareUnit}.service" &&
              ["start", "stop"].indexOf(action.lookup("verb")) >= 0 &&
              subject.user == "simon"
            ) {
              return polkit.Result.YES;
            }
          });
        '';

        # Read by the share plugin.
        environment.etc."pi-roam-share.json".text = builtins.toJSON {
          origin = "https://${shareHost}";
          port = sharePort;
          inherit (config.services.netbird.clients.default) interface;
          unit = "${shareUnit}.service";
        };

        # Disable the Radius plugin via the read-only admin policy layer so ~/.config/pi/server/default/pi.json stays writable.
        environment.etc."pi/pi.json".text = builtins.toJSON {
          plugins.deny = [ "pi.radius" ];
        };

        # Post-quantum hybrid SSH key for Pi Roam / nixworker agent access to clan machines.
        clan.core.vars.generators.pi-roam-ssh = {
          files.id_mldsa44_ed25519 = {
            owner = "simon";
            mode = "0400";
          };
          files."id_mldsa44_ed25519.pub".secret = false;
          runtimeInputs = [ pkgs.openssh ];
          script = ''
            ssh-keygen -q -t mldsa44-ed25519 -N "" -C "pi-roam@${config.networking.hostName}" -f "$out/id_mldsa44_ed25519"
          '';
        };

        clan.core.state.pi-roam = {
          folders = [
            "/var/backup/pi-roam"
            "/home/simon/.config/pi"
          ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.sqlite
                pkgs.coreutils
              ]
            }
            umask 077
            dataDir="/home/simon/.local/share/pi/pis/default"
            backupDir="/var/backup/pi-roam"
            rm -rf "$backupDir"
            install -d -m 0700 "$backupDir/server" "$backupDir/workers"
            if [ -f "$dataDir/server/store.sqlite" ]; then
              sqlite3 -nofollow "$dataDir/server/store.sqlite" ".timeout 60000" ".backup '$backupDir/server/store.sqlite'"
            fi
            if [ -f "$dataDir/backup-device.json" ]; then
              cp -p "$dataDir/backup-device.json" "$backupDir/backup-device.json"
            fi
            if [ -d "$dataDir/ssh" ]; then
              cp -a "$dataDir/ssh" "$backupDir/ssh"
            fi
            for db in "$dataDir"/workers/*/store.sqlite; do
              [ -f "$db" ] || continue
              wid=$(basename "$(dirname "$db")")
              install -d -m 0700 "$backupDir/workers/$wid"
              sqlite3 -nofollow "$db" ".timeout 60000" ".backup '$backupDir/workers/$wid/store.sqlite'"
            done
          '';
        };
      };

    homeManager =
      {
        lib,
        osConfig ? null,
        pkgs,
        ...
      }:
      let
        piRoam = pkgs.local.pi-roam;
        piRoamSshKey =
          if osConfig != null && osConfig ? clan then
            osConfig.clan.core.vars.generators.pi-roam-ssh.files.id_mldsa44_ed25519.path or null
          else
            null;
      in
      {
        home.packages = [ piRoam ];

        programs.ssh.settings."*" = lib.mkIf (piRoamSshKey != null) {
          IdentityFile = piRoamSshKey;
        };

        # Run under Pi Roam's supervisor (`start`) so in-UI Restart and agent restart tools work.
        systemd.user.services.pi-roam = {
          Unit = {
            Description = "Pi Roam agent server";
            Documentation = [ "https://docs.earendil.com/pi/latest/roam" ];
            After = [ "network-online.target" ];
            Wants = [ "network-online.target" ];
          };
          Service = {
            Type = "forking";
            GuessMainPID = false;
            ExecStart = "${lib.getExe piRoam} start --port ${toString port}";
            ExecStop = "${lib.getExe piRoam} stop";
            Restart = "on-failure";
            RestartSec = 2;
            TimeoutStopSec = 20;
          };
          Install = {
            WantedBy = [ "default.target" ];
          };
        };
      };
  };
}
