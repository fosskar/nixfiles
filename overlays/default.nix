{ inputs }:
map (p: import p { inherit inputs; }) [
  ./patched-pkgs.nix
  ./small-pkgs.nix
  ./stable-pkgs.nix
]
