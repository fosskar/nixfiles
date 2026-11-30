{
  lib,
  stdenvNoCC,
  fetchzip,
  nix-update-script,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "opencloud-web-maps";
  version = "3.1.1";

  src = fetchzip {
    url = "https://github.com/opencloud-eu/web-extensions/releases/download/maps-v${finalAttrs.version}/maps-${finalAttrs.version}.zip";
    hash = "sha256-cF7KOUuDnCsvaBVVcC5znTVGgG5fKqSJ0xyKMCbbe1U=";
  };

  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    cp -r . $out
    runHook postInstall
  '';

  # the repo releases every extension under its own <app>-v<version> tag;
  # releases.atom only returns the last 10 releases across all extensions
  passthru.updateScript = nix-update-script {
    extraArgs = [
      "--use-github-releases"
      "--github-releases-limit"
      "100"
      "--version-regex"
      "^maps-v(\\d+\\.\\d+\\.\\d+)$"
    ];
  };

  meta = {
    description = "OpenCloud web extension: maps";
    homepage = "https://github.com/opencloud-eu/web-extensions";
    license = lib.licenses.agpl3Only;
  };
})
