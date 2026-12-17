{
  nixfiles.features.zfs.nixos =
    {
      config,
      lib,
      pkgs,
      utils,
      ...
    }:
    let
      datasets = config.nixfiles.zfs.datasets;
      poolOf = name: lib.head (lib.splitString "/" name);
      pools = lib.unique (map poolOf (lib.attrNames datasets));
      mounted = lib.filterAttrs (_: dataset: dataset.mountPoint != null) datasets;
      # initrd-imported pools have no stage-2 zfs-import unit
      rootPools = lib.unique (
        map (fs: poolOf fs.device) (
          lib.filter (fs: fs.fsType == "zfs" && utils.fsNeededForBoot fs) (lib.attrValues config.fileSystems)
        )
      );
    in
    {
      options.nixfiles.zfs.datasets = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { name, ... }:
            {
              options = {
                mountPoint = lib.mkOption {
                  type = lib.types.nullOr lib.types.str;
                  default = "/${name}";
                  description = ''
                    where the legacy-mountpoint dataset is mounted. null creates
                    the dataset with mountpoint=none and never mounts it.
                  '';
                };
                properties = lib.mkOption {
                  type = lib.types.attrsOf lib.types.str;
                  default = { };
                  example = {
                    compression = "zstd";
                    recordsize = "1M";
                  };
                  description = "zfs properties set on creation and re-applied on every boot.";
                };
              };
            }
          )
        );
        default = { };
        description = ''
          zfs datasets on data pools, keyed by dataset name, created with
          mountpoint=legacy and mounted via fileSystems. a dataset is only created
          when its mount point is missing or empty; existing data has to be
          migrated by hand. datasets are never destroyed, and removed properties
          are not reset.
        '';
      };

      config = {
        assertions = map (pool: {
          assertion = !(lib.elem pool rootPools);
          message = "nixfiles.zfs.datasets: ${pool} is imported in the initrd; declare its datasets with disko instead";
        }) pools;

        fileSystems = lib.mapAttrs' (
          name: dataset:
          lib.nameValuePair dataset.mountPoint {
            device = name;
            fsType = "zfs";
            # restore local-fs.target ordering dropped by nofail so tmpfiles/services see the mount
            options = [
              "nofail"
              "x-systemd.before=local-fs.target"
            ];
          }
        ) mounted;

        systemd.services = lib.mkMerge [
          # avoid restarting zfs-import on new datasets (would bounce all mounts on the pool)
          (lib.genAttrs (map (pool: "zfs-import-${pool}") pools) (_: {
            restartIfChanged = false;
          }))

          (lib.mapAttrs' (
            name: dataset:
            let
              mountUnit = "${utils.escapeSystemdPath dataset.mountPoint}.mount";
              importUnit = "zfs-import-${poolOf name}.service";
              properties = lib.mapAttrsToList (key: value: "${key}=${value}") dataset.properties;
              isMounted = dataset.mountPoint != null;
            in
            lib.nameValuePair "zfs-dataset-${utils.escapeSystemdPath name}" {
              description = "create zfs dataset ${name}";
              requires = [ importUnit ];
              after = [ importUnit ];
              # wants (not requires) avoids bouncing the mount on property changes; multi-user.target applies live
              wantedBy = lib.optional isMounted mountUnit ++ [ "multi-user.target" ];
              before = lib.optional isMounted mountUnit;
              stopIfChanged = false;
              # mount units precede local-fs.target, which DefaultDependencies would order after
              unitConfig = {
                DefaultDependencies = false;
              }
              // lib.optionalAttrs isMounted {
                RequiresMountsFor = [ (dirOf dataset.mountPoint) ];
              };
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
              };
              path = [
                config.boot.zfs.package
                pkgs.coreutils
                pkgs.gnugrep
              ];
              script = ''
                if zfs list -H -o name -t filesystem | grep -qFx ${lib.escapeShellArg name}; then
                  ${lib.optionalString (properties != [ ]) ''
                    zfs set ${lib.escapeShellArgs properties} ${lib.escapeShellArg name}
                  ''}
                  exit 0
                fi
              ''
              + lib.optionalString isMounted ''
                mountPoint=${lib.escapeShellArg dataset.mountPoint}
                # the new dataset would hide data written into the parent
                if [ -d "$mountPoint" ] && [ -n "$(ls -A "$mountPoint")" ]; then
                  echo "$mountPoint is not empty; migrate it into ${name} by hand" >&2
                  exit 1
                fi
              ''
              + ''
                zfs create -o mountpoint=${if isMounted then "legacy" else "none"} ${
                  lib.concatMapStringsSep " " (property: "-o ${lib.escapeShellArg property}") properties
                } ${lib.escapeShellArg name}
              '';
            }
          ) datasets)
        ];
      };
    };
}
