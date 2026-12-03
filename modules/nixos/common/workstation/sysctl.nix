{
  flake.modules.nixos.workstation = _: {
    boot.kernel.sysctl = {
      # lower vfs cache pressure - kernel less inclined to reclaim VFS cache
      # (do not set to 0, may cause OOM)
      "vm.vfs_cache_pressure" = 50;

      # dirty page writeback tuning for workstation I/O patterns
      "vm.dirty_bytes" = 268435456;
      "vm.dirty_background_bytes" = 67108864;
      "vm.dirty_writeback_centisecs" = 1500;
    };
  };
}
