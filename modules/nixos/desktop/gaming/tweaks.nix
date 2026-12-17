{
  nixfiles.features.gaming.nixos =
    { lib, config, ... }:
    {
      nix.settings = {
        substituters = [ "https://nix-gaming.cachix.org" ];
        trusted-public-keys = [
          "nix-gaming.cachix.org-1:nbjlureqMbRAxR1gJ/f3hxemL9svXaZF/Ees8vCUUs4="
        ];
      };

      boot.kernelModules =
        lib.optionals (lib.versionAtLeast config.boot.kernelPackages.kernel.version "6.14")
          [ "ntsync" ];

      boot.kernel.sysctl = {
        "kernel.sched_cfs_bandwidth_slice_us" = 3000;
        "vm.compaction_proactiveness" = 0;
        "vm.zone_reclaim_mode" = 0;
        "vm.page_lock_unfairness" = 1;
        "kernel.split_lock_mitigate" = 0;
      };

      services.udev.extraRules = ''
        # PS4 controller
        KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="054c", ATTRS{idProduct}=="05c4", MODE="0666"
        KERNEL=="hidraw*", SUBSYSTEM=="hidraw", KERNELS=="0005:054C:05C4.*", MODE="0666"
        KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="054c", ATTRS{idProduct}=="09cc", MODE="0666"
        KERNEL=="hidraw*", SUBSYSTEM=="hidraw", KERNELS=="0005:054C:09CC.*", MODE="0666"
      '';
    };
}
