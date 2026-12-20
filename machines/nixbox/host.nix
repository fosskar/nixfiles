{
  nixfiles.hosts.nixbox = {
    lan = "192.168.20.200";
    lanInterface = "enp36s0f0np0";

    profile = "server";

    features = {
      # leave RAM headroom for llama-cpp (~21 GiB MoE experts) and avoid fragmentation
      zfs.arcMaxBytes = 8 * 1024 * 1024 * 1024;
      preservation = true;
      grub = true;
      cpu.amd = true;
      gpu.nvidia = true;
      power.tuned = "server-powersave";
      hd-idle = true;
      podman = true;
      talos-vm = true;
      mcp = {
        grafana = true;
        opencloud.accounts = {
          hermes = "simon";
          hermina = "hermina";
        };
      };
      arr-stack = true;
      authelia = true;
      bentopdf = true;
      buzz-relay = true;
      caddy = true;
      clamav = true;
      convertx = true;
      dawarich = true;
      gatus = true;
      homepage = true;
      immich = true;
      it-tools = true;
      kiwix = true;
      larapaper = true;
      llama-cpp = true;
      lldap = true;
      matrix = {
        enable = true;
        alert-hook = true;
      };
      meilisearch = true;
      microbin = true;
      miniflux = true;
      msmtp = true;
      opencloud = true;
      pocket-id = true;
      postgresql = true;
      protomaps = true;
      router-monitoring = true;
      searxng = true;
      silo = true;
      smtp = true;
      stt-server = true;
      tinyauth = true;
      tts-server = true;
      vaultwarden = true;
      vdirsyncer = true;
      website = true;
    };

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
