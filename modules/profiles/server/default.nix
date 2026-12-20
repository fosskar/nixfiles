{ inputs, ... }:
{
  nixfiles.profiles.server = {
    features = {
      audit = true;
      tracing = true;
    };
    nixos.imports = [ inputs.srvos.nixosModules.server ];
  };
}
