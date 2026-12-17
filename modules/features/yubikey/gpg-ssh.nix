{ nixfiles, ... }:
{
  nixfiles.features.yubikey-gpg-ssh = {
    includes = [
      nixfiles.features.yubikey
      nixfiles.features.gpg
    ];

    nixos =
      { pkgs, ... }:
      {
        # public keys published via clan vars (generator does nothing; values persist)
        clan.core.vars.generators.yubikey = {
          share = true;
          files = {
            "gpg-pubkey.asc".secret = false;
            "id_yubikey.pub".secret = false;
          };
          script = "true";
        };

        programs.gnupg.agent = {
          enable = true;
          enableSSHSupport = true;
        };
        programs.ssh.startAgent = false;

        hardware.gpgSmartcards.enable = true;

        # uaccess can reset group ACL to --- on re-enumeration, blocking pcscd
        services.udev.extraRules = ''
          SUBSYSTEM=="usb", ATTR{idVendor}=="1050", ENV{ID_USB_INTERFACES}=="*:0b0000:*", GROUP="pcscd", MODE="0660", RUN+="${pkgs.acl}/bin/setfacl -m g::rw $env{DEVNAME}"
        '';
      };

    homeManager =
      {
        lib,
        osConfig ? null,
        ...
      }:
      let
        gpgPubkeyPath =
          if osConfig != null then
            osConfig.clan.core.vars.generators.yubikey.files."gpg-pubkey.asc".path or null
          else
            null;
        sshPubkeyPath =
          if osConfig != null then
            osConfig.clan.core.vars.generators.yubikey.files."id_yubikey.pub".path or null
          else
            null;
      in
      {
        home.file.".ssh/id_yubikey.pub" = lib.mkIf (sshPubkeyPath != null) {
          source = sshPubkeyPath;
        };

        programs.gpg.publicKeys = lib.mkIf (gpgPubkeyPath != null) [
          { source = gpgPubkeyPath; }
        ];

        # force scdaemon through pcscd instead of its internal CCID driver
        programs.gpg.scdaemonSettings.disable-ccid = true;

        services.gpg-agent = {
          enableSshSupport = true;
          defaultCacheTtlSsh = 14400; # 4h
          maxCacheTtlSsh = 86400; # 24h
        };
      };
  };
}
