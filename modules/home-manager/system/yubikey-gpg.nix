_: {
  flake.modules.homeManager.yubikeyGpg =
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
}
