{
  inputs,
  nixfiles,
  self,
  ...
}:
let
  inherit (inputs.nixpkgs) lib;
in
{
  perSystem =
    { system, ... }:
    {
      packages = {
        vm-base =
          (lib.nixosSystem {
            inherit system;
            modules = [ (self.outPath + "/images/vm-base.nix") ];
            specialArgs = {
              inherit inputs self;
              inherit nixfiles;
            };
          }).config.system.build.isoImage;
      };
    };

  # Outside perSystem so x86_64 checks do not build this aarch64 image.
  flake.packages.aarch64-linux.ha-green-installer =
    (lib.nixosSystem {
      modules = [
        nixfiles.features.ha-green.nixos
        (self.outPath + "/images/ha-green-installer.nix")
      ];
      specialArgs = {
        inherit inputs self;
        inherit nixfiles;
      };
    }).config.system.build.sdImage;
}
