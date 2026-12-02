{
  flake.modules.homeManager.zed =
    {
      pkgs,
      lib,
      options,
      ...
    }:
    {
      config = lib.mkMerge [
        {
          programs.zed-editor = {
            enable = true;
            #package = inputs.zed.packages.${pkgs.stdenv.hostPlatform.system}.default;
            installRemoteServer = true;
            extraPackages = [
              pkgs.nil
              pkgs.nixd
              pkgs.nixfmt
              pkgs.shfmt
            ];
            extensions = [
              "basher"
              "log"
              "material-icon-theme"
              "nix"
              "toml"
              "vscode-dark-modern"
            ];

            userSettings = {
              theme = lib.mkDefault "VSCode Dark Modern";
              icon_theme = lib.mkDefault "Material Icon Theme";
            };
          };
        }
        (lib.optionalAttrs (options.wayland.windowManager or { } ? niri) {
          wayland.windowManager.niri.settings.binds."Mod+Z".spawn = [
            "focus-or-spawn"
            "dev.zed.Zed"
            "zeditor"
          ];
        })
        (lib.optionalAttrs (options.programs ? umbriel) {
          programs.umbriel.settings.keybinds."Mod+Z" = {
            action = "spawn focus-or-spawn dev.zed.Zed zeditor";
            repeat = false;
          };
        })
      ];
    };
}
