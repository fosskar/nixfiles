{ nixfiles, ... }:
{
  nixfiles.hosts.nixbox = {
    lan = "192.168.20.200";

    profiles = [ nixfiles.profiles.server ];

    features = [
      nixfiles.features.zfs
      nixfiles.features.preservation
      nixfiles.features.grub
      nixfiles.features.amdCpu
      nixfiles.features.nvidiaGpu
      nixfiles.features.tunedServerPowersave
      nixfiles.features.hdIdle
      nixfiles.features.podman
      nixfiles.features.talosVm
      nixfiles.features.mcp
      nixfiles.features.arrStack
      nixfiles.features.authelia
      nixfiles.features.bentopdf
      nixfiles.features.buzzRelay
      nixfiles.features.caddy
      nixfiles.features.clamav
      nixfiles.features.convertx
      nixfiles.features.dawarich
      nixfiles.features.gatus
      nixfiles.features.homeAssistantProxy
      nixfiles.features.homepage
      nixfiles.features.immich
      nixfiles.features.itTools
      nixfiles.features.kiwix
      nixfiles.features.larapaper
      nixfiles.features.llamaCpp
      nixfiles.features.lldap
      nixfiles.features.matrix
      nixfiles.features.matrixAlertHook
      nixfiles.features.meilisearch
      nixfiles.features.microbin
      nixfiles.features.miniflux
      nixfiles.features.msmtp
      nixfiles.features.netbirdAuthelia
      nixfiles.features.nixbotOidc
      nixfiles.features.opencloud
      nixfiles.features.postgresql
      nixfiles.features.protomaps
      nixfiles.features.routerMonitoring
      nixfiles.features.searxng
      nixfiles.features.silo
      nixfiles.features.smtp
      nixfiles.features.sttServer
      nixfiles.features.tinyauth
      nixfiles.features.ttsServer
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
