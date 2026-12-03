{
  flake.modules.nixos.base =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    {
      # srvos.common sets: channel.enable=false, trusted-users, optimise.automatic,
      # daemon CPU/IO sched, nix-daemon OOMScoreAdjust, nix-command/flakes,
      # builders-use-substitutes, connect-timeout, fallback, min-free/max-free

      nix = {
        package = lib.mkDefault pkgs.nixVersions.stable;

        settings = {
          experimental-features = [
            "fetch-closure"
            "blake3-hashes"
          ];

          allowed-users = lib.mkDefault [
            "root"
            "@wheel"
          ];

          flake-registry = lib.mkDefault "/etc/nix/registry.json";

          download-buffer-size = lib.mkDefault (256 * 1024 * 1024); # 256 MB

          warn-dirty = lib.mkDefault false;

          keep-going = lib.mkDefault true;

          # zfs already provides transactional consistency, skip redundant fsync
          fsync-metadata = lib.mkDefault ((config.fileSystems."/".fsType or "") != "zfs");
        };

        # disable if nh.clean or harmonia-gc is enabled (they handle gc instead)
        gc = {
          automatic = lib.mkDefault (
            !((config.programs.nh.clean.enable or false) || config.services.harmonia.gc.automatic)
          );
          options = lib.mkDefault "--delete-older-than 15d";
        };
      };

      # unroot result links older than 30 days; nix-store --gc only drops dangling ones
      systemd.timers.nix-cleanup-gcroots = {
        timerConfig = {
          OnCalendar = [ "weekly" ];
          Persistent = true;
        };
        wantedBy = [ "timers.target" ];
      };

      systemd.services.nix-cleanup-gcroots = {
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.findutils}/bin/find /nix/var/nix/gcroots/auto -type l -mtime +30 -delete";
        };
      };
    };
}
