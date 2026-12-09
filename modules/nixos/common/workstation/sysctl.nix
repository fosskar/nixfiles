{
  flake.modules.nixos.workstation = _: {
    boot.kernel.sysctl = {
      "vm.vfs_cache_pressure" = 50;
      "vm.dirty_bytes" = 268435456;
      "vm.dirty_background_bytes" = 67108864;
      "vm.dirty_writeback_centisecs" = 1500;
    };
  };
}
