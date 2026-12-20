{
  nixfiles.features.cpu.intel = {
    includes.cpu = true;

    nixos = {
      hardware.cpu.intel.updateMicrocode = true;

      services.thermald.enable = true;
    };
  };
}
