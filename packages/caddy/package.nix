{ pkgs }:
# update.sh bumps the plugin; updater-flake-inputs runs update.sh --hash-only on nixpkgs bumps.
(pkgs.caddy.withPlugins {
  plugins = [ "github.com/caddy-dns/desec@v1.1.0" ];
  hash = "sha256-Ha0Rmc9946Er9rT1qc0FxlglIjjYutDOras0LzKUf2M=";
}).overrideAttrs
  (old: {
    # Drop inherited nixpkgs VM tests so they don't run as package-caddy-test-* checks.
    passthru = old.passthru // {
      tests = { };
    };
  })
