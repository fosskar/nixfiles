{
  nixfiles.features.tpm2-autounlock.nixos =
    {
      config,
      lib,
      utils,
      ...
    }:
    let
      hasBcachefs = lib.any (fs: fs.fsType == "bcachefs" && utils.fsNeededForBoot fs) (
        lib.attrValues config.fileSystems
      );
    in
    lib.mkIf hasBcachefs {
      boot.initrd.systemd.storePaths = [ "${config.boot.initrd.systemd.package}/bin/systemd-creds" ];

      local.bcachefs.unlockProviders = [
        {
          name = "tpm2";
          priority = 10;
          wants = [ "tpm2.target" ];
          after = [ "tpm2.target" ];
          mkScript =
            {
              mountPoint,
              escapedMountPoint,
              unlockCmd,
              ...
            }:
            let
              credName =
                if mountPoint == "/" then "bcachefs-unlock" else "bcachefs-unlock-${escapedMountPoint}";
            in
            ''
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
                  if printf '%s\n' "$pass" | ${unlockCmd}; then
                    unset pass
                    echo "unlocked ${mountPoint} using TPM2 credential"
                    exit 0
                  fi
                  unset pass
                fi
                echo "TPM2 unlock failed for ${mountPoint}, trying next method..." >&2
              fi
            '';
        }
      ];
    };
}
