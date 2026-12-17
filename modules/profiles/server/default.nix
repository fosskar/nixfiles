{ inputs, nixfiles, ... }: {
  nixfiles.profiles.server = {
    includes = [ nixfiles.profiles.base ];
    nixos.imports = [ inputs.srvos.nixosModules.server ];
  };
}
