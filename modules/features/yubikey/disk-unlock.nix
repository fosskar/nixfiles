{
  nixfiles.features.yubikey.disk-unlock = {
    includes.yubikey = true;

    nixos =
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

        hasBcachefs = bcachefsBootFs != { };
        firstDevice = fs: lib.head (lib.splitString ":" fs.device);

        bcachefsEntries = lib.mapAttrsToList (mp: fs: {
          mountPoint = mp;
          escapedMountPoint = utils.escapeSystemdPath mp;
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
            "bcachefs-fido2"
          else
            "bcachefs-fido2-${entry.escapedMountPoint}";

        espCredDir = "${config.boot.loader.efi.efiSysMountPoint}/loader/credentials";
        cdhZero = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";

        luksBlock = lib.optionalString (luksDevices != [ ]) (
          lib.concatMapStringsSep "\n" (dev: ''
            echo "enrolling YubiKey FIDO2 token for LUKS2 device ${dev}"
            systemd-cryptenroll \
              --wipe-slot=fido2 \
              --fido2-device=auto \
              --fido2-with-user-presence=yes \
              --fido2-with-client-pin="$pin_opt" \
              ${lib.escapeShellArg dev}
          '') luksDevices
        );

        bcachefsBlock = lib.optionalString hasBcachefs (
          ''
            tmp_file=""
            cleanup() {
              if [ -n "$tmp_file" ]; then
                rm -f "$tmp_file"
              fi
            }
            trap cleanup EXIT

            enroll_bcachefs_fido2() {
              local mp="$1"
              local cred_path="$2"
              local fido_dev=""
              local rp_id="nixfiles.disk-unlock"
              local salt=""
              local user_id=""
              local cred_out=""
              local cred_id=""
              local assert_out=""
              local hmac_secret=""
              local ciphertext=""
              local pass=""
              local check_pass=""

              fido_dev="$(fido2-token -L 2>/dev/null | sed -n '1s/:.*//p' || true)"
              if [ -z "$fido_dev" ]; then
                echo "error: no FIDO2 device detected (plug in your YubiKey)" >&2
                exit 1
              fi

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

              salt="$(head -c 32 /dev/urandom | base64 -w0)"
              user_id="$(head -c 32 /dev/urandom | base64 -w0)"

              echo "Touch YubiKey to create FIDO2 credential for $mp..." >&2
              cred_out="$(printf '%s\n%s\n%s\n%s\n' "${cdhZero}" "$rp_id" "bcachefs" "$user_id" | fido2-cred -M -h "$fido_dev")"
              cred_id="$(printf '%s\n' "$cred_out" | sed -n '5p')"
              if [ -z "$cred_id" ]; then
                echo "error: failed to create FIDO2 credential" >&2
                exit 1
              fi

              echo "Touch YubiKey again to derive hmac-secret for $mp..." >&2
              assert_out="$(printf '%s\n%s\n%s\n%s\n' "${cdhZero}" "$rp_id" "$cred_id" "$salt" | fido2-assert -G -h -t uv=false "$fido_dev")"
              hmac_secret="$(printf '%s\n' "$assert_out" | sed -n '5p')"
              if [ -z "$hmac_secret" ]; then
                echo "error: failed to derive FIDO2 hmac-secret" >&2
                exit 1
              fi

              ciphertext="$(printf '%s' "$pass" | openssl enc -aes-256-cbc -pbkdf2 -iter 100000 -salt -A -base64 -pass fd:3 3< <(printf '%s' "$hmac_secret"))"
              check_pass="$(printf '%s' "$ciphertext" | openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 -A -base64 -pass fd:3 3< <(printf '%s' "$hmac_secret"))"
              if [ "$check_pass" != "$pass" ]; then
                echo "error: encryption round-trip verification failed" >&2
                exit 1
              fi
              unset pass check_pass hmac_secret

              mkdir -p ${lib.escapeShellArg espCredDir}
              tmp_file="$cred_path.tmp"
              printf '%s\n%s\n%s\n%s\n' "$rp_id" "$cred_id" "$salt" "$ciphertext" > "$tmp_file"
              mv -f "$tmp_file" "$cred_path"
              tmp_file=""
              echo "enrolled YubiKey FIDO2 credential at $cred_path"
            }
          ''
          + lib.concatMapStringsSep "\n" (
            entry:
            let
              credName = credNameFor entry;
              credPath = "${espCredDir}/${credName}.cred";
            in
            "enroll_bcachefs_fido2 ${lib.escapeShellArg entry.mountPoint} ${lib.escapeShellArg credPath}"
          ) bcachefsFirstEntries
        );

        nothingBlock = lib.optionalString (luksDevices == [ ] && !hasBcachefs) ''
          echo "no LUKS2 or bcachefs boot devices configured for YubiKey unlock" >&2
          exit 1
        '';

        enrollScript = pkgs.writeShellApplication {
          name = "yubikey-unlock-enroll";
          runtimeInputs = [
            config.systemd.package
            pkgs.libfido2
            pkgs.openssl
            pkgs.coreutils
            pkgs.gnused
          ];
          text = ''
            pin_opt="no"
            for arg in "$@"; do
              case "$arg" in
                --pin)
                  pin_opt="yes"
                  ;;
                -h|--help)
                  echo "usage: yubikey-unlock-enroll [--pin]"
                  exit 0
                  ;;
                *)
                  echo "error: unknown option: $arg" >&2
                  exit 1
                  ;;
              esac
            done

            if [ "$(id -u)" -ne 0 ]; then
              echo "error: must run as root" >&2
              exit 1
            fi

            ${if luksDevices != [ ] then "" else ": \"$pin_opt\""}
            ${luksBlock}
            ${bcachefsBlock}
            ${nothingBlock}
          '';
        };
      in
      {
        options.boot.initrd.luks.devices = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              config.crypttabExtraOpts = [ "fido2-device=auto" ];
            }
          );
        };

        config = {
          boot.initrd.systemd.fido2.enable = true;
          boot.initrd.availableKernelModules = [
            "usbhid"
            "hid_generic"
          ];
          environment.systemPackages = [ enrollScript ];

          boot.initrd.systemd.storePaths = lib.mkIf hasBcachefs [
            "${pkgs.libfido2}/bin/fido2-token"
            "${pkgs.libfido2}/bin/fido2-assert"
            "${pkgs.openssl}/bin/openssl"
          ];

          local.bcachefs.unlockProviders = lib.mkIf hasBcachefs [
            {
              name = "yubikey-fido2";
              priority = 20;
              mkScript =
                {
                  mountPoint,
                  escapedMountPoint,
                  unlockCmd,
                  ...
                }:
                let
                  credName =
                    if mountPoint == "/" then "bcachefs-fido2" else "bcachefs-fido2-${escapedMountPoint}";
                in
                ''
                  fido_cred=""
                  for candidate in \
                    "/run/credentials/@encrypted/${credName}" \
                    "/.extra/global_credentials/${credName}.cred"
                  do
                    if [ -f "$candidate" ]; then
                      fido_cred="$candidate"
                      break
                    fi
                  done

                  if [ -n "$fido_cred" ]; then
                    fido_devs="$(${pkgs.libfido2}/bin/fido2-token -L 2>/dev/null | ${pkgs.gnused}/bin/sed -n 's/:.*//p' || true)"
                    if [ -n "$fido_devs" ]; then
                      rp_id="$(${pkgs.gnused}/bin/sed -n '1p' "$fido_cred")"
                      cred_id="$(${pkgs.gnused}/bin/sed -n '2p' "$fido_cred")"
                      salt="$(${pkgs.gnused}/bin/sed -n '3p' "$fido_cred")"
                      ciphertext="$(${pkgs.gnused}/bin/sed -n '4p' "$fido_cred")"

                      for fido_dev in $fido_devs; do
                        echo "Touch YubiKey to unlock ${mountPoint}..." >&2
                        if assert_out="$(printf '%s\n%s\n%s\n%s\n' "${cdhZero}" "$rp_id" "$cred_id" "$salt" | ${pkgs.libfido2}/bin/fido2-assert -G -h -t uv=false "$fido_dev" 2>/dev/null)"; then
                          hmac_secret="$(printf '%s\n' "$assert_out" | ${pkgs.gnused}/bin/sed -n '5p')"
                          if [ -n "$hmac_secret" ]; then
                            if pass="$(printf '%s' "$ciphertext" | ${pkgs.openssl}/bin/openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 -A -base64 -pass fd:3 3< <(printf '%s' "$hmac_secret") 2>/dev/null)" && [ -n "$pass" ]; then
                              unset hmac_secret
                              if printf '%s\n' "$pass" | ${unlockCmd}; then
                                unset pass
                                echo "unlocked ${mountPoint} using YubiKey FIDO2"
                                exit 0
                              fi
                              unset pass
                            fi
                            unset hmac_secret
                          fi
                        fi
                      done
                      echo "YubiKey unlock failed for ${mountPoint}, trying next method..." >&2
                    fi
                  fi
                '';
            }
          ];
        };
      };
  };
}
