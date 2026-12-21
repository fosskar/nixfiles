{ nixfiles, ... }:
let
  port = 8799;
  localHost = "pi.${nixfiles.domains.local}";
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
      { config, host, ... }:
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

        # Disable the Radius plugin via the read-only admin policy layer so ~/.config/pi/server/default/pi.json stays writable.
        environment.etc."pi/pi.json".text = builtins.toJSON {
          plugins.deny = [ "pi.radius" ];
        };
      };

    homeManager =
      { lib, pkgs, ... }:
      let
        piRoam = pkgs.local.pi-roam;
      in
      {
        home.packages = [ piRoam ];

        systemd.user.services.pi-roam = {
          Unit = {
            Description = "Pi Roam agent server";
            Documentation = [ "https://docs.earendil.com/pi/latest/roam" ];
            After = [ "network-online.target" ];
            Wants = [ "network-online.target" ];
          };
          Service = {
            Type = "exec";
            ExecStart = "${lib.getExe piRoam} server --port ${toString port}";
            Restart = "on-failure";
            RestartSec = 2;
            TimeoutStopSec = 15;
          };
          Install = {
            WantedBy = [ "default.target" ];
          };
        };
      };
  };
}
