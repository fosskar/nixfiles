{
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "clan-bunker-vars";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./clan_bunker_vars
      ./tests
    ];
  };

  # Unit tests import clan_lib and run in clan-cli-patched's installCheckPhase.
  doCheck = false;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib/clan-bunker-vars $out/share/clan-bunker-vars
    cp -r clan_bunker_vars $out/lib/clan-bunker-vars/
    cp -r tests $out/share/clan-bunker-vars/
    runHook postInstall
  '';

  meta = {
    description = "secret-bunker-iroh backend module for clan vars";
    license = lib.licenses.mit;
    platforms = lib.platforms.unix;
  };
}
