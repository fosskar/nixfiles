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
      luksDevices = lib.mapAttrsToList (_: d: d.device) config.boot.initrd.luks.devices;

      bcachefsBootFs = lib.filterAttrs (
        _: fs: fs.fsType == "bcachefs" && utils.fsNeededForBoot fs
      ) config.fileSystems;

      firstDevice = fs: lib.head (lib.splitString ":" fs.device);

      bcachefsEntries = lib.mapAttrsToList (mp: fs: {
        mountPoint = mp;
        serviceName = "unlock-bcachefs-${utils.escapeSystemdPath mp}";
        rawDevice = firstDevice fs;
      }) bcachefsBootFs;

      bcachefsFirstEntries = lib.sort (a: b: a.serviceName < b.serviceName) (
        map (group: lib.head (lib.sort (a: b: a.serviceName < b.serviceName) group)) (
          lib.attrValues (lib.groupBy (e: e.rawDevice) bcachefsEntries)
        )
      );

      credNameFor =
        entry:
        if entry.mountPoint == "/" then
          "bcachefs-unlock"
        else
          "bcachefs-unlock-${utils.escapeSystemdPath entry.mountPoint}";

      usePcrlock = config.boot.lanzaboote.measuredBoot.enable or false;
      pcrlockPolicy = config.boot.lanzaboote.measuredBoot.pcrlockPolicy or "/var/lib/systemd/pcrlock.json";
      luksPcrFlag =
        if usePcrlock then
          "--tpm2-pcrlock=${lib.escapeShellArg pcrlockPolicy}"
        else
          "--tpm2-pcrs=7";

      espCredDir = "${config.boot.loader.efi.efiSysMountPoint}/loader/credentials";

      luksBlock = lib.optionalString (luksDevices != [ ]) (
        lib.concatMapStringsSep "\n" (dev: ''
          echo "enrolling TPM2 token for LUKS2 device ${dev}"
          systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto ${luksPcrFlag} ${lib.escapeShellArg dev}
        '') luksDevices
      );

      bcachefsBlock = lib.optionalString (bcachefsFirstEntries != [ ]) (
        ''
          tmp_file=""
          cleanup() {
            if [ -n "$tmp_file" ]; then
              rm -f "$tmp_file"
            fi
          }
          trap cleanup EXIT

          enroll_bcachefs() {
            local mp="$1"
            local cred_name="$2"
            local cred_path="$3"
            local pass=""

            if [ -t 0 ]; then
              IFS= read -rsp "bcachefs passphrase ($mp): " pass
              echo
            else
              IFS= read -r pass
            fi

            if [ -z "$pass" ]; then
              echo "error: passphrase must not be empty" >&2
              exit 1
            fi

            mkdir -p ${lib.escapeShellArg espCredDir}
            tmp_file="$cred_path.tmp"

            printf '%s' "$pass" | systemd-creds encrypt \
              --name="$cred_name" \
              --with-key=tpm2 \
              --tpm2-pcrs=7 \
              - "$tmp_file"
            unset pass

            systemd-creds decrypt --name="$cred_name" "$tmp_file" - >/dev/null
            mv -f "$tmp_file" "$cred_path"
            tmp_file=""
            echo "enrolled TPM2 PCR 7 credential at $cred_path"
          }
        ''
        + lib.concatMapStringsSep "\n" (
          entry:
          let
            credName = credNameFor entry;
            credPath = "${espCredDir}/${credName}.cred";
          in
          "enroll_bcachefs ${lib.escapeShellArg entry.mountPoint} ${lib.escapeShellArg credName} ${lib.escapeShellArg credPath}"
        ) bcachefsFirstEntries
      );

      nothingBlock = lib.optionalString (luksDevices == [ ] && bcachefsFirstEntries == [ ]) ''
        echo "no LUKS2 or bcachefs boot devices configured for TPM2 unlock" >&2
        exit 1
      '';

      enrollScript = pkgs.writeShellApplication {
        name = "tpm2-unlock-enroll";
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

          ${luksBlock}
          ${bcachefsBlock}
          ${nothingBlock}
        '';
      };
    in
    {
      boot.initrd.systemd.tpm2.enable = true;
      environment.systemPackages = [ enrollScript ];
    };
}
