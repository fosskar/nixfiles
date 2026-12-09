{
  inputs,
  self,
  withSystem,
  ...
}:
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

  perSystem =
    { config, system, ... }:
    {
      # no local-packages bridge here: it is config.packages, would recurse
      _module.args.pkgs = import inputs.nixpkgs {
        inherit system;
        config = {
          allowUnfree = true;
          allowDeprecatedx86_64Darwin = true;
        };
        overlays = import (self.outPath + "/overlays") { inherit inputs; };
      };

      pkgsDirectory = self.outPath + "/packages";

      apps = {
        updater-packages = {
          program = "${config.packages.updater}/bin/updater-packages";
          meta.description = "update local package sources and hashes";
        };
        updater-flake-inputs = {
          program = "${config.packages.updater}/bin/updater-flake-inputs";
          meta.description = "update flake inputs";
        };
        updater-effect = {
          program = "${config.packages.updater}/bin/updater-effect";
          meta.description = "run an updater inside a nixbot effect checkout";
        };
      };
    };
}
