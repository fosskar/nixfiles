_: {
  flake.modules."clan.service".snapshot-backup =
    { lib, ... }:
    {
      manifest.name = "snapshot-backup";
      manifest.description = "create filesystem snapshots for clan backup state";
      manifest.readme = builtins.readFile ./README.md;
      manifest.categories = [ "System" ];

      roles.client = {
        description = "machine exposing snapshot-backed state to backup providers";

        interface =
          { lib, ... }:
          {
            options = {
              folders = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                description = "live folders to snapshot before backup";
              };

              snapshotType = lib.mkOption {
                type = lib.types.enum [
                  "btrfs"
                  "zfs"
                ];
                description = "filesystem snapshot implementation";
              };
            };
          };

        perInstance =
          { settings, ... }:
          {
            nixosModule =
              { config, pkgs, ... }:
              let
                snapshotName = "borg-backup";
                # explicit mount avoids zfs_expire_snapshot automount expiry in borg's mount ns (openzfs#3512)
                mountRoot = "/run/snapshot-backup";
                # mount in host ns so mounts propagate into the backup unit's mount ns
                inHostNs = "${pkgs.util-linux}/bin/nsenter --mount=/proc/1/ns/mnt --";
                foldersArgs = lib.escapeShellArgs settings.folders;
                zfsBin = "${config.boot.zfs.package}/bin/zfs";
                btrfsBin = "${pkgs.btrfs-progs}/bin/btrfs";
                findmntBin = "${pkgs.util-linux}/bin/findmnt";
                mountpointBin = "${pkgs.util-linux}/bin/mountpoint";
                umountBin = "${pkgs.util-linux}/bin/umount";

                zfsCleanupHelper = ''
                  cleanup_zfs_snapshot() {
                    local dataset="$1" target="$2"
                    if ${inHostNs} ${mountpointBin} -q "$target"; then
                      echo "unmounting snapshot: $target"
                      ${inHostNs} ${umountBin} "$target" || return 1
                    fi
                    local snapshots
                    snapshots=$(${zfsBin} list -H -t snapshot -o name -d 1 "$dataset") || return 1
                    if printf '%s\n' "$snapshots" | grep -Fx -- "$dataset@${snapshotName}" >/dev/null; then
                      echo "destroying zfs snapshot: $dataset@${snapshotName}"
                      ${zfsBin} destroy "$dataset@${snapshotName}" || return 1
                    fi
                  }
                '';

                state =
                  if settings.snapshotType == "zfs" then
                    {
                      # borg strips everything left of /./, so archives keep the live path
                      folders = map (folder: "${mountRoot}/.${folder}") settings.folders;
                      preBackupScript = ''
                        ${zfsCleanupHelper}
                        fail=0
                        datasets=""
                        for folder in ${foldersArgs}; do
                          if ! dataset=$(${findmntBin} -n -t zfs -o SOURCE "$folder"); then
                            echo "error: $folder is not a mounted zfs dataset" >&2
                            fail=1
                            continue
                          fi
                          datasets="$datasets $dataset"
                        done
                        [ "$fail" -eq 0 ] || exit 1
                        # child dataset mountpoints appear empty in parent snapshots; require listing them
                        for dataset in $datasets; do
                          for child in $(${zfsBin} list -H -o name -t filesystem -d 1 "$dataset" | tail -n +2); do
                            case " $datasets " in
                              *" $child "*) ;;
                              *)
                                echo "error: $dataset has child dataset $child, which is not a backup folder; its data would be missing" >&2
                                fail=1
                                ;;
                            esac
                          done
                        done
                        [ "$fail" -eq 0 ] || exit 1
                        for folder in ${foldersArgs}; do
                          dataset=$(${findmntBin} -n -t zfs -o SOURCE "$folder")
                          target="${mountRoot}$folder"
                          cleanup_zfs_snapshot "$dataset" "$target"
                          echo "creating zfs snapshot: $dataset@${snapshotName}"
                          ${zfsBin} snapshot "$dataset@${snapshotName}"
                          ${inHostNs} ${pkgs.coreutils}/bin/mkdir -p "$target"
                          ${inHostNs} ${pkgs.util-linux}/bin/mount -t zfs -o ro "$dataset@${snapshotName}" "$target"
                        done
                      '';
                      postBackupScript = ''
                        ${zfsCleanupHelper}
                        fail=0
                        for folder in ${foldersArgs}; do
                          if ! dataset=$(${findmntBin} -n -t zfs -o SOURCE "$folder"); then
                            echo "error: $folder is not a mounted zfs dataset" >&2
                            fail=1
                            continue
                          fi
                          cleanup_zfs_snapshot "$dataset" "${mountRoot}$folder" || fail=1
                        done
                        exit "$fail"
                      '';
                    }
                  else
                    {
                      folders = map (folder: "${folder}/.${snapshotName}") settings.folders;
                      preBackupScript = ''
                        fail=0
                        for folder in ${foldersArgs}; do
                          if ! ${btrfsBin} subvolume show "$folder" &>/dev/null; then
                            echo "error: $folder is not a btrfs subvolume" >&2
                            fail=1
                          fi
                        done
                        [ "$fail" -eq 0 ] || exit 1
                        for folder in ${foldersArgs}; do
                          snapshot="$folder/.${snapshotName}"
                          if [ -d "$snapshot" ]; then
                            echo "deleting leftover btrfs snapshot: $snapshot"
                            ${btrfsBin} subvolume delete "$snapshot"
                          fi
                          echo "creating btrfs snapshot: $snapshot"
                          ${btrfsBin} subvolume snapshot -r "$folder" "$snapshot"
                          ${btrfsBin} subvolume show "$snapshot" >/dev/null
                        done
                      '';
                      postBackupScript = ''
                        fail=0
                        for folder in ${foldersArgs}; do
                          snapshot="$folder/.${snapshotName}"
                          if [ -d "$snapshot" ]; then
                            echo "deleting btrfs snapshot: $snapshot"
                            ${btrfsBin} subvolume delete "$snapshot" || fail=1
                          fi
                        done
                        exit "$fail"
                      '';
                    };
              in
              {
                # block clan restore; snapshot paths are read-only/virtual
                clan.core.state.snapshot-backup = state // {
                  preRestoreScript = ''
                    echo "error: clan backups restore cannot write into snapshot paths" >&2
                    echo "follow the manual procedure in modules/clan-services/snapshot-backup/README.md" >&2
                    exit 1
                  '';
                };
              };
          };
      };
    };
}
