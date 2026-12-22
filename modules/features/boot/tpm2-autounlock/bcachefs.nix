{
  nixfiles.features.tpm2-autounlock.nixos =
    {
      config,
      lib,
      utils,
      ...
    }:
    let
      bcachefsBootFs = lib.filterAttrs (
        _: fs: fs.fsType == "bcachefs" && utils.fsNeededForBoot fs
      ) config.fileSystems;

      firstDevice = fs: lib.head (lib.splitString ":" fs.device);

      parseTags =
        device:
        if lib.hasPrefix "LABEL=" device then
          "/dev/disk/by-label/" + lib.removePrefix "LABEL=" device
        else if lib.hasPrefix "UUID=" device then
          "/dev/disk/by-uuid/" + lib.removePrefix "UUID=" device
        else if lib.hasPrefix "PARTLABEL=" device then
          "/dev/disk/by-partlabel/" + lib.removePrefix "PARTLABEL=" device
        else if lib.hasPrefix "PARTUUID=" device then
          "/dev/disk/by-partuuid/" + lib.removePrefix "PARTUUID=" device
        else if lib.hasPrefix "ID=" device then
          "/dev/disk/by-id/" + lib.removePrefix "ID=" device
        else
          device;

      entries = lib.mapAttrsToList (mp: fs: {
        mountPoint = mp;
        serviceName = "unlock-bcachefs-${utils.escapeSystemdPath mp}";
        rawDevice = firstDevice fs;
        device = parseTags (firstDevice fs);
      }) bcachefsBootFs;

      firstEntries = map (
        group: lib.head (lib.sort (a: b: a.serviceName < b.serviceName) group)
      ) (lib.attrValues (lib.groupBy (e: e.rawDevice) entries));

      credNameFor =
        entry:
        if entry.mountPoint == "/" then
          "bcachefs-unlock"
        else
          "bcachefs-unlock-${utils.escapeSystemdPath entry.mountPoint}";

      mkUnlockService =
        entry:
        let
          credName = credNameFor entry;
        in
        lib.nameValuePair entry.serviceName {
          wants = [ "tpm2.target" ];
          after = [ "tpm2.target" ];
          script = lib.mkForce ''
            set -eu
            cred=""
            for candidate in \
              "/run/credentials/@encrypted/${credName}" \
              "/.extra/global_credentials/${credName}.cred"
            do
              if [ -f "$candidate" ]; then
                cred="$candidate"
                break
              fi
            done

            if [ -n "$cred" ]; then
              if pass=$(${config.boot.initrd.systemd.package}/bin/systemd-creds decrypt --name=${credName} "$cred" -) && [ -n "$pass" ]; then
                if printf '%s\n' "$pass" | ${config.boot.bcachefs.package}/bin/bcachefs unlock "${entry.device}"; then
                  unset pass
                  echo "unlocked ${entry.mountPoint} using TPM2 credential"
                  exit 0
                fi
                unset pass
              fi
              echo "TPM2 unlock failed for ${entry.mountPoint}, falling back to interactive passphrase..." >&2
            fi

            ${config.boot.initrd.systemd.package}/bin/systemd-ask-password --timeout=0 "enter passphrase for ${entry.mountPoint}" | exec ${config.boot.bcachefs.package}/bin/bcachefs unlock "${entry.device}"
          '';
        };
    in
    lib.mkIf (firstEntries != [ ]) {
      boot.initrd.systemd = {
        storePaths = [ "${config.boot.initrd.systemd.package}/bin/systemd-creds" ];
        services = lib.listToAttrs (map mkUnlockService firstEntries);
      };
    };
}
