{ lib, ... }:
{
  scanPaths =
    path:
    {
      exclude ? [ ],
    }:
    let
      # Entrypoints imported explicitly by their owners, never auto-imported.
      alwaysExcluded = [
        "flake-module.nix"
        "configuration.nix"
        "disko.nix"
        "home.nix"
        "facter.json"
      ];
      allFiles = builtins.attrNames (
        lib.attrsets.filterAttrs (
          filename: _type:
          (!lib.any (excluded: filename == excluded) (exclude ++ alwaysExcluded))
          && (
            (_type == "directory") || ((filename != "default.nix") && (lib.strings.hasSuffix ".nix" filename))
          )
        ) (builtins.readDir path)
      );
    in
    map (f: (path + "/${f}")) allFiles;
}
