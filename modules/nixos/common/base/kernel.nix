{
  flake.modules.nixos.base =
    { lib, pkgs, ... }:
    {
      boot = {
        # the zfs module overrides this with the newest zfs-compatible kernel
        kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;

        kernelParams = [
          # make stack-based attacks on the kernel harder
          "randomize_kstack_offset=on"

          # obsolete fixed-address syscalls, ROP target; breaks very old binaries
          "vsyscall=none"
        ];

        # obscure network protocols nobody uses
        blacklistedKernelModules = [
          "dccp" # Datagram Congestion Control Protocol
          "sctp" # Stream Control Transmission Protocol
          "rds" # Reliable Datagram Sockets
          "tipc" # Transparent Inter-Process Communication
          "n-hdlc" # High-level Data Link Control
          "ax25" # Amateur X.25
          "netrom" # NetRom
          "x25" # X.25
          "rose" # ROSE
          "af_802154" # IEEE 802.15.4
          "appletalk" # Appletalk
          "psnap" # Subnetwork Access Protocol
          "p8022" # IEEE 802.3
          "p8023" # Novell raw IEEE 802.3
          "can" # Controller Area Network
          "atm" # ATM
          "esp4" # IPsec ESP over IPv4
          "esp6" # IPsec ESP over IPv6
          "rxrpc" # AF_RXRPC
        ];
      };
    };
}
