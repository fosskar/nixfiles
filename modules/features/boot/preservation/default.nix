{ nixfiles, ... }:
{
  nixfiles.features.preservation = {
    includes = [
      nixfiles.features.preservationRollbackBtrfs
      nixfiles.features.preservationRollbackZfs
      nixfiles.features.preservationRollbackBcachefs
    ];
    nixos =
      {
        config,
        lib,
        inputs,
        options,
        utils,
        ...
      }:
      let
        cfg = config.preservation;

        toPreservationDir =
          d:
          let
            base = if builtins.isString d then { directory = d; } else d;
          in
          { how = "bindmount"; } // base;

        persistPath = "/persist";

        preserveCfg = config.preservation.preserveAt.${persistPath};

        getDirPath = d: if builtins.isString d then d else d.directory or "";
        getFilePath = f: if builtins.isString f then f else f.file or "";

        allPersistDirs = map getDirPath preserveCfg.directories;
        fileParentDirs = map (f: dirOf (getFilePath f)) preserveCfg.files;

        installDirs = lib.unique (lib.sort (a: b: a < b) (allPersistDirs ++ fileParentDirs));

        mountPoint = config.disko.rootMountPoint or "/mnt";
      in
      {
        imports = [
          inputs.preservation.nixosModules.preservation
        ];

        options.preservation = {
          rollback = {
            type = lib.mkOption {
              type = lib.types.enum [
                "zfs"
                "btrfs"
                "bcachefs"
                "none"
              ];
              default = "none";
              description = ''
                filesystem type for rollback. auto-derived from the
                fsType of `/` (btrfs/zfs/bcachefs); set explicitly to
                "none" to disable rollback on a supported filesystem.
              '';
            };

            dataset = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "zfs dataset to rollback (required for zfs)";
            };
            snapshot = lib.mkOption {
              type = lib.types.str;
              default = "blank";
              description = "zfs snapshot name to rollback to";
            };
            poolImportService = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "zfs import service to wait for (required for zfs)";
            };

            deviceLabel = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "label of the btrfs root device (required for btrfs)";
            };

            partLabel = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "GPT partition label of bcachefs device. Auto-derived from disko if not set.";
            };

            subvolume = lib.mkOption {
              type = lib.types.str;
              default = "@root";
              description = "name of root subvolume";
            };
            retentionDays = lib.mkOption {
              type = lib.types.int;
              default = 30;
              description = "days to keep old root backups";
            };
          };
        };

        config = {
          preservation.rollback.type =
            let
              rootFsType = config.fileSystems."/".fsType or null;
            in
            lib.mkDefault (
              if rootFsType == "btrfs" || rootFsType == "zfs" || rootFsType == "bcachefs" then
                rootFsType
              else
                "none"
            );

          assertions = [
            {
              assertion = cfg.rollback.type != "zfs" || cfg.rollback.dataset != null;
              message = "preservation.rollback.dataset must be set when type is 'zfs'";
            }
            {
              assertion = cfg.rollback.type != "zfs" || cfg.rollback.poolImportService != null;
              message = "preservation.rollback.poolImportService must be set when type is 'zfs'";
            }
            {
              assertion = cfg.rollback.type != "btrfs" || cfg.rollback.deviceLabel != null;
              message = "preservation.rollback.deviceLabel must be set when type is 'btrfs'";
            }
          ];

          # userborn mutableUsers=false ro-guards fail umount on /var/lib/nixos bind-mount (EBUSY)
          users.mutableUsers = lib.mkIf config.services.userborn.enable (lib.mkForce true);

          fileSystems.${persistPath}.neededForBoot = true;

          # initrd mounts lose x-initrd.mount after switch-root (zfs/bind), causing shutdown cycles
          systemd.units = lib.listToAttrs (
            map
              (
                path:
                lib.nameValuePair "${utils.escapeSystemdPath path}.mount" {
                  overrideStrategy = "asDropin";
                  text = ''
                    [Unit]
                    DefaultDependencies=no
                  '';
                }
              )
              (
                [ persistPath ]
                ++ map getDirPath (lib.filter (d: d.inInitrd && d.how == "bindmount") preserveCfg.directories)
                ++ map getFilePath (lib.filter (f: f.inInitrd && f.how == "bindmount") preserveCfg.files)
              )
          );

          _module.args.preservationDiskoPostMountHook = lib.concatStringsSep "\n" (
            [ "# pre-create persistent directories for fresh install" ]
            ++ map (
              dir:
              let
                needsChmod = dir == "/var/lib/private";
                mkdirCmd = "mkdir -p ${mountPoint}${persistPath}${dir}";
                chmodCmd = lib.optionalString needsChmod " && chmod 0700 ${mountPoint}${persistPath}${dir}";
              in
              mkdirCmd + chmodCmd
            ) installDirs
          );

          preservation = {
            enable = true;

            preserveAt.${persistPath} = {
              directories =
                map toPreservationDir (
                  [
                    # blanket persist; trade-off: state of removed services lingers in /persist
                    "/var/cache"
                    "/var/lib"
                    "/var/lib/nixos"
                    "/var/lib/systemd"
                    "/var/log"
                  ]
                  ++ lib.optional config.networking.networkmanager.enable "/var/lib/NetworkManager"
                  ++ lib.optional (
                    (config.networking.wireless.iwd.enable or false)
                    || (
                      config.networking.networkmanager.enable && config.networking.networkmanager.wifi.backend == "iwd"
                    )
                  ) "/var/lib/iwd"
                  ++ lib.optional config.hardware.bluetooth.enable "/var/lib/bluetooth"
                  ++ lib.optional config.services.fprintd.enable "/var/lib/fprint"
                  ++ lib.optional (
                    (lib.hasAttrByPath [ "boot" "lanzaboote" "enable" ] options) && config.boot.lanzaboote.enable
                  ) config.boot.lanzaboote.pkiBundle
                )
                # clan's age secret store; with a read-only /etc the mount point would not exist
                ++ lib.optional (config.clan.core.vars.settings.secretStore == "age") {
                  directory = "/etc/secret-vars";
                  how = "bindmount";
                  inInitrd = true;
                }
                ++ lib.optional (config.clan.core.vars.settings.secretStore == "secret-bunker") {
                  directory = "/var/lib/bunker-creds";
                  mode = "0700";
                  how = "bindmount";
                  inInitrd = true;
                };

              # clan machine-id is store-provided + kernel cmdline, no persistence needed
              files =
                lib.optional (!(config.clan.core.settings.machine-id.enable or false)) {
                  file = "/etc/machine-id";
                  how = "symlink";
                  inInitrd = true;
                  createLinkTarget = true;
                }
                # zfs rewrites zpool.cache in place (spa_config_write), so symlink survives
                ++ lib.optional config.boot.zfs.enabled {
                  file = "/etc/zfs/zpool.cache";
                  how = "symlink";
                  inInitrd = true;
                  createLinkTarget = true;
                };
            };
          };
        };
      };
  };
}
