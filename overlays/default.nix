{ inputs }:
map (p: import p { inherit inputs; }) [
  ./fixes.nix
  ./patched-pkgs.nix
  ./security.nix
  ./small-pkgs.nix
  ./stable-pkgs.nix
]
