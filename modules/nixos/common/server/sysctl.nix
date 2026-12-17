{
  nixfiles.features.server.nixos =
    { config, lib, ... }:
    let
      redisEnabled = lib.any (s: s.enable) (lib.attrValues config.services.redis.servers);
    in
    {
      boot.kernel.sysctl = {
        "kernel.sysrq" = lib.mkForce 0;

        # allow Redis BGSAVE/BGREWRITEAOF fork() without ENOMEM under CoW
        "vm.overcommit_memory" = lib.mkIf redisEnabled (lib.mkDefault 1);

        "fs.inotify.max_user_watches" = lib.mkForce 1048576;
        "fs.inotify.max_queued_events" = 32768;

        # no blanket forwarding: netbird routingFeatures=server enables it where needed
        "net.ipv4.tcp_rfc1337" = 1;
        "net.ipv4.tcp_fastopen" = 3;
        "net.ipv4.tcp_slow_start_after_idle" = 0;
        "net.ipv4.tcp_fin_timeout" = lib.mkDefault 15;
        "net.ipv4.tcp_max_syn_backlog" = lib.mkDefault 8192;
      };
    };
}
