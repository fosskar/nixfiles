{
  nixfiles.features.base.nixos =
    { lib, pkgs, ... }:
    {
      # disables hibernation as side effect (hibernate-swapfile overrides this)
      security.protectKernelImage = lib.mkDefault true;

      boot = {
        # the zfs module overrides this with the newest zfs-compatible kernel
        kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;

        kernelParams = [
          # ROP target; breaks very old binaries
          "vsyscall=none"
        ];

        blacklistedKernelModules = [
          # uncommon network protocols
          "sctp"
          "rds"
          "tipc"
          "n-hdlc"
          "x25"
          "ieee802154_socket"
          "psnap"
          "p8022"
          "p8023"
          "can"
          "atm"
          "esp4"
          "esp6"
          "rxrpc"

          # obscure/legacy filesystems
          "adfs"
          "affs"
          "bfs"
          "befs"
          "cramfs"
          "hfs"
          "hfsplus"
          "hpfs"
          "jfs"
          "minix"
          "nilfs2"
          "omfs"
          "qnx4"
          "qnx6"
          "ufs"
        ];
      };
    };
}
