{
  flake.modules.nixos.base =
    { lib, ... }:
    {
      # compressed swap in RAM: https://www.kernel.org/doc/Documentation/blockdev/zram.txt
      zramSwap = {
        enable = lib.mkDefault true;
        # uncompressed cap; actual RAM use is a fraction (zstd), `zramctl` to check ratio
        memoryPercent = lib.mkDefault 80;
      };

      # zram sysctl tuning: https://redirect.github.com/pop-os/default-settings/pull/163
      boot.kernel.sysctl = {
        # zram is cheap, prefer swap over killing processes
        "vm.swappiness" = lib.mkDefault 100;
        # wake kswapd earlier
        "vm.watermark_scale_factor" = lib.mkDefault 125;
        # zram is in memory, no readahead needed
        "vm.page-cluster" = lib.mkDefault 0;
      };
    };
}
