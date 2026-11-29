{ inputs, ... }:
let
  # nixpkgs PRs that have not reached nixos-unstable, as fetchpatch2 arguments:
  # { url = "https://github.com/NixOS/nixpkgs/pull/<n>.patch?full_index=1"; hash = "..."; }
  patches = [ ];
in
final: prev: {
  # with patches, evaluating pkgs.patched builds the patched nixpkgs source (import from derivation)
  patched =
    if patches == [ ] then
      final
    else
      import
        (prev.applyPatches {
          name = "nixpkgs-patched";
          src = inputs.nixpkgs;
          patches = map prev.fetchpatch2 patches;
        })
        {
          inherit (final.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        };
}
