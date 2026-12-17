{
  nixfiles.profiles.base.nixos =
    { lib, ... }:
    {
      zramSwap = {
        enable = lib.mkDefault true;
        # uncompressed cap; actual RAM use is a fraction (zstd), `zramctl` to check ratio
        memoryPercent = lib.mkDefault 80;
      };

      # zram sysctl tuning: https://redirect.github.com/pop-os/default-settings/pull/163
      boot.kernel.sysctl = {
        "vm.swappiness" = lib.mkDefault 100;
        "vm.watermark_scale_factor" = lib.mkDefault 125;
        "vm.page-cluster" = lib.mkDefault 0;
      };
    };
}
