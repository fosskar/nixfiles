{
  nixfiles.features.ripgrep.homeManager =
    {
      config,
      lib,
      ...
    }:
    {

      programs.ripgrep = {
        enable = true;

        arguments = [
          "--max-columns=150"
          "--max-columns-preview"

          "--glob=!.git/*"

          "--smart-case"
        ];
      };

      home.shellAliases = {
        grep = lib.getExe config.programs.ripgrep.package;
      };
    };
}
