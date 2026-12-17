{
  nixfiles.profiles.workstation.nixos =
    { lib, ... }:
    {
      services.scx-loader = {
        enable = true;
        # scx_lavd causes RCU/watchdog stalls on both workstations
        config.default_sched = lib.mkDefault "scx_bpfland";
      };
    };
}
