{ inputs, nixfiles, ... }:
{
  nixfiles.profiles.workstation = {
    includes = [
      nixfiles.profiles.base
      nixfiles.features.bluetooth
      nixfiles.features.hcloud
      nixfiles.features.luciole
      nixfiles.features.nix-access-tokens
      nixfiles.features.umbriel
      nixfiles.features.yubikey
    ];
    nixos = {
      imports = [ inputs.srvos.nixosModules.desktop ];
    };
  };
}
