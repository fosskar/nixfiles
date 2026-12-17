{ nixfiles, ... }:
{
  nixfiles.hosts.nixbox = {
    lan = "192.168.20.200";

    profiles = [ nixfiles.profiles.server ];

    features = [
      # leave RAM headroom for llama-cpp (~21 GiB MoE experts) and avoid fragmentation
      (nixfiles.features.zfs { arcMaxBytes = 8 * 1024 * 1024 * 1024; })
      nixfiles.features.preservation
      nixfiles.features.grub
      nixfiles.features.amd-cpu
      nixfiles.features.nvidia-gpu
      (nixfiles.features.tuned "server-powersave")
      nixfiles.features.hd-idle
      nixfiles.features.podman
      nixfiles.features.talos-vm
      (nixfiles.features.mcp {
        opencloudAccounts = {
          hermes = "simon";
          hermina = "hermina";
        };
      })
      nixfiles.features.arr-stack
      nixfiles.features.authelia
      nixfiles.features.bentopdf
      nixfiles.features.buzz-relay
      nixfiles.features.caddy
      nixfiles.features.clamav
      nixfiles.features.convertx
      nixfiles.features.dawarich
      nixfiles.features.gatus
      nixfiles.features.homepage
      nixfiles.features.immich
      nixfiles.features.it-tools
      nixfiles.features.kiwix
      nixfiles.features.larapaper
      nixfiles.features.llama-cpp
      nixfiles.features.lldap
      nixfiles.features.matrix
      nixfiles.features.matrix-alert-hook
      nixfiles.features.meilisearch
      nixfiles.features.microbin
      nixfiles.features.miniflux
      nixfiles.features.msmtp
      nixfiles.features.opencloud
      nixfiles.features.pocket-id
      nixfiles.features.postgresql
      nixfiles.features.protomaps
      nixfiles.features.router-monitoring
      nixfiles.features.searxng
      nixfiles.features.silo
      nixfiles.features.smtp
      nixfiles.features.stt-server
      nixfiles.features.tinyauth
      nixfiles.features.tts-server
      nixfiles.features.vaultwarden
      nixfiles.features.vdirsyncer
      nixfiles.features.website
      (nixfiles.features.static-lan { interface = "enp36s0f0np0"; })
    ];

    nixos =
      { lib, pkgs, ... }:
      {
        networking.hostId = "25e85037"; # zfs requires unique hostId

        # spare 1TB disk unused by zpool (so hd-idle ignores it); park after ~10min to save ~5W
        services.udev.extraRules = ''
          ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", ENV{ID_SERIAL_SHORT}=="Z9CBK75S", RUN+="${pkgs.hdparm}/bin/hdparm -S 120 /dev/%k"
        '';

        services.borgbackup.jobs.storagebox.prune.keep = lib.mkForce {
          within = "1d";
          daily = 3;
          weekly = 2;
          monthly = 0;
        };

        environment.systemPackages = [
          pkgs.ipmitool
        ];
      };
  };
}
