{
  config,
  inputs,
  nixfiles,
  ...
}:
let
  legacy = config.flake.modules.nixos;
in
{
  nixfiles.features = {
    baseProfile = {
      nixos = {
        imports = [
          inputs.srvos.nixosModules.common
          inputs.srvos.nixosModules.mixins-terminfo
          { srvos.flake = inputs.self; }
          legacy.base
          legacy.immutable
          legacy.iets
        ];
      };
    };

    serverProfile = {
      includes = [ nixfiles.features.baseProfile ];
      nixos = {
        imports = [
          inputs.srvos.nixosModules.server
          legacy.server
        ];
      };
    };

    workstationProfile = {
      includes = [
        nixfiles.features.baseProfile
        nixfiles.features.yubikey
        nixfiles.features.umbriel
        nixfiles.features.luciole
      ];
      nixos = {
        imports = [
          inputs.srvos.nixosModules.desktop
          legacy.workstation
          legacy.nixAccessTokens
          legacy.hcloud
        ];
      };
    };

    laptopProfile = {
      includes = [
        nixfiles.features.workstationProfile
        nixfiles.features.yubikeyLockOnRemove
      ];
      nixos = {
        imports = [
          legacy.laptop
          legacy.logind
          legacy.tunedPpd
          legacy.upower
          legacy.fprint
        ];
      };
    };
  };
}
