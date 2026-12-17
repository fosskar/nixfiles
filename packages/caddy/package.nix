{ pkgs }:
# update.sh bumps the plugin; updater-flake-inputs runs update.sh --hash-only on nixpkgs bumps.
(pkgs.caddy.withPlugins {
  plugins = [ "github.com/caddy-dns/desec@v1.1.1" ];
  hash = "sha256-JjQtvwMulXmpRVPq+dg3FEeTE5X2OBlmWE7gwQsCkj0=";
}).overrideAttrs
  (old: {
    doCheck = false;
    # Drop inherited nixpkgs VM tests so they don't run as package-caddy-test-* checks.
    passthru = old.passthru // {
      tests = { };
    };
  })
