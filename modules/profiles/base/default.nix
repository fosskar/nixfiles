{ inputs, nixfiles, ... }: {
  nixfiles.profiles.base = {
    includes = [
      nixfiles.features.immutable
      nixfiles.features.iets
    ];
    nixos.imports = [
      inputs.srvos.nixosModules.common
      inputs.srvos.nixosModules.mixins-terminfo
      { srvos.flake = inputs.self; }
    ];
  };
}
