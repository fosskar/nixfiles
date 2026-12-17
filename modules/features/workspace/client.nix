_: {
  # User units cannot order after suspend.target; reconnect immediately on wake.
  nixfiles.features.workspace-client.nixos =
    { pkgs, ... }:
    {
      systemd.services.workspace-relay-resume =
        let
          sleepTargets = [
            "suspend.target"
            "hibernate.target"
            "hybrid-sleep.target"
            "suspend-then-hibernate.target"
          ];
        in
        {
          description = "Restart simon's workspace-relay after resume";
          after = sleepTargets;
          wantedBy = sleepTargets;
          unitConfig.ConditionPathExists = "/run/user/1000/bus";
          serviceConfig.Type = "oneshot";
          script = "${pkgs.systemd}/bin/systemctl --user --machine=simon@ try-restart workspace-relay.service";
        };
    };

  nixfiles.features.workspace-client.homeManager =
    {
      lib,
      options,
      pkgs,
      nixfiles,
      ...
    }:
    let
      ctl = "/run/user/1000/workspace-relay.ctl";
      ssh = lib.getExe pkgs.openssh;
      workspaceHost = "nixworker.nb.${nixfiles.domains.public}";

      # Claim active client over workspace-relay (no yubikey prompt); --release drops it.
      workspace-claim = pkgs.writeShellScriptBin "workspace-claim" ''
        set -eu
        host=$(${pkgs.coreutils}/bin/uname -n)
        f=/run/user/1000/fwd/active
        if [ "''${1:-}" = --release ]; then
          cmd="[ \"\$(cat $f 2>/dev/null)\" != $host ] || rm $f"
        else
          cmd="echo $host > $f.tmp && mv $f.tmp $f"
        fi
        if ! ${ssh} -S ${ctl} -O check workspace-relay 2>/dev/null; then
          echo "workspace-claim: no workspace-relay connection" >&2
          exit 1
        fi
        exec ${pkgs.coreutils}/bin/timeout 10 ${ssh} -S ${ctl} -o ControlMaster=no -o BatchMode=yes \
          -o ClearAllForwardings=yes -o SessionType=default workspace-relay sh -c "'$cmd'"
      '';
    in
    {
      config = lib.mkMerge [
        {
          home.packages = [ workspace-claim ];

          # Per-client %L forwards are fanned out by host-socket-relay.nix to the active client.
          programs.ssh.settings = {
            "workspace" = {
              HostName = workspaceHost;
              User = "simon";
              ConnectTimeout = 5;
              ConnectionAttempts = 1;
              ForwardAgent = "yes";
              LocalForward = [ "54545 localhost:54545" ];
              ServerAliveInterval = 15;
              ServerAliveCountMax = 3;
            };
            "workspace-relay" = {
              HostName = workspaceHost;
              User = "simon";
              ConnectTimeout = 5;
              ConnectionAttempts = 1;
              ControlMaster = "auto";
              ControlPath = ctl;
              # Disable ControlPersist so systemd tracks ExecStart instead of a forked master.
              ControlPersist = "no";
              ExitOnForwardFailure = "yes";
              SessionType = "none";
              ServerAliveInterval = 5;
              ServerAliveCountMax = 3;
              RemoteForward = [
                "/run/user/1000/fwd/%L.gpg-extra /run/user/1000/gnupg/S.gpg-agent.extra"
                "/run/user/1000/fwd/%L.ssh-agent /run/user/1000/gnupg/S.gpg-agent.ssh"
                "/run/user/1000/fwd/%L.remote-portal /run/user/1000/remote-portal.sock"
              ];
            };
          };

          systemd.user.services.workspace-relay = {
            Unit = {
              Description = "forward local agents to the workspace";
              After = [ "network-online.target" ];
              Wants = [ "network-online.target" ];
            };
            Service = {
              # Clear stale control socket so ControlMaster=auto still multiplexes.
              ExecStartPre = "${pkgs.coreutils}/bin/rm -f ${ctl}";
              ExecStart = "${ssh} -NT workspace-relay";
              Restart = "always";
              RestartSec = 10;
              # Back off to 5m when unreachable; resume hook above resets backoff on wake.
              RestartSteps = 5;
              RestartMaxDelaySec = 300;
            };
            Install.WantedBy = [ "default.target" ];
          };
        }
        (lib.optionalAttrs (options.programs ? noctalia) {
          programs.noctalia.settings.hooks = {
            started = lib.getExe workspace-claim;
            session_unlocked = lib.getExe workspace-claim;
            session_locked = "${lib.getExe workspace-claim} --release";
          };
        })
      ];
    };
}
