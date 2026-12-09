{
  flake.modules.nixos.base =
    { self, inputs, ... }:
    {
      nixpkgs = {
        overlays = [ self.overlays.default ] ++ import (self + "/overlays") { inherit inputs; };

        config = {
          allowUnfree = true;
          # unauthenticated transport only affects private repos; drop once iroh release lands (https://radicle.dev/2026/09/23/disclosure-of-vulnerability-in-network-protocol)
          permittedInsecurePackages = [ "radicle-node-1.10.3" ];
        };
      };
    };
}
