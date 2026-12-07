{
  lib,
  stdenv,
  fetchurl,
  nix-update-script,
}:
let
  pname = "scryer";
  version = "0.23.3";
in
stdenv.mkDerivation {
  inherit pname version;

  # upstream's static musl build with embedded web ui and metadata gateway config
  src = fetchurl {
    url = "https://github.com/scryer-media/scryer/releases/download/scryer-v${version}/scryer-linux-x86_64-portable.tar.gz";
    hash = "sha256-fWUJhZ6AoOrdVe6srJN4rEpVXP2J9+9wc6ysHWEWHw0=";
  };

  sourceRoot = ".";

  installPhase = ''
    runHook preInstall

    install -Dm755 scryer $out/bin/scryer

    runHook postInstall
  '';

  passthru.updateScript = nix-update-script {
    extraArgs = [
      "--url"
      "https://github.com/scryer-media/scryer"
      "--use-github-releases"
      "--version-regex"
      "scryer-v(.*)"
    ];
  };

  meta = {
    description = "Self-hosted media management application for movies, TV series, and anime";
    homepage = "https://www.scryer.media";
    license = lib.licenses.gpl3Only;
    platforms = [ "x86_64-linux" ];
    mainProgram = "scryer";
  };
}
