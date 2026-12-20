{
  nixfiles.features.hcloud = {
    nixos = {
      clan.core.vars.generators.hcloud = {
        share = true;
        prompts.token = {
          description = "hetzner api token (console > security > api tokens, read & write)";
          type = "hidden";
          persist = true;
        };
        files.token = {
          owner = "simon";
        };
        script = ''
          cp "$prompts/token" "$out/token"
        '';
      };
    };

    homeManager =
      {
        osConfig ? null,
        pkgs,
        ...
      }:
      let
        tokenPath =
          if osConfig != null && osConfig ? clan then
            osConfig.clan.core.vars.generators.hcloud.files.token.path or null
          else
            null;
        pkg =
          if tokenPath == null then
            pkgs.hcloud
          else
            pkgs.symlinkJoin {
              name = "hcloud-with-token";
              paths = [ pkgs.hcloud ];
              nativeBuildInputs = [ pkgs.makeWrapper ];
              # hcloud prefers HCLOUD_TOKEN over ~/.config/hcloud/cli.toml contexts
              postBuild = ''
                wrapProgram $out/bin/hcloud --run '[ -z "''${HCLOUD_TOKEN:-}" ] && [ -r ${tokenPath} ] && export HCLOUD_TOKEN="$(cat ${tokenPath})"'
              '';
            };
      in
      {
        home.packages = [ pkg ];
      };
  };
}
