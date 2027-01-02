{ inputs, withSystem, ... }:
{
  flake.herculesCI =
    _args:
    withSystem "x86_64-linux" (
      { pkgs, config, ... }:
      let
        inherit (inputs.nixbot.lib.effects { inherit pkgs; }) mkEffect;

        repo = "fosskar/nixfiles";

        gitName = "fosskar[bot]";
        gitEmail = "300917551+fosskar[bot]@users.noreply.github.com";

        # nixbot mounts an authenticated checkout at cwd; updater-effect handles the rest.
        mkRepoEffect =
          name: command:
          mkEffect {
            name = "effect-${name}";
            checkout = true;
            inputs = [
              pkgs.nix
              config.packages.updater
            ];
            secretsMap.git.type = "GitToken";
            effectScript = ''
              set -euo pipefail
              ${command}
            '';
          };

        mkQueueEffect =
          extra:
          mkEffect (
            {
              name = "effect-merge-queue";
              lock = "merge-queue";
              inputs = [ config.packages.updater ];
              secretsMap.git.type = "GitToken";
              effectScript = ''
                set -euo pipefail
                updater-effect queue --repo ${repo} --check nixbot/nix-eval --check nixbot/nix-build
              '';
            }
            // extra
          );

        # Renovate clones the repo itself; pin go/nix on PATH (binarySource=global) instead of nix shell.
        renovate = mkEffect {
          name = "effect-renovate";
          inputs = [
            pkgs.renovate
            pkgs.go
            pkgs.nix
            pkgs.git
          ];
          secretsMap.git.type = "GitToken";
          effectScript = ''
            set -euo pipefail
            export NIX_CONFIG="experimental-features = nix-command flakes"

            token=$(jq -re '.git.data.token' "$HERCULES_CI_SECRETS_JSON")
            export RENOVATE_TOKEN="$token"
            export RENOVATE_GITHUB_COM_TOKEN="$token"

            export RENOVATE_PLATFORM=github
            export RENOVATE_REPOSITORIES=${repo}
            export RENOVATE_GIT_AUTHOR='${gitName} <${gitEmail}>'
            export RENOVATE_ALLOWED_COMMANDS='["^bash packages/update-vendor-hash\\.sh live-ocr$"]'
            export RENOVATE_BINARY_SOURCE=global
            export LOG_LEVEL=info

            renovate
          '';
        };
      in
      {
        onPush.default.outputs.effects.merge-queue = mkQueueEffect { };

        onEvent.pull_request.merge-queue = mkQueueEffect {
          when.branches = [ "main" ];
        };

        onEvent.pull_request_closed.merge-queue = mkQueueEffect {
          when.branches = [ "main" ];
        };

        onEvent.build_finished.merge-queue = mkQueueEffect {
          when = {
            branches = [ "main" ];
            status = [ "failed" ];
          };
        };

        onSchedule.renovate = {
          when = {
            hour = 19;
            minute = 0;
          };
          outputs.effects.renovate = renovate;
        };

        onSchedule.update-pkgs = {
          when = {
            hour = 6;
            minute = 0;
          };
          outputs.effects.update-pkgs = mkRepoEffect "update-pkgs" ''
            updater-effect packages
          '';
        };

        onSchedule.update-flake-inputs = {
          when = {
            hour = 22;
            minute = 0;
          };
          outputs.effects.update-flake-inputs = mkRepoEffect "update-flake-inputs" ''
            updater-effect flake-inputs
          '';
        };
      }
    );
}
