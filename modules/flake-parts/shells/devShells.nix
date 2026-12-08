{ config, ... }:
{
  perSystem =
    {
      inputs', # flake-parts provides this (perSystem)
      lib,
      pkgs,
      self',
      ...
    }:
    let
      # sops-age-key-cmd: support SOPS_AGE_KEY_CMD, https://git.clan.lol/clan/clan-core/issues/6799
      # select-cache-lock: fix racy select cache in parallel `clan machines update`, https://git.clan.lol/clan/clan-core/pulls/8103
      # pq-age-keygen: generate mlkem768x25519 keys via `age-keygen -pq`
      # iets-plugin-files: keep iets classic from falling back to nix on nix-grpc-store clients
      # iets-builder: CLAN_IETS_BUILDER makes `clan machines update` build via `iets build --builder`
      clan-cli-patched = inputs'.clan-core.packages.clan-cli.overridePythonAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ./_clan-cli-sops-age-key-cmd.patch
          ./_clan-cli-select-cache-lock.patch
          ./_clan-cli-pq-age-keygen.patch
          ./_clan-cli-iets-plugin-files.patch
          ./_clan-cli-iets-builder.patch
        ];
        # put iets on PATH for nix_eval and CLAN_IETS_BUILDER without shadowing
        # nix for flake/config/shell/copy subcommands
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
            pkgs.age
            pkgs.age-plugin-yubikey
            # legacy sops/secrets/*-age.key files carry a pgp recipient
            pkgs.gnupg
            pkgs.sops
            self'.packages.phonetpm
          ])
        ];
      });

      defaultShellName = "nixfiles";

      varsSettings = config.flake.clan.clanInternals.vars.settings;
      bunkerHost = varsSettings.secret-bunker.host or null;
      bunkerPort = toString (varsSettings.secret-bunker.port or 4433);
      bunkerAddrCases =
        if (varsSettings.secretStore or "") != "secret-bunker" || bunkerHost == null then
          ""
        else
          lib.concatLines (
            lib.filter (s: s != "") (
              lib.mapAttrsToList (
                h: _:
                let
                  ip = if h == bunkerHost then "127.0.0.1" else config.flake.lanAddress h bunkerHost;
                in
                lib.optionalString (ip != null)
                  "  ${lib.escapeShellArg h}) export CLAN_BUNKER_ADDR=${lib.escapeShellArg "${ip}:${bunkerPort}"} ;;"
              ) config.flake.hosts
            )
          );
    in
    {
      devShells = {
        default = pkgs.mkShellNoCC {
          name = defaultShellName;
          NIXBOT_URL = "https://nixbot.${config.flake.domains.public}";
          # nix-grpc-store machines name their iets builder; a grpc one needs
          # the wheel-readable client cert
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
