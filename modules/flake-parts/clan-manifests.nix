{ inputs, ... }:
{
  # Force clan service manifests in CI; deploys do not evaluate them.
  perSystem =
    { lib, pkgs, ... }:
    {
      checks.clan-service-manifests =
        let
          invalid = lib.concatLists (
            lib.mapAttrsToList (
              source: modules:
              lib.mapAttrsToList (name: _: "${source}/${name}") (
                lib.filterAttrs (
                  _: module: !(builtins.tryEval (builtins.deepSeq module.manifest true)).success
                ) modules
              )
            ) inputs.self.clan.clanInternals.inventoryClass.modulesPerSource
          );
        in
        if invalid == [ ] then
          pkgs.emptyFile
        else
          throw "invalid clan service manifests: ${lib.concatStringsSep ", " invalid}";
    };
}
