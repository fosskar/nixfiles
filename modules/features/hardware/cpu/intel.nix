{
  nixfiles.features.intel-cpu.nixos = {
    hardware.enableRedistributableFirmware = true;

    systemd.services."user@".serviceConfig.Delegate = "cpu cpuset io memory pids";

    hardware.cpu.intel.updateMicrocode = true;

    services.thermald.enable = true;
  };
}
