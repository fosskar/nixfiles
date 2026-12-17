{ inputs, ... }:
{
  nixfiles.hosts.nixworker = {
    lan = "192.168.20.210";
    lanInterface = "enp5s0f0np0";

    profile = "server";

    features = {
      btrfs = true;
      systemd-boot = true;
      intel-gpu = true;
      tuned = "server-powersave";
      nix-access-tokens = true;
      immich-ml = true;
      llama-cpp-rpc-server = true;
      silo-transcode-node = true;
      nixbot = true;
      radicle-mirror = true;
      tangled-knot = true;
      tangled-mirror = true;
      postgresql = true;
      sand-server = true;
    };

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

    users.simon.profile = "workspace";
  };
}
