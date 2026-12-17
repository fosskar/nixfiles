{ inputs, ... }:
{
  nixfiles.profiles.server = {
    features = {
      audit = true;
    };
    nixos.imports = [ inputs.srvos.nixosModules.server ];
  };
}
