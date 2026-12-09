_: {
  # tern 0.9.7 rejects ipv6 remote addresses; check host key with `tern remote host-key --user`
  flake.modules.nixos.ternServer =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      user = "simon";
      runtimeDir = "/run/user/${toString config.users.users.${user}.uid}";
      access = pkgs.writeText "tern-access.toml" ''
        [[allow]]
        method = "ssh-key"
        identity = "*"
        users = ["${user}"]
      '';
    in
    {
      networking.firewall.allowedUDPPorts = [ 8376 ];

      # keep user runtime dir alive for the session daemon socket
      users.users.${user}.linger = true;

      systemd.services.tern-remote = {
        description = "Tern remote sessions";
        wantedBy = [ "multi-user.target" ];
        requires = [ "user-runtime-dir@${toString config.users.users.${user}.uid}.service" ];
        after = [
          "network.target"
          "user-runtime-dir@${toString config.users.users.${user}.uid}.service"
        ];
        environment = {
          XDG_RUNTIME_DIR = runtimeDir;
          # inherited by session daemon shells (replaces nixos unit PATH)
          PATH = lib.mkForce "/run/wrappers/bin:/etc/profiles/per-user/${user}/bin:/run/current-system/sw/bin";
          # needed for non-shell panes (fish shellInit sets these for shells)
          SSH_AUTH_SOCK = "${runtimeDir}/ssh-agent.sock";
          BROWSER = "remote-portal";
        };
        serviceConfig = {
          Type = "exec";
          User = user;
          ExecStart = "${pkgs.local.tern}/bin/tern remote serve --user --access ${access} --authorized-keys /etc/ssh/authorized_keys.d/${user}";
          WorkingDirectory = "~";
          Restart = "on-failure";
          RestartSec = 2;
          RestartPreventExitStatus = 2;
          # session daemons outlive the service, as tmux outlives sshd
          KillMode = "process";
          TimeoutStopSec = 10;
        };
      };
    };
}
