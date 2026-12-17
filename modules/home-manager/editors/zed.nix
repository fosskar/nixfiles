{
  nixfiles.features.zed.homeManager =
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
        (lib.optionalAttrs (options.programs ? umbriel) {
          programs.umbriel.settings.keybinds."Mod+Z" = {
            action = "spawn focus-or-spawn dev.zed.Zed zeditor";
            repeat = false;
          };
        })
      ];
    };
}
