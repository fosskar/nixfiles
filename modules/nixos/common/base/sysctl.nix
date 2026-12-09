{
  flake.modules.nixos.base =
    { lib, ... }:
    {
      boot.kernel.sysctl = {
        "kernel.sysrq" = lib.mkForce 0;
        "kernel.kptr_restrict" = 2;
        "kernel.dmesg_restrict" = 1;
        "fs.protected_fifos" = 2;
        "fs.protected_regular" = 2;
        "fs.suid_dumpable" = 0;
        "fs.protected_symlinks" = 1;
        "fs.protected_hardlinks" = 1;
        "kernel.printk" = "3 3 3 3";
        "dev.tty.ldisc_autoload" = 0;
        "kernel.kexec_load_disabled" = 1;
        "vm.mmap_rnd_bits" = 32;
        "vm.mmap_min_addr" = 65536;

        "fs.file-max" = lib.mkDefault 2097152;
        "net.ipv4.tcp_fin_timeout" = lib.mkDefault 15;
        # wine/proton and elasticsearch need more than NixOS's 1048576 default
        "vm.max_map_count" = 2147483642;

        "net.ipv4.icmp_ignore_bogus_error_responses" = 1;
        "net.ipv4.conf.default.rp_filter" = 1;
        "net.ipv4.conf.all.rp_filter" = 1;
        "net.ipv4.conf.all.accept_source_route" = 0;
        "net.ipv6.conf.all.accept_source_route" = 0;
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
        "net.ipv4.icmp_echo_ignore_broadcasts" = 1;
        "net.ipv4.tcp_syncookies" = 1;

        "net.ipv4.tcp_congestion_control" = lib.mkDefault "bbr";
        # fq paces bbr per flow; openwrt shapes wan with cake
        "net.core.default_qdisc" = lib.mkDefault "fq";
        "net.core.netdev_budget" = lib.mkDefault 600;
        "net.ipv4.tcp_max_syn_backlog" = lib.mkDefault 8192;
        "net.core.optmem_max" = lib.mkDefault 65536;
        # caps explicit SO_RCVBUF/SO_SNDBUF (udp/quic); tcp autotunes via tcp_rmem/tcp_wmem
        "net.core.rmem_max" = lib.mkDefault 16777216;
        "net.core.wmem_max" = lib.mkDefault 16777216;
        "net.ipv4.tcp_wmem" = lib.mkDefault "4096 65536 16777216";
        "net.ipv4.udp_rmem_min" = lib.mkDefault 8192;
        "net.ipv4.udp_wmem_min" = lib.mkDefault 8192;
        "net.ipv4.tcp_mtu_probing" = lib.mkDefault 1;
      };
    };
}
