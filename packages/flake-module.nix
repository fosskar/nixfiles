{
  inputs,
  self,
  withSystem,
  ...
}:
let
  baseOverlays = import (self.outPath + "/overlays") { inherit inputs; };
  nixpkgsConfig = {
    allowUnfree = true;
    allowDeprecatedx86_64Darwin = true;
    # unauthenticated transport only affects private repos; drop once iroh release lands (https://radicle.dev/2026/09/23/disclosure-of-vulnerability-in-network-protocol)
    allowInsecurePredicate = pkg: builtins.elem (inputs.nixpkgs.lib.getName pkg) [ "radicle-node" ];
  };
in
{
  imports = [ inputs.pkgs-by-name-for-flake-parts.flakeModule ];

  flake.overlays.default =
    _final: prev:
    withSystem prev.stdenv.hostPlatform.system (
      { config, ... }:
      {
        local = config.packages;
      }
    );

  # single flake-wide nixpkgs instance shared by all NixOS machines and clan evals
  nixfiles.pkgs = inputs.nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (
    system:
    import inputs.nixpkgs {
      inherit system;
      config = nixpkgsConfig;
      overlays = [ self.overlays.default ] ++ baseOverlays;
    }
  );

  perSystem =
    { config, system, ... }:
    {
      # no local-packages bridge here: it is config.packages, would recurse
      _module.args.pkgs = import inputs.nixpkgs {
        inherit system;
        config = nixpkgsConfig;
        overlays = baseOverlays;
      };

      # pkgs-by-name calls every top-level .nix file as a package; skip this module
      pkgsDirectory = builtins.path {
        name = "packages";
        path = ./.;
        filter = path: _type: path != toString ./flake-module.nix;
      };

      apps = {
        updater-packages = {
          program = "${config.packages.updater}/bin/updater-packages";
          meta.description = "update local package sources and hashes";
        };
        updater-flake-inputs = {
          program = "${config.packages.updater}/bin/updater-flake-inputs";
          meta.description = "update flake inputs";
        };
        updater-queue = {
          program = "${config.packages.updater}/bin/updater-queue";
          meta.description = "advance one behind green auto-merge PR onto base";
        };
        updater-effect = {
          program = "${config.packages.updater}/bin/updater-effect";
          meta.description = "run an updater inside a nixbot effect checkout";
        };
      };
    };
}
