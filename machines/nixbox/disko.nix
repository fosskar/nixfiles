{
  config,
  lib,
  preservationDiskoPostMountHook,
  ...
}:
{
  preservation.rollback = {
    dataset = "znixos/root";
    poolImportService = "zfs-import-znixos.service";
  };

  boot = {
    loader.grub.mirroredBoots = [
      {
        devices = [ "nodev" ];
        path = "/boot";
      }
      {
        devices = [ "nodev" ];
        path = "/boot-fallback";
      }
    ];
    # tank is managed outside disko; local.zfs.datasets creates its mount units
  };

  services.sanoid.datasets = {
    "tank/backup".useTemplate = [ "standard" ];
    # rarely changes and cannot be downloaded again; a year of monthlies costs almost nothing
    "tank/media/music" = {
      useTemplate = [ "standard" ];
      monthly = 12;
    };
    # victoriametrics/victorialogs rewrite ~6G/day here; keep snapshot history short
    "znixos/persist" = {
      useTemplate = [ "standard" ];
      hourly = 24;
      daily = 7;
      weekly = 2;
      monthly = 0;
    };
  };

  local.zfs.datasets = {
    "tank" = { };
    "tank/backup" = { };
    # only holds the per-app datasets, which set their own snapshot policy
    "tank/apps" = { };
    # garage layout capacity isn't enforced on disk; ZFS TiB vs garage TB leaves ~10% headroom
    "tank/apps/garage".properties = {
      recordsize = "1M";
      refquota = (lib.head config.services.garage.settings.data_dir).capacity;
    };
    # replaceable media; quota prevents runaway downloads from filling tank
    "tank/media".properties.refquota = "4T";
    "tank/media/music" = { };
    # never mounted; holds space back so a full pool can still be cleaned up
    "tank/reserved" = {
      mountPoint = null;
      properties = {
        canmount = "off";
        refreservation = "500G";
      };
    };
    # protomaps planet download (~140G), rebuildable
    "tank/scratch".properties = {
      recordsize = "1M";
      refquota = "200G";
    };
  };

  disko.devices = {
    disk = {
      "optane1" = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-INTEL_MEMPEK1J016GA_PHBT83620341016N";
        content = {
          type = "gpt";
          partitions = {
            "esp" = {
              size = "1G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            "slog" = {
              size = "100%";
              type = "BF01";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      };
      "optane2" = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-INTEL_MEMPEK1J016GA_PHBT836304CV016N";
        content = {
          type = "gpt";
          partitions = {
            "esp" = {
              size = "1G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot-fallback";
                mountOptions = [ "umask=0077" ];
              };
            };
            "slog" = {
              size = "100%";
              type = "BF01";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      };

      "flash1" = {
        type = "disk";
        device = "/dev/disk/by-id/ata-KINGSTON_SEDC600M960G_50026B768755993B";
        content = {
          type = "gpt";
          partitions = {
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "znixos";
              };
            };
          };
        };
      };

      "flash2" = {
        type = "disk";
        device = "/dev/disk/by-id/ata-KINGSTON_SEDC600M960G_50026B7687522C31";
        content = {
          type = "gpt";
          partitions = {
            "zfs" = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "znixos";
              };
            };
          };
        };
      };
    };

    "zpool" = {
      znixos = {
        type = "zpool";
        mode = "mirror";
        options = {
          ashift = "12";
          autotrim = "on";
        };
        rootFsOptions = {
          compression = "zstd";
          acltype = "posixacl";
          mountpoint = "none";
        };
        datasets = {
          "root" = {
            type = "zfs_fs";
            options.mountpoint = "legacy";
            mountpoint = "/";
            postCreateHook = "zfs snapshot znixos/root@blank";
          };
          "nix" = {
            type = "zfs_fs";
            options.mountpoint = "legacy";
            mountpoint = "/nix";
          };
          "persist" = {
            type = "zfs_fs";
            options.mountpoint = "legacy";
            mountpoint = "/persist";
            postMountHook = preservationDiskoPostMountHook;
          };
          "garage-meta" = {
            type = "zfs_fs";
            options = {
              mountpoint = "legacy";
              recordsize = "16K";
              compression = "lz4";
              atime = "off";
              logbias = "throughput";
            };
            mountpoint = "/var/lib/garage-meta";
          };
          "reserved" = {
            type = "zfs_fs";
            options = {
              mountpoint = "none";
              refreservation = "20G";
            };
          };
        };
      };
    };
  };
}
