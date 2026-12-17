_: {
  nixfiles.features.workspace-host.homeManager =
    { osConfig, ... }:
    {
      programs.gpg = {
        enable = true;
        mutableTrust = false;
        # Socket arrives via SSH RemoteForward; never spawn a local agent.
        settings.no-autostart = true;
        publicKeys = [
          {
            source = osConfig.clan.core.vars.generators.yubikey.files."gpg-pubkey.asc".path;
            trust = "ultimate";
          }
        ];
      };

      # Empty common.conf disables keyboxd, which no-autostart otherwise blocks.
      home.file.".gnupg/common.conf".text = "";
    };
}
