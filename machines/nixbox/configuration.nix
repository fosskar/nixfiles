{
  self,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    self.modules.nixos.arrStack
    self.modules.nixos.buzzRelay
    self.modules.nixos.caddy
    self.modules.nixos.matrix
    self.modules.nixos.matrixAlertHook
    self.modules.nixos.convertx
    self.modules.nixos.dawarich
    self.modules.nixos.opencloud
    self.modules.nixos.clamav
    self.modules.nixos.searxng
    self.modules.nixos.lldap
    self.modules.nixos.authelia
    self.modules.nixos.tinyauth
    self.modules.nixos.kanidm
    self.modules.nixos.nixbotOidc
    self.modules.nixos.immich
    self.modules.nixos.llamaCpp
    self.modules.nixos.itTools
    self.modules.nixos.vaultwarden
    self.modules.nixos.bentopdf
    self.modules.nixos.photocraft
    self.modules.nixos.vectorcraft
    self.modules.nixos.pdfcraft
    self.modules.nixos.protomaps
    self.modules.nixos.grub
    self.modules.nixos.nvidiaGpu
    self.modules.nixos.amdCpu
    self.modules.nixos.tunedServerPowersave
    self.modules.nixos.hdIdle
    self.modules.nixos.postgresql
    self.modules.nixos.podman
    self.modules.nixos.homepage
    self.modules.nixos.homeAssistantProxy
    self.modules.nixos.smtp
    self.modules.nixos.gatus
    self.modules.nixos.msmtp
    self.modules.nixos.miniflux
    self.modules.nixos.netbirdAuthelia
    self.modules.nixos.website
    self.modules.nixos.vdirsyncer
    self.modules.nixos.talosVm
    self.modules.nixos.kiwix
    self.modules.nixos.microbin
    self.modules.nixos.larapaper
    self.modules.nixos.silo
    self.modules.nixos.sttServer
    self.modules.nixos.ttsServer
    self.modules.nixos.meilisearch
    self.modules.nixos.mcp
    self.modules.nixos.routerMonitoring
    ./disk-power.nix
    ./networking.nix
  ];

  services = {
    borgbackup.jobs.storagebox.prune.keep = lib.mkForce {
      within = "1d";
      daily = 3;
      weekly = 2;
      monthly = 0;
    };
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

}
