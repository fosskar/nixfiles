{
  nixfiles.features.displays.configure =
    {
      profile,
      outputs,
      umbriel ? false,
      gamemode ? null,
    }:
    {
      homeManager =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          toKanshiOutput =
            out:
            let
              pos =
                out.position or [
                  0
                  0
                ];
            in
            {
              criteria = out.output;
              inherit (out) mode;
              position = "${toString (builtins.elemAt pos 0)},${toString (builtins.elemAt pos 1)}";
              scale = out.scale or 1.0;
            }
            // lib.optionalAttrs ((out.transform or null) != null) { inherit (out) transform; }
            // lib.optionalAttrs ((out.adaptiveSync or null) != null) { inherit (out) adaptiveSync; };

          # umbriel takes integer refresh rates: "3440x1440@164.900Hz" -> "3440x1440@165"
          umbrielModeFor =
            mode:
            let
              m = builtins.match "([0-9]+x[0-9]+)@([0-9]+(\\.[0-9]+)?)Hz" mode;
            in
            if m == null then
              mode
            else
              "${builtins.elemAt m 0}@${
                toString (builtins.floor ((builtins.fromJSON (builtins.elemAt m 1)) + 0.5))
              }";

          umbrielOutputs = builtins.listToAttrs (
            map (out: {
              name = out.output;
              value = {
                mode = umbrielModeFor out.mode;
                position =
                  out.position or [
                    0
                    0
                  ];
              }
              // lib.optionalAttrs ((out.scale or 1.0) != 1.0) { inherit (out) scale; }
              // lib.optionalAttrs ((out.transform or null) != null) { inherit (out) transform; }
              // (out.umbriel or { });
            }) outputs
          );
        in
        lib.mkMerge [
          {
            services.kanshi = {
              enable = true;
              settings = [
                {
                  profile.name = profile;
                  profile.outputs = map toKanshiOutput outputs;
                }
              ];
            };
          }

          (lib.optionalAttrs umbriel {
            # outputs in include so main config doesn't override gamemode.toml; absolute paths (nix store symlink)
            programs.umbriel.settings.include = {
              files = [ "${config.xdg.configHome}/umbriel/outputs.toml" ];
              # written by the noctalia displays plugin's game mode
              optional.files = [ "${config.xdg.configHome}/umbriel/gamemode.toml" ];
            };

            xdg.configFile."umbriel/outputs.toml".source =
              (pkgs.formats.toml { }).generate "umbriel-outputs.toml"
                {
                  output = umbrielOutputs;
                };
          })

          (lib.optionalAttrs (gamemode != null) {
            programs.noctalia.settings.plugin_settings."fosskar/displays" = {
              gamemode_output = gamemode.output;
              gamemode_mode = gamemode.mode;
            };
          })
        ];
    };
}
