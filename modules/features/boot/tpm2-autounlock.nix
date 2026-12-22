{
  nixfiles.features.tpm2-autounlock.nixos =
    {
      config,
      lib,
      pkgs,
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

      sortedEntries = lib.sort (a: b: a.serviceName < b.serviceName) (
        lib.mapAttrsToList (mp: fs: {
          mountPoint = mp;
          serviceName = "unlock-bcachefs-${utils.escapeSystemdPath mp}";
          device = parseTags (firstDevice fs);
        }) bcachefsBootFs
      );

      firstEntry = lib.head sortedEntries;
      firstUnlock = firstEntry.serviceName;
      device = firstEntry.device;

      credName = "bcachefs-unlock";
      espCredDir = "${config.boot.loader.efi.efiSysMountPoint}/loader/credentials";
      espCredPath = "${espCredDir}/${credName}.cred";

      enrollScript = pkgs.writeShellApplication {
        name = "bcachefs-tpm2-enroll";
        runtimeInputs = [
          config.systemd.package
          pkgs.coreutils
        ];
        text = ''
          if [ "$(id -u)" -ne 0 ]; then
            echo "error: must run as root" >&2
            exit 1
          fi

          if [ ! -e /dev/tpmrm0 ]; then
            echo "error: /dev/tpmrm0 not found" >&2
            exit 1
          fi

          if [ -t 0 ]; then
            IFS= read -rsp "bcachefs passphrase: " pass
            echo
          else
            IFS= read -r pass
          fi

          if [ -z "$pass" ]; then
            echo "error: passphrase must not be empty" >&2
            exit 1
          fi

          mkdir -p ${lib.escapeShellArg espCredDir}
          tmp="${espCredPath}.tmp"
          trap 'rm -f "$tmp"; unset pass' EXIT

          printf '%s' "$pass" | systemd-creds encrypt \
            --name=${credName} \
            --with-key=tpm2 \
            --tpm2-pcrs=7 \
            - "$tmp"

          systemd-creds decrypt --name=${credName} "$tmp" - >/dev/null
          mv -f "$tmp" ${lib.escapeShellArg espCredPath}
          echo "enrolled TPM2 PCR 7 credential at ${espCredPath}"
        '';
      };
    in
    lib.mkIf (sortedEntries != [ ]) {
      environment.systemPackages = [ enrollScript ];

      boot.initrd.systemd = {
        tpm2.enable = true;
        storePaths = [ "${config.boot.initrd.systemd.package}/bin/systemd-creds" ];

        services.${firstUnlock} = {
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
                if printf '%s\n' "$pass" | ${config.boot.bcachefs.package}/bin/bcachefs unlock "${device}"; then
                  unset pass
                  echo "unlocked ${firstEntry.mountPoint} using TPM2 credential"
                  exit 0
                fi
                unset pass
              fi
              echo "TPM2 unlock failed for ${firstEntry.mountPoint}, falling back to interactive passphrase..." >&2
            fi

            ${config.boot.initrd.systemd.package}/bin/systemd-ask-password --timeout=0 "enter passphrase for ${firstEntry.mountPoint}" | exec ${config.boot.bcachefs.package}/bin/bcachefs unlock "${device}"
          '';
        };
      };
    };
}
