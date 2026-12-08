{ config, ... }:
{
  perSystem =
    {
      inputs', # flake-parts provides this (perSystem)
      lib,
      pkgs,
      ...
    }:
    let
      # sops-age-key-cmd: support SOPS_AGE_KEY_CMD, https://git.clan.lol/clan/clan-core/issues/6799
      # select-cache-lock: fix racy select cache in parallel `clan machines update`, https://git.clan.lol/clan/clan-core/pulls/8103
      # pq-age-keygen: generate mlkem768x25519 keys via `age-keygen -pq`
      # iets-plugin-files: keep iets classic from falling back to nix on nix-grpc-store clients
      # iets-builder: CLAN_IETS_BUILDER makes `clan machines update` build via `iets build --builder`
      clan-cli-patched = inputs'.clan-core.packages.clan-cli.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ./_clan-cli-sops-age-key-cmd.patch
          ./_clan-cli-select-cache-lock.patch
          ./_clan-cli-pq-age-keygen.patch
          ./_clan-cli-iets-plugin-files.patch
          ./_clan-cli-iets-builder.patch
        ];
        # iets classic shadows the bundled nix, so clan evaluates with iets
        # and its tracing cache; unsupported subcommands run the real nix
        makeWrapperArgs = old.makeWrapperArgs ++ [
          "--prefix"
          "PATH"
          ":"
          (lib.makeBinPath [
            inputs'.iets.packages.classic
            inputs'.iets.packages.default
          ])
        ];
      });

      defaultShellName = "nixfiles";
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
