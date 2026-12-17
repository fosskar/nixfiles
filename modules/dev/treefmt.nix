{ inputs, ... }:
{
  perSystem =
    {
      lib,
      pkgs,
      self',
      system,
      ...
    }:
    let
      statix-fix = pkgs.writeShellScriptBin "statix-fix" ''
        for file in "$@"; do
          ${lib.getExe pkgs.statix} fix "$file"
        done
      '';
    in
    {
      # Not exposed as a flake check so nixbot does not gate merges on it; run via `nix fmt`.
      formatter = pkgs.treefmt.withConfig {
        imports = [ inputs.ai-tells-lint.treefmtModules.default ];

        runtimeInputs = [
          pkgs.deadnix
          pkgs.flake-edit
          pkgs.go
          pkgs.nixf-diagnose
          pkgs.nixfmt-rs
          pkgs.prettier
          pkgs.ruff
          pkgs.rustfmt
          pkgs.shellcheck
          pkgs.shfmt
          pkgs.taplo
          statix-fix
        ];

        settings.global.excludes = [
          "*.gitignore"
          "*.pub"
          "*.priv"
          "*.age"
          "*.svg"
          "*.patch"
          ".envrc"
          "**/.envrc"
          "LICENSE"
          "**/LICENSE"
          "flake.lock"
          "**/flake.lock"
          "**/facter.json"
          "result"
          "**/result"
          "vars/*"
          "**/vars/*"
        ];

        programs.ai-tells-lint = {
          enable = true;
          excludes = [
            "templates/*"
          ];
        };

        settings.formatter = {
          nixf-diagnose = {
            command = "nixf-diagnose";
            includes = [ "*.nix" ];
          };
          flake-edit = {
            command = "flake-edit";
            options = [
              "--non-interactive"
              "--no-lock"
              "--config"
              "${pkgs.writeText "flake-edit.toml" ''
                [follow]
                ignore = ["llm-agents.nixpkgs", "llm-agents.bun2nix.nixpkgs", "hermes-agent.nixpkgs", "hermes-agent.pyproject-nix.nixpkgs", "hermes-agent.pyproject-build-systems.nixpkgs", "hermes-agent.uv2nix.nixpkgs"]
              ''}"
              "follow"
            ];
            includes = [ "flake.nix" ];
          };
          nixfmt = {
            command = "nixfmt";
            includes = [ "*.nix" ];
          };
          deadnix = {
            command = "deadnix";
            options = [ "--edit" ];
            includes = [ "*.nix" ];
          };
          statix = {
            command = "statix-fix";
            includes = [ "*.nix" ];
          };
          prettier = {
            command = "prettier";
            options = [ "--write" ];
            includes = [
              "*.cjs"
              "*.css"
              "*.html"
              "*.js"
              "*.json"
              "*.json5"
              "*.jsx"
              "*.md"
              "*.mdx"
              "*.mjs"
              "*.scss"
              "*.ts"
              "*.tsx"
              "*.vue"
              "*.yaml"
              "*.yml"
            ];
          };
          shfmt = {
            command = "shfmt";
            options = [ "-w" ];
            includes = [
              "*.sh"
              "*.bash"
              "*.envrc"
              "*.envrc.*"
            ];
          };
          shellcheck = {
            command = "shellcheck";
            includes = [
              "*.sh"
              "*.bash"
              "*.envrc"
              "*.envrc.*"
            ];
          };
          taplo = {
            command = "taplo";
            options = [ "format" ];
            includes = [ "*.toml" ];
          };
          gofmt = {
            command = "gofmt";
            options = [ "-w" ];
            includes = [ "*.go" ];
            excludes = [ "vendor/*" ];
          };
          rustfmt = {
            command = "rustfmt";
            options = [
              "--config"
              "skip_children=true"
              "--edition"
              "2024"
            ];
            includes = [ "*.rs" ];
          };
          ruff-check = {
            command = "ruff";
            options = [
              "check"
              "--fix"
              "--no-cache"
              "--extend-select"
              "I"
            ];
            includes = [
              "*.py"
              "*.pyi"
            ];
          };
          ruff-format = {
            command = "ruff";
            options = [
              "format"
              "--no-cache"
            ];
            includes = [
              "*.py"
              "*.pyi"
            ];
          };
        };
      };

      checks =
        let
          nixosMachines =
            lib.mapAttrs' (name: cfg: lib.nameValuePair "nixos-${name}" cfg.config.system.build.toplevel)
              (
                lib.filterAttrs (
                  _: cfg:
                  cfg.pkgs.stdenv.hostPlatform.system == system
                  # nixbot only evaluates x86_64-linux; expose aarch64 toplevels here (built via binfmt)
                  || (system == "x86_64-linux" && cfg.pkgs.stdenv.hostPlatform.system == "aarch64-linux")
                ) inputs.self.nixosConfigurations
              );

          # hydraPlatforms = [ ] opts a package out, e.g. when its source is not downloadable
          availablePackages = lib.filterAttrs (
            _: pkg:
            lib.meta.availableOn pkgs.stdenv.hostPlatform pkg && (pkg.meta.hydraPlatforms or null) != [ ]
          ) (self'.packages or { });

          packages = lib.mapAttrs' (name: pkg: lib.nameValuePair "package-${name}" pkg) availablePackages;

          packageTests = lib.concatMapAttrs (
            name: pkg:
            lib.mapAttrs' (test: drv: lib.nameValuePair "package-${name}-test-${test}" drv) (
              pkg.passthru.tests or { }
            )
          ) availablePackages;

          devShells = lib.mapAttrs' (name: shell: lib.nameValuePair "devshell-${name}" shell) (
            self'.devShells or { }
          );

          # Force clan service manifests in CI; deploys do not evaluate them.
          clanServiceManifests = {
            clan-service-manifests =
              let
                invalid = lib.concatLists (
                  lib.mapAttrsToList (
                    source: modules:
                    lib.mapAttrsToList (name: _: "${source}/${name}") (
                      lib.filterAttrs (
                        _: module: !(builtins.tryEval (builtins.deepSeq module.manifest true)).success
                      ) modules
                    )
                  ) inputs.self.clan.clanInternals.inventoryClass.modulesPerSource
                );
              in
              if invalid == [ ] then
                pkgs.emptyFile
              else
                throw "invalid clan service manifests: ${lib.concatStringsSep ", " invalid}";
          };
        in
        nixosMachines // packages // packageTests // devShells // clanServiceManifests;
    };
}
