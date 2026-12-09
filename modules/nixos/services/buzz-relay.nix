{
  flake.modules.nixos.buzzRelay =
    {
      config,
      flake-self,
      lib,
      ...
    }:
    let
      publicHost = "buzz.${flake-self.domains.public}";
      # "/" returns 404 on plain GET (nostr endpoint); probe /health locally
      listenUrl = "http://127.0.0.1:3010";
      healthUrl = "${listenUrl}/health";
    in
    {
      # restrict redis from 127.0.0.1:6380 to 0660 unix socket
      services.redis.servers.buzz = {
        port = lib.mkForce 0;
        bind = lib.mkForce null;
      };
      services.buzz-server.redisUrl = lib.mkForce "redis+unix://${config.services.redis.servers.buzz.unixSocket}";
      users.users.${config.services.buzz-server.user}.extraGroups = [
        config.services.redis.servers.buzz.group
      ];

      # register buzz-flake's db for clan dump/restore
      clan.core.postgresql.databases.buzz = {
        create.enable = false;
        restore.stopOnRestore = [
          "buzz-relay.service"
          "buzz-pair-relay.service"
          "redis-buzz.service"
        ];
      };

      services.homepage-dashboard.services = [
        {
          admin = [
            {
              Buzz = {
                href = "https://${publicHost}";
                icon = "mdi-forum";
                description = "relay";
                siteMonitor = healthUrl;
              };
            }
          ];
        }
      ];

      services.gatus.settings.endpoints = [
        {
          name = "Buzz Relay";
          url = "https://${publicHost}/health";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
      ];
    };
}
