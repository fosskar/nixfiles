{
  flake.modules.nixos.workstation =
    {
      lib,
      pkgs,
      ...
    }:
    let
      # setup: echo -n 'PASS' | systemd-creds encrypt --user - ~/.config/keyring-tpm/password.cred
      keyring-tpm-unlock = pkgs.writeShellScriptBin "keyring-tpm-unlock" ''
        if [ "$#" -ne 1 ]; then
          echo "usage: keyring-tpm-unlock <credential-file>" >&2
          exit 1
        fi
        cred="$1"
        if [ ! -f "$cred" ]; then
          echo "credential file not found: $cred" >&2
          exit 1
        fi

        # foreground so unit owns bus name; --replace absorbs dbus-activated race
        exec ${pkgs.gnome-keyring}/bin/gnome-keyring-daemon \
          --foreground --replace --components=secrets --unlock \
          < <(${pkgs.systemd}/bin/systemd-creds decrypt --user "$cred" -)
      '';

      keyring-unlock-verify = pkgs.writeShellScript "keyring-unlock-verify" ''
        for _ in $(seq 1 100); do
          locked=$(${pkgs.systemd}/bin/busctl --user get-property \
            org.freedesktop.secrets \
            /org/freedesktop/secrets/aliases/default \
            org.freedesktop.Secret.Collection Locked 2>/dev/null) || true
          if [ "$locked" = "b false" ]; then
            exit 0
          fi
          sleep 0.2
        done
        echo "login keyring did not unlock" >&2
        exit 1
      '';

      # hiPrio overrides gnome-keyring's dbus service files so activation uses this unit
      keyring-dbus-activation = lib.hiPrio (
        pkgs.runCommand "keyring-dbus-activation" { } ''
          mkdir -p $out/share/dbus-1/services
          for name in org.freedesktop.secrets org.gnome.keyring org.freedesktop.impl.portal.Secret; do
            cat > $out/share/dbus-1/services/$name.service <<EOF
          [D-BUS Service]
          Name=$name
          Exec=/run/wrappers/bin/gnome-keyring-daemon --start --foreground --components=secrets
          SystemdService=keyring-tpm-unlock.service
          EOF
          done
        ''
      );
    in
    {
      services.gnome.gnome-keyring.enable = true;
      programs.seahorse.enable = true;

      xdg.portal.config.niri."org.freedesktop.impl.portal.Secret" = lib.mkForce "gnome-keyring";
      xdg.portal.config.umbriel."org.freedesktop.impl.portal.Secret" = "gnome-keyring";

      environment.systemPackages = [
        keyring-tpm-unlock
        keyring-dbus-activation
      ];

      systemd.user.services.keyring-tpm-unlock = {
        description = "run login keyring unlocked with tpm-sealed credentials";
        after = [ "dbus.socket" ];
        # block graphical-session until ExecStartPost confirms unlock
        before = [ "graphical-session.target" ];
        wantedBy = [ "graphical-session.target" ];
        serviceConfig = {
          Type = "exec";
          # kill stray dbus-activated daemons that lack a control dir for --replace
          ExecStartPre = "-${pkgs.procps}/bin/pkill -u %u -f gnome-keyring-daemon";
          ExecStart = "${keyring-tpm-unlock}/bin/keyring-tpm-unlock %h/.config/keyring-tpm/password.cred";
          ExecStartPost = "${keyring-unlock-verify}";
          # verify script polls up to 20s; exceeds workstation's 10s DefaultTimeoutStartSec
          TimeoutStartSec = "30s";
          Restart = "on-failure";
          RestartSec = 2;
        };
      };
    };
}
