{
  nixfiles.features.amd-cpu.nixos = {
    hardware.enableRedistributableFirmware = true;

    systemd.services."user@".serviceConfig.Delegate = "cpu cpuset io memory pids";

    hardware.cpu.amd.updateMicrocode = true;
    hardware.cpu.amd.ryzen-smu.enable = true;

    boot.kernelParams = [ "amd_pstate=active" ];
  };
}
