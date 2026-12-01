{
  lib,
  stdenvNoCC,
  fetchzip,
  nix-update-script,
}:
{
  name,
  version,
  hash,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "opencloud-web-${name}";
  inherit version;

  src = fetchzip {
    url = "https://github.com/opencloud-eu/web-extensions/releases/download/${name}-v${finalAttrs.version}/${name}-${finalAttrs.version}.zip";
    inherit hash;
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
      "--override-filename"
      "packages/opencloud-web-${name}/package.nix"
      "--use-github-releases"
      "--github-releases-limit"
      "100"
      "--version-regex"
      "^${name}-v(\\d+\\.\\d+\\.\\d+)$"
    ];
  };

  meta = {
    description = "OpenCloud web extension: ${name}";
    homepage = "https://github.com/opencloud-eu/web-extensions";
    license = lib.licenses.agpl3Only;
  };
})
