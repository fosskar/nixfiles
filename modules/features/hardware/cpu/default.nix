{
  nixfiles.features.cpu.nixos = {
    hardware.enableRedistributableFirmware = true;

    systemd.services."user@".serviceConfig.Delegate = "cpu cpuset io memory pids";
  };
}
