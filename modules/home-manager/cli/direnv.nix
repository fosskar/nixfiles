{
  flake.modules.homeManager.direnv =
    {
      inputs,
      lib,
      pkgs,
      ...
    }:
    let
      iets = lib.getExe inputs.iets.packages.${pkgs.stdenv.hostPlatform.system}.default;
    in
    {
      programs.direnv = {
        enable = true;
        nix-direnv.enable = true;
        silent = true;
        # direnv loads lib/*.sh (hm-nix-direnv.sh) before direnvrc (stdlib);
        # keep nix-direnv's use_flake as a fallback for unlocked flakes, extra
        # flags (--impure), or third-party repos using IFD.
        stdlib = ''
          if declare -F use_flake >/dev/null; then
            eval "$(declare -f use_flake | sed '1s/^use_flake/_nix_direnv_use_flake/')"
          fi

          use_flake() {
            local ref="''${1:-.}" uri root entry script
            local -a paths

            if [[ $# -gt 1 || $ref == -* ]]; then
              _nix_direnv_use_flake "$@"
              return
            fi

            uri="''${ref%#*}"
            uri="''${uri#path:}"
            if [[ ! -f $uri/flake.lock ]]; then
              _nix_direnv_use_flake "$@"
              return
            fi

            root="$(direnv_layout_dir)/iets-env"
            entry="$(direnv_layout_dir)/iets-entry"
            mkdir -p "$(direnv_layout_dir)"
            watch_file "$uri/flake.nix" "$uri/flake.lock"

            if ! script="$(${iets} print-dev-env --builder daemon --gc-root "$root" --entry-to "$entry" "$ref")"; then
              log_status "iets print-dev-env failed; falling back to nix-direnv"
              _nix_direnv_use_flake "$@"
              return
            fi

            if [[ -s $entry && -e $(<"$entry") ]]; then
              mapfile -d ''' -t paths < <(${iets} cache paths "$(<"$entry")" 2>/dev/null)
              ((''${#paths[@]})) && watch_file "''${paths[@]}"
            fi
            eval "$script"
          }
        '';
      };

      programs.git.ignores = [ ".direnv" ];
    };
}
