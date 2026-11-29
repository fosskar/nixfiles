{ pkgs }:
# update.sh bumps the plugin; updater-flake-inputs runs `update.sh --hash-only`
# after each flake input bump, because a new nixpkgs caddy changes the hash
(pkgs.caddy.withPlugins {
  plugins = [ "github.com/caddy-dns/desec@v1.1.0" ];
  hash = "sha256-Ha0Rmc9946Er9rT1qc0FxlglIjjYutDOras0LzKUf2M=";
}).overrideAttrs
  (old: {
    # the inherited nixpkgs vm tests cover upstream caddy and would become
    # package-caddy-test-* checks
    passthru = old.passthru // {
      tests = { };
    };
  })
