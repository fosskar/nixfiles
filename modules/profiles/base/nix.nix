{ inputs, ... }:
{
  nixfiles.profiles.base.nixos =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    {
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

          flake-registry = lib.mkDefault "${inputs.flake-registry}/flake-registry.json";

          nix-path = lib.mkDefault [ "nixpkgs=flake:nixpkgs" ];

          download-buffer-size = lib.mkDefault (256 * 1024 * 1024);

          warn-dirty = lib.mkDefault false;

          keep-going = lib.mkDefault true;

          # zfs already provides transactional consistency, skip redundant fsync
          fsync-metadata = lib.mkDefault ((config.fileSystems."/".fsType or "") != "zfs");
        };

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
