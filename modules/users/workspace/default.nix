{ nixfiles, ... }:
{
  nixfiles.features.simonWorkspace = {
    includes = [
      nixfiles.features.phonetpm
      nixfiles.features.sand
      nixfiles.features.sofka
      nixfiles.features.workspaceHost
    ];

    nixos =
      { pkgs, ... }:
      {
        programs.fish.enable = true;
        users.users.simon = {
          shell = pkgs.fish;
          linger = true;
          # Keep uid 1000 so /home ownership and /run/user/1000 socket forwards stay valid.
          uid = 1000;
        };

        # Reserve RAM against nix builds; ancestor user.slice must reserve at least as much.
        systemd.slices."user".sliceConfig = {
          MemoryMin = "16G";
          MemoryLow = "32G";
        };
        systemd.slices."user-1000".sliceConfig = {
          MemoryMin = "16G";
          MemoryLow = "32G";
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
        # a file, not a literal: git only takes a bare literal for "ssh-" key types
        phoneSshKey = pkgs.writeText "id_phonetpm.pub" "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBA4qpyAJl0h2gsRP1vLiCjuo+SCXwJ24jEMviE6tMouu/pR+3lnuG+RRNqaZ3MpeiahOYnbZxDK7hsTY9VlA1Mk=";
        yubikeySshKey =
          if osConfig != null && osConfig ? clan then
            osConfig.clan.core.vars.generators.yubikey.files."id_yubikey.pub".path or null
          else
            null;
        # Sign with forwarded YubiKey if present in ssh-agent, else fall back to phone.
        sshKeygen = pkgs.writeShellScript "ssh-keygen-agent-key" (
          if yubikeySshKey != null then
            ''
              args=("$@")
              case " $* " in
                *" -Y sign "*)
                  key=${phoneSshKey}
                  if ${pkgs.openssh}/bin/ssh-add -L 2>/dev/null |
                    ${pkgs.gnugrep}/bin/grep -qF "$(${pkgs.coreutils}/bin/cut -d' ' -f2 ${yubikeySshKey})"; then
                    key=${yubikeySshKey}
                  fi
                  for i in "''${!args[@]}"; do
                    if [ "''${args[$i]}" = -f ]; then args[$((i + 1))]=$key; fi
                  done
                  ;;
              esac
              exec ${pkgs.openssh}/bin/ssh-keygen "''${args[@]}"
            ''
          else
            ''
              exec ${pkgs.openssh}/bin/ssh-keygen "$@"
            ''
        );
      in
      {
        imports = [
          ./_radicle.nix
          ./_xdg.nix
        ];

        home = {
          packages = [
            pkgs.nil
            pkgs.nixd
            pkgs.nixfmt

            pkgs.fluxcd
          ];
          sessionVariables.EDITOR = "${lib.getExe pkgs.micro}";
        };

        # Export in shellInit: non-login herdr panes skip hm-session-vars.
        programs.fish.shellInit = ''
          set -gx EDITOR ${lib.getExe pkgs.micro}
        '';

        programs.git.signing.key = "${phoneSshKey}";
        programs.git.signing.signer = "${sshKeygen}";
        programs.jujutsu.settings.signing = {
          key = "${phoneSshKey}";
          backends.ssh.program = "${sshKeygen}";
        };
      };
  };
}
