{ inputs, ... }:
{
  nixfiles.profiles.base = {
    features = {
      iets = true;
      immutable = true;
      openssh = true;
      zram = true;
    };
    nixos.imports = [
      inputs.srvos.nixosModules.common
      inputs.srvos.nixosModules.mixins-terminfo
      { srvos.flake = inputs.self; }
    ];
  };
}
