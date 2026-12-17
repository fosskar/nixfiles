{ nixfiles, ... }:
{
  nixfiles.hosts.nixbox = {
    lan = "192.168.20.200";

    profiles = [ nixfiles.profiles.server ];

    features = [
      nixfiles.features.zfs
      nixfiles.features.preservation
      nixfiles.features.grub
      nixfiles.features.amd-cpu
      nixfiles.features.nvidia-gpu
      nixfiles.features.tuned-server-powersave
      nixfiles.features.hd-idle
      nixfiles.features.podman
      nixfiles.features.talos-vm
      nixfiles.features.mcp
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
    ];

    nixos =
      { lib, pkgs, ... }:
      {
        imports = [
          ./disk-power.nix
          ./networking.nix
        ];

        services.borgbackup.jobs.storagebox.prune.keep = lib.mkForce {
          within = "1d";
          daily = 3;
          weekly = 2;
          monthly = 0;
        };

        # leave RAM headroom for llama-cpp (~21 GiB MoE experts) and avoid fragmentation
        nixfiles.zfs.arcMaxBytes = 8 * 1024 * 1024 * 1024;

        nixfiles.mcpOpencloud.accounts = {
          hermes = "simon";
          hermina = "hermina";
        };

        environment.systemPackages = [
          pkgs.ipmitool
        ];
      };
  };
}
