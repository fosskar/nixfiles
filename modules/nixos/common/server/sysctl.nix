{
  flake.modules.nixos.server =
    { config, lib, ... }:
    let
      redisEnabled = lib.any (s: s.enable) (lib.attrValues config.services.redis.servers);
    in
    {
      boot.kernel.sysctl = {
        # allow Redis BGSAVE/BGREWRITEAOF fork() without ENOMEM under CoW
        "vm.overcommit_memory" = lib.mkIf redisEnabled (lib.mkDefault 1);

        # higher inotify limits for servers
        "fs.inotify.max_user_watches" = lib.mkForce 1048576;
        "fs.inotify.max_user_instances" = lib.mkForce 1024;
        "fs.inotify.max_queued_events" = lib.mkForce 32768;

        # no blanket forwarding: netbird routingFeatures=server enables it where needed

        # additional TCP hardening for servers
        "net.ipv4.tcp_rfc1337" = 1;

        # TCP Fast Open enabled for servers (incoming and outgoing)
        "net.ipv4.tcp_fastopen" = 3;

        # server-specific network buffers
        "net.core.somaxconn" = 32768;
        "net.ipv4.ip_local_port_range" = "32768 65535";
        "net.ipv4.tcp_max_tw_buckets" = 2000000;
        "net.ipv4.tcp_slow_start_after_idle" = 0;
        "net.ipv4.tcp_tw_reuse" = 1;

        # connection tracking
        "net.netfilter.nf_conntrack_generic_timeout" = 60;
        "net.netfilter.nf_conntrack_max" = 1048576;

        # neighbor cache
        "net.ipv4.neigh.default.gc_thresh1" = 4096;
        "net.ipv4.neigh.default.gc_thresh2" = 6144;
        "net.ipv4.neigh.default.gc_thresh3" = 8192;
        "net.ipv4.neigh.default.gc_interval" = 60;
        "net.ipv4.neigh.default.gc_stale_time" = 120;
      };
    };
}
