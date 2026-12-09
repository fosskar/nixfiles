{
  flake.modules.nixos.base =
    { lib, pkgs, ... }:
    {
      boot = {
        # the zfs module overrides this with the newest zfs-compatible kernel
        kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;

        kernelParams = [
          "randomize_kstack_offset=on"
          # ROP target; breaks very old binaries
          "vsyscall=none"
        ];

        blacklistedKernelModules = [
          "dccp"
          "sctp"
          "rds"
          "tipc"
          "n-hdlc"
          "ax25"
          "netrom"
          "x25"
          "rose"
          "af_802154"
          "appletalk"
          "psnap"
          "p8022"
          "p8023"
          "can"
          "atm"
          "esp4"
          "esp6"
          "rxrpc"
        ];
      };
    };
}
