# Multiplex per-client %t/fwd/<host>.<name> forwards behind fixed consumer sockets.
_: {
  nixfiles.features.workspace-host.homeManager =
    { pkgs, lib, ... }:
    let
      relays = {
        gpg-extra = "gnupg/S.gpg-agent";
        ssh-agent = "ssh-agent.sock";
        remote-portal = "remote-portal.sock";
      };
      relayScript =
        name:
        pkgs.writeShellScript "socket-relay-${name}" ''
          # Probe ssh-agent liveness (exit 0/1) to skip half-dead SSH forwards; try claimed client first.
          claimed=
          if [ -r "$XDG_RUNTIME_DIR/fwd/active" ]; then
            claimed="$XDG_RUNTIME_DIR/fwd/$(${pkgs.coreutils}/bin/cat "$XDG_RUNTIME_DIR/fwd/active").${name}"
          fi
          for s in $claimed $(${pkgs.coreutils}/bin/ls -t "$XDG_RUNTIME_DIR"/fwd/*.${name} 2>/dev/null); do
            [ -S "$s" ] || continue
            agent="''${s%.${name}}.ssh-agent"
            SSH_AUTH_SOCK="$agent" ${pkgs.coreutils}/bin/timeout 2 ${pkgs.openssh}/bin/ssh-add -l >/dev/null 2>&1
            case $? in
              0 | 1) exec ${pkgs.socat}/bin/socat -t 60 STDIO UNIX-CONNECT:"$s" ;;
            esac
          done
          ${lib.optionalString (name == "ssh-agent") ''
            # Fallback to phone signing (phonetpm.nix) when no client is attached.
            if [ -S "$XDG_RUNTIME_DIR/phonetpm/agent.sock" ]; then
              exec ${pkgs.socat}/bin/socat STDIO UNIX-CONNECT:"$XDG_RUNTIME_DIR/phonetpm/agent.sock"
            fi
          ''}
          echo "socket-relay-${name}: no live client forward" >&2
          exit 1
        '';
    in
    {
      # GnuPG requires 0700 on %t/gnupg; systemd's 0755 fallback makes gpg spawn a local agent.
      systemd.user.tmpfiles.rules = [
        "d %t/fwd 0700 - - -"
        "d %t/gnupg 0700 - - -"
      ];

      systemd.user.sockets = lib.mapAttrs' (
        name: path:
        lib.nameValuePair "socket-relay-${name}" {
          Unit.Description = "relay socket for per-client ${name} forwards";
          Socket = {
            ListenStream = "%t/${path}";
            Accept = true;
          };
          Install.WantedBy = [ "sockets.target" ];
        }
      ) relays;

      systemd.user.services = lib.mapAttrs' (
        name: _:
        lib.nameValuePair "socket-relay-${name}@" {
          Unit.Description = "relay connection to newest live ${name} forward";
          Service = {
            StandardInput = "socket";
            StandardOutput = "socket";
            ExecStart = toString (relayScript name);
          };
        }
      ) relays;
    };
}
