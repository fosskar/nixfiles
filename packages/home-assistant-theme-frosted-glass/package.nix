{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "home-assistant-theme-frosted-glass";
  version = "1.4";

  src = fetchFromGitHub {
    owner = "wessamlauf";
    repo = "homeassistant-frosted-glass-themes";
    tag = "v${finalAttrs.version}";
    hash = "sha256-if+wWbDf4tWxGw0SQIxiAc+ww8qZQDCpC2splRDTgnM=";
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dt $out/themes themes/*.yaml
    runHook postInstall
  '';

  passthru.isHomeAssistantTheme = true;

  meta = {
    description = "Frosted Glass themes for Home Assistant";
    homepage = "https://github.com/wessamlauf/homeassistant-frosted-glass-themes";
    license = lib.licenses.mit;
  };
})
