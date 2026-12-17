{
  nixfiles.features.btrfs.nixos = {
    boot = {
      supportedFilesystems = [ "btrfs" ];
      initrd.supportedFilesystems = [ "btrfs" ];
    };

    services.btrfs.autoScrub.enable = true;
  };
}
