{
  lib,
  stdenvNoCC,
  go,
}:
stdenvNoCC.mkDerivation {
  pname = "remote-portal";
  version = "0.1.0";

  dontUnpack = true;
  nativeBuildInputs = [ go ];

  buildPhase = ''
    runHook preBuild
    export GOCACHE=$TMPDIR/go-cache
    export CGO_ENABLED=0
    go build -trimpath -ldflags="-s -w" -o remote-portal ${./main.go}
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 remote-portal "$out/bin/remote-portal"
    runHook postInstall
  '';

  meta = {
    description = "forward xdg-open, file opens, and notify-send from a headless workspace host to the attached client";
    license = lib.licenses.publicDomain;
    mainProgram = "remote-portal";
    platforms = lib.platforms.linux;
  };
}
