{
  inputs,
  nixfiles,
  ...
}:
{
  nixfiles.features = {
    baseProfile = {
      includes = [
        nixfiles.features.base
        nixfiles.features.immutable
        nixfiles.features.iets
      ];
      nixos = {
        imports = [
          inputs.srvos.nixosModules.common
          inputs.srvos.nixosModules.mixins-terminfo
          { srvos.flake = inputs.self; }
        ];
      };
    };

    serverProfile = {
      includes = [
        nixfiles.features.baseProfile
        nixfiles.features.server
      ];
      nixos = {
        imports = [ inputs.srvos.nixosModules.server ];
      };
    };

    workstationProfile = {
      includes = [
        nixfiles.features.baseProfile
        nixfiles.features.workstation
        nixfiles.features.nixAccessTokens
        nixfiles.features.hcloud
        nixfiles.features.yubikey
        nixfiles.features.umbriel
        nixfiles.features.luciole
      ];
      nixos = {
        imports = [ inputs.srvos.nixosModules.desktop ];
      };
    };

    laptopProfile = {
      includes = [
        nixfiles.features.workstationProfile
        nixfiles.features.laptop
        nixfiles.features.logind
        nixfiles.features.tunedPpd
        nixfiles.features.upower
        nixfiles.features.fprint
        nixfiles.features.yubikeyLockOnRemove
      ];
    };
  };
}
