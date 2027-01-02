_: {
  nixfiles.features.pollen.storage-calendar.nixos =
    { pkgs, ... }:
    {
      # Keep existing noctalia-* generator names so secret-bunker secrets and the prompted password carry over.
      # Pollen private storage key: requires exactly 64 lowercase hex chars.
      clan.core.vars.generators.noctalia-storage = {
        files.key.owner = "simon";
        runtimeInputs = [ pkgs.openssl ];
        script = ''
          openssl rand -hex 32 > "$out/key"
        '';
      };

      clan.core.vars.generators.noctalia-caldav = {
        files.password.owner = "simon";
        prompts.password = {
          type = "hidden";
          persist = true;
          description = "opencloud caldav password for pollen";
        };
      };
    };

  nixfiles.features.pollen.storage-calendar.homeManager =
    {
      lib,
      osConfig ? null,
      nixfiles,
      ...
    }:
    # hosts outside the clan (nixwork) import this feature without the vars
    lib.optionalAttrs (osConfig != null && osConfig ? clan) {
      programs.pollen.settings = {
        storage = {
          key_source = "file";
          key_file = osConfig.clan.core.vars.generators.noctalia-storage.files.key.path;
        };

        calendar.account.opencloud = {
          type = "caldav";
          provider = "custom";
          name = "opencloud";
          server_url = "https://cloud.${nixfiles.domains.local}/caldav/";
          username = "simon";
          credential_source = "file";
          password_file = osConfig.clan.core.vars.generators.noctalia-caldav.files.password.path;
        };
      };
    };
}
