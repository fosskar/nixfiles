{
  flake.modules.nixos.workstation =
    { lib, ... }:
    {
      # shorter timeouts to avoid hanging on boot/shutdown
      systemd.user.settings.Manager = {
        DefaultTimeoutStartSec = lib.mkDefault "10s";
        DefaultTimeoutStopSec = lib.mkDefault "10s";
        DefaultTimeoutAbortSec = lib.mkDefault "10s";
        DefaultDeviceTimeoutSec = lib.mkDefault "10s";
      };
    };
}
