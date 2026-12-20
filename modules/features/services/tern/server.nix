let
  port = 8376;
in
{
  nixfiles.features.tern.server = {
    meta = { inherit port; };

    nixos = {
      networking.firewall.allowedUDPPorts = [ port ];
    };

    homeManager =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        tern = pkgs.local.tern;
        forceSettings = pkgs.writeShellScript "tern-settings" ''
          set -eu
          settings="${config.xdg.configHome}/tern/settings.json"
          mkdir -p "$(dirname "$settings")"
          [ -e "$settings" ] || echo '{}' > "$settings"
          ${lib.getExe pkgs.jq} '.auto_update = false | .update_tools = false | .crash_reports = false' \
            "$settings" > "$settings.tmp"
          mv "$settings.tmp" "$settings"
        '';
      in
      {
        home.packages = [ tern ];

        home.activation.ternSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run ${forceSettings}
        '';

        systemd.user.services.tern-remote = {
          Unit = {
            Description = "Tern remote sessions";
            Documentation = [ "https://docs.stencil.so/tern/guide/remote.html" ];
            After = [ "network-online.target" ];
            Wants = [ "network-online.target" ];
            ConditionPathExists = "/etc/ssh/authorized_keys.d/${config.home.username}";
            StartLimitIntervalSec = 60;
            StartLimitBurst = 10;
          };
          Service = {
            Type = "exec";
            ExecStart = "${lib.getExe tern} remote serve --user --authorized-keys /etc/ssh/authorized_keys.d/${config.home.username}";
            Restart = "on-failure";
            RestartSec = 2;
            RestartPreventExitStatus = 2;
            # Keep the session daemon and running shells alive across remote listener restarts.
            KillMode = "process";
            TimeoutStopSec = 10;
          };
          Install = {
            WantedBy = [ "default.target" ];
          };
        };
      };
  };
}
