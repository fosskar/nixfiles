{
  nixfiles.features.zfs.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      zfs = lib.getExe' config.boot.zfs.package "zfs";
      keep = 3;
    in
    {
      # snapshot sanoid datasets pre-switch (keep 3, warn-only); /run marker deduplicates boot+switch
      system.preSwitchChecks.zfs-snapshot =
        lib.mkIf (config.boot.zfs.enabled && config.services.sanoid.enable)
          ''
            case "$2" in
              switch | boot | test)
                marker=/run/zfs-preswitch-snapshot
                if [ -e "$marker" ] && [ "$(< "$marker")" = "$1" ]; then
                  exit 0
                fi
                failed=
                stamp=$(${pkgs.coreutils}/bin/date -u +%Y-%m-%d_%H:%M:%S)
                for dataset in ${lib.escapeShellArgs (lib.attrNames config.services.sanoid.datasets)}; do
                  if ! ${zfs} snapshot "$dataset@preswitch_$stamp"; then
                    echo "warning: zfs snapshot $dataset@preswitch_$stamp failed" >&2
                    failed=1
                    continue
                  fi
                  if ! old=$(${zfs} list -H -t snapshot -o name -s creation -d 1 "$dataset" \
                    | ${pkgs.gnugrep}/bin/grep -F "$dataset@preswitch_" \
                    | ${pkgs.coreutils}/bin/head -n -${toString keep}); then
                    echo "warning: listing preswitch snapshots of $dataset failed" >&2
                    continue
                  fi
                  for snapshot in $old; do
                    if ! ${zfs} destroy "$snapshot"; then
                      echo "warning: zfs destroy $snapshot failed" >&2
                    fi
                  done
                done
                if [ -z "$failed" ]; then
                  echo "$1" > "$marker"
                fi
                ;;
            esac
          '';
    };
}
