{ config, nixfiles, ... }:
let
  legacy = config.flake.modules.nixos;
in
{
  nixfiles.hosts.nixbox = {
    lan = "192.168.20.200";

    features = [
      nixfiles.features.serverProfile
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
      nixfiles.features.convertx
    ];

    nixos =
      { lib, pkgs, ... }:
      {
        imports = [
          legacy.arrStack
          legacy.buzzRelay
          legacy.caddy
          legacy.matrix
          legacy.matrixAlertHook
          legacy.dawarich
          legacy.opencloud
          legacy.clamav
          legacy.searxng
          legacy.lldap
          legacy.authelia
          legacy.tinyauth
          legacy.nixbotOidc
          legacy.immich
          legacy.llamaCpp
          legacy.itTools
          legacy.vaultwarden
          legacy.bentopdf
          legacy.protomaps
          legacy.postgresql
          legacy.homepage
          legacy.homeAssistantProxy
          legacy.smtp
          legacy.gatus
          legacy.msmtp
          legacy.miniflux
          legacy.netbirdAuthelia
          legacy.website
          legacy.vdirsyncer
          legacy.kiwix
          legacy.microbin
          legacy.larapaper
          legacy.silo
          legacy.sttServer
          legacy.ttsServer
          legacy.meilisearch
          legacy.routerMonitoring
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
