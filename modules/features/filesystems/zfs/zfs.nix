{
  nixfiles.features.zfs.configure =
    { arcMaxBytes }:
    {
      nixos.nixfiles.zfs.arcMaxBytes = arcMaxBytes;
    };

  nixfiles.features.zfs.nixos =
    {
      config,
      nixfiles,
      lib,
      pkgs,
      ...
    }:
    let
      zfsCompatibleKernelPackages = lib.filterAttrs (
        name: kernelPackages:
        (builtins.match "linux_[0-9]+_[0-9]+" name) != null
        && (builtins.tryEval kernelPackages).success
        && !(kernelPackages.${config.boot.zfs.package.kernelModuleAttribute}.meta.broken or false)
      ) pkgs.linuxKernel.packages;
      latestKernelPackage = lib.last (
        lib.sort (a: b: (lib.versionOlder a.kernel.version b.kernel.version)) (
          builtins.attrValues zfsCompatibleKernelPackages
        )
      );
    in
    {
      options.nixfiles.zfs.arcMaxBytes = lib.mkOption {
        type = lib.types.ints.positive;
        default = 16 * 1024 * 1024 * 1024;
        description = "maximum ZFS ARC size in bytes (`zfs.zfs_arc_max`)";
      };

      config = {
        boot = {
          kernelPackages = lib.mkIf (lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.zfs) latestKernelPackage;

          kernelParams = [
            "zfs.zfs_arc_max=${toString config.nixfiles.zfs.arcMaxBytes}"
          ];

          supportedFilesystems = [ "zfs" ];

          initrd.supportedFilesystems = [ "zfs" ];

          zfs = {
            package = lib.mkDefault pkgs.zfs_unstable;
            forceImportRoot = lib.mkDefault false;
          };
        };

        services.zfs = lib.mkIf config.boot.zfs.enabled {
          autoScrub.enable = lib.mkDefault true;
          trim.enable = lib.mkDefault true;
          # zed mail auto-enables when msmtp sendmail exists; only recipient is needed
          zed.settings = {
            ZED_EMAIL_ADDR = [ "zfs@${nixfiles.domains.local}" ];
            ZED_NOTIFY_VERBOSE = true;
          };
          # clan-core enables zfs-auto-snapshot without mkDefault; sanoid replaces it
          autoSnapshot.enable = lib.mkForce false;
        };

        # datasets opt in with services.sanoid.datasets.<name>.useTemplate = [ "standard" ]
        services.sanoid = lib.mkIf config.boot.zfs.enabled {
          enable = lib.mkDefault true;
          # periods left unset fall back to sanoid.defaults.conf (hourly 48, daily 90, monthly 6)
          templates.standard = {
            frequently = 0;
            hourly = 0;
            daily = 14;
            weekly = 4;
            monthly = 6;
            yearly = 0;
            autosnap = true;
            autoprune = true;
          };
        };

        environment.systemPackages = [ pkgs.zfs-prune-snapshots ];
      };
    };
}
