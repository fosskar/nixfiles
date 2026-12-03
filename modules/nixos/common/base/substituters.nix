{
  flake.modules.nixos.base = {
    nix.settings = {
      # cache.nixos.org and its key come from nixpkgs config/nix.nix; its
      # narinfo priority 40 already beats cachix (41). gaming and cuda caches
      # are scoped to their feature modules (and nixworker as shared builder)
      substituters = [
        "https://nix-community.cachix.org"
        "https://cache.numtide.com"
      ];
      trusted-public-keys = [
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      ];
    };
  };
}
