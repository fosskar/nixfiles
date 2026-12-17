{ config, self, ... }:
{
  perSystem =
    {
      inputs',
      lib,
      pkgs,
      self',
      ...
    }:
    let
      # select-cache-lock: fix racy select cache in parallel `clan machines update`, https://git.clan.lol/clan/clan-core/pulls/8103
      # handle-io-drain: drain pipes after process.poll() sees exit following select() timeout
      # iets-plugin-files: keep iets classic from falling back to nix on nix-grpc-store clients
      # iets-builder: CLAN_IETS_BUILDER makes `clan machines update` build via `iets build --builder`
      # copy-substitute: let targets fetch closures from their binary caches before uploading over ssh
      # vars-view: `clan vars view` execs secret-bunker-tui
      clan-cli-patched = inputs'.clan-core.packages.clan-cli.overridePythonAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ./_clan-cli-select-cache-lock.patch
          ./_clan-cli-handle-io-drain.patch
          ./_clan-cli-iets-plugin-files.patch
          ./_clan-cli-iets-builder.patch
          ./_clan-cli-copy-substitute.patch
          ./_clan-cli-vars-view.patch
        ];
        # Put iets on PATH for nix_eval/CLAN_IETS_BUILDER without shadowing nix.
        makeWrapperArgs = (old.makeWrapperArgs or [ ]) ++ [
          "--prefix"
          "PYTHONPATH"
          ":"
          "${self'.packages.clan-bunker-vars}/lib/clan-bunker-vars"
          "--prefix"
          "PATH"
          ":"
          (lib.makeBinPath [
            inputs'.iets.packages.default
            inputs'.secret-bunker-iroh.packages.secret-bunker-iroh
            bunkerTui
          ])
        ];
      });

      defaultShellName = "nixfiles";

      varsSettings = config.flake.clan.clanInternals.vars.settings;
      bunkerHost = varsSettings.secret-bunker.host or null;
      bunkerPort = toString (varsSettings.secret-bunker.port or 4433);
      bunkerMetaPath = self + "/vars/secret-bunker.json";
      bunkerId =
        if builtins.pathExists bunkerMetaPath then (lib.importJSON bunkerMetaPath).id or "" else "";
      bunkerTui =
        let
          pkg = inputs'.secret-bunker-iroh.packages.secret-bunker-tui;
        in
        if bunkerId == "" then
          pkg
        else
          pkgs.writeShellScriptBin "secret-bunker-tui" ''
            has_server=0
            has_addr=0
            for arg in "$@"; do
              case "$arg" in
                --server|--server=*) has_server=1 ;;
                --server-addr|--server-addr=*) has_addr=1 ;;
                -h|--help|-V|--version) exec ${lib.getExe pkg} "$@" ;;
              esac
            done
            extra=()
            [ "$has_server" -eq 0 ] && extra+=(--server ${lib.escapeShellArg bunkerId})
            if [ "$has_addr" -eq 0 ] && [ -n "''${CLAN_BUNKER_ADDR:-}" ]; then
              IFS=, read -ra addrs <<< "$CLAN_BUNKER_ADDR"
              for a in "''${addrs[@]}"; do
                [ -n "$a" ] && extra+=(--server-addr "$a")
              done
            fi
            exec ${lib.getExe pkg} "''${extra[@]}" "$@"
          '';
      bunkerAddrCases =
        if (varsSettings.secretStore or "") != "secret-bunker" || bunkerHost == null then
          ""
        else
          lib.concatLines (
            lib.filter (s: s != "") (
              lib.mapAttrsToList (
                h: _:
                let
                  ip = if h == bunkerHost then "127.0.0.1" else config.nixfiles.lanAddress h bunkerHost;
                in
                lib.optionalString (ip != null)
                  "  ${lib.escapeShellArg h}) export CLAN_BUNKER_ADDR=${lib.escapeShellArg "${ip}:${bunkerPort}"} ;;"
              ) (lib.filterAttrs (_: h: h.clan) config.nixfiles.hosts)
            )
          );
    in
    {
      devShells = {
        default = pkgs.mkShellNoCC {
          name = defaultShellName;
          NIXBOT_URL = "https://nixbot.${config.nixfiles.domains.public}";
          # Auto-enable CLAN_IETS_BUILDER when configured (and client certs are readable for grpc://).
          shellHook = ''
            export name="${defaultShellName}"
            if [ -z "''${CLAN_IETS_BUILDER-}" ] && [ -r /etc/nix-grpc-store/iets-builder ]; then
              iets_builder=$(cat /etc/nix-grpc-store/iets-builder)
              case $iets_builder in
                grpc://*)
                  if [ -r /run/nix-grpc-store/ca.crt ] && [ -r /run/nix-grpc-store/client.crt ] && [ -r /run/nix-grpc-store/client.key ]; then
                    export CLAN_IETS_BUILDER=$iets_builder
                  fi
                  ;;
                *) export CLAN_IETS_BUILDER=$iets_builder ;;
              esac
              unset iets_builder
            fi
          ''
          + lib.optionalString (bunkerAddrCases != "") ''
            if [ -z "''${CLAN_BUNKER_ADDR:-}" ]; then
              case "$(hostname 2>/dev/null || true)" in
            ${bunkerAddrCases}  esac
            fi
          '';
          packages = [
            clan-cli-patched
            inputs'.iets.packages.default
            inputs'.nixbot.packages.nixbot-cli
            bunkerTui
            pkgs.nix-fast-build
          ];
        };

        terraform = pkgs.mkShellNoCC {
          name = "nixinfra-terraform";
          packages = [
            (pkgs.opentofu.withPlugins (p: [
              p.hashicorp_external
              p.telmate_proxmox
              p.hetznercloud_hcloud
              p.hashicorp_local
            ]))
          ];
        };
      };
    };
}
