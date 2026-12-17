{
  nixfiles.profiles.base.nixos =
    { lib, ... }:
    {
      boot.kernel.sysctl = {
        "kernel.kptr_restrict" = 2;
        "fs.protected_fifos" = 2;
        "fs.protected_regular" = 2;
        "fs.suid_dumpable" = 0;
        "kernel.printk" = "3 3 3 3";
        "dev.tty.ldisc_autoload" = 0;
        "kernel.kexec_load_disabled" = 1;

        "net.ipv4.conf.all.send_redirects" = 0;
        "net.ipv4.conf.default.send_redirects" = 0;
        "net.ipv4.conf.all.accept_redirects" = 0;
        "net.ipv4.conf.default.accept_redirects" = 0;
        "net.ipv4.conf.all.secure_redirects" = 0;
        "net.ipv4.conf.default.secure_redirects" = 0;
        "net.ipv6.conf.all.accept_redirects" = 0;
        "net.ipv6.conf.default.accept_redirects" = 0;
        "net.ipv4.conf.all.log_martians" = 1;
        "net.ipv4.conf.default.log_martians" = 1;

        "net.ipv4.tcp_congestion_control" = lib.mkDefault "bbr";
        # fq paces bbr per flow; openwrt shapes wan with cake
        "net.core.default_qdisc" = lib.mkDefault "fq";
        # caps explicit SO_RCVBUF/SO_SNDBUF (udp/quic); tcp autotunes via tcp_rmem/tcp_wmem
        "net.core.rmem_max" = lib.mkDefault 16777216;
        "net.core.wmem_max" = lib.mkDefault 16777216;
        "net.ipv4.tcp_wmem" = lib.mkDefault "4096 65536 16777216";
        "net.ipv4.tcp_mtu_probing" = lib.mkDefault 1;
      };
    };
}
