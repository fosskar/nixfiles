{ inputs, nixfiles, ... }:
{
  nixfiles.hosts.nixworker = {
    lan = "192.168.20.210";

    profiles = [ nixfiles.profiles.server ];

    features = [
      nixfiles.features.btrfs
      nixfiles.features.systemd-boot
      nixfiles.features.intel-gpu
      (nixfiles.features.tuned "server-powersave")
      nixfiles.features.nix-access-tokens
      nixfiles.features.immich-ml
      nixfiles.features.llama-cpp-rpc-server
      nixfiles.features.silo-transcode-node
      nixfiles.features.nixbot
      nixfiles.features.radicle-mirror
      nixfiles.features.tangled-knot
      nixfiles.features.tangled-mirror
      nixfiles.features.postgresql
      nixfiles.features.sand-server
      (nixfiles.features.static-lan { interface = "enp5s0f0np0"; })
    ];

    # clan-services/niks3 server role runs on nixworker
    exports.grafana = [
      {
        dashboards = [
          {
            name = "niks3";
            folder = "Nix";
            options.path = inputs.niks3.dashboards.niks3;
          }
        ];
      }
    ];

    nixos =
      { inputs, ... }:
      {
        # raise i40e rx ring (512->2048) to prevent rx_missed_errors; repeat 99-default.link policies
        systemd.network.links."10-enp5s0f0np0" = {
          matchConfig.PermanentMACAddress = "38:05:25:30:7c:15";
          linkConfig = {
            NamePolicy = "keep kernel database onboard slot path";
            AlternativeNamesPolicy = "database onboard slot path mac";
            MACAddressPolicy = "persistent";
            RxBufferSize = 2048;
          };
        };

        srvos.boot.consoles = [ "tty0" ];

        nix.settings = {
          nix-path = [ "nixpkgs=${inputs.nixpkgs}" ];
          # shared builder for nixbox (cuda) and desktop (gaming)
          substituters = [
            "https://nix-gaming.cachix.org"
            "https://cache.nixos-cuda.org"
          ];
          trusted-public-keys = [
            "nix-gaming.cachix.org-1:nbjlureqMbRAxR1gJ/f3hxemL9svXaZF/Ees8vCUUs4="
            "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
          ];
        };

        # reap dead SSH clients in 90s so stale RemoteForward sockets don't hang relays
        services.openssh.settings = {
          ClientAliveInterval = 30;
          ClientAliveCountMax = 3;
        };

        programs.nix-ld.enable = true;

        boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

        # prioritize interactive SSH sessions over nixbot/remote builds under contention
        systemd.slices.user.sliceConfig = {
          CPUWeight = 1000;
          IOWeight = 1000;
        };
      };

    users.simon.profiles = [ nixfiles.users.simon.profiles.workspace ];
  };
}
