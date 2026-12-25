{ pkgs }:
# update.sh bumps the plugin; updater-flake-inputs runs update.sh --hash-only on nixpkgs bumps.
(pkgs.caddy.withPlugins {
  plugins = [ "github.com/caddy-dns/desec@v1.1.1" ];
  hash = "sha256-KoQiw2BhmHDK9yWBLcJNaYsiYj3EEpb2iQaDNSzoiRo=";
}).overrideAttrs
  (old: {
    doCheck = false;
    # Drop inherited nixpkgs VM tests so they don't run as package-caddy-test-* checks.
    passthru = old.passthru // {
      tests = { };
    };
  })
