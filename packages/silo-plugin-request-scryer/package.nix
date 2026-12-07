{
  lib,
  stdenv,
  fetchurl,
  nix-update-script,
}:
let
  pname = "silo-plugin-request-scryer";
  version = "1.0.5";
in
stdenv.mkDerivation {
  inherit pname version;

  src = fetchurl {
    url = "https://github.com/neilmc78/silo-plugin-request-scryer/releases/download/v${version}/plugin-linux-amd64";
    hash = "sha256-0DFgWvLWAwgjNpXlUpfWbWcO8lj22VVGe6OA3LCYrG8=";
  };

  dontUnpack = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 $src $out/lib/silo/plugins/${pname}/plugin-linux-amd64

    runHook postInstall
  '';

  passthru.updateScript = nix-update-script {
    extraArgs = [
      "--url"
      "https://github.com/neilmc78/silo-plugin-request-scryer"
      "--use-github-releases"
    ];
  };

  meta = {
    description = "Silo request router plugin that sends approved requests to Scryer";
    homepage = "https://github.com/neilmc78/silo-plugin-request-scryer";
    license = lib.licenses.agpl3Only;
    platforms = [ "x86_64-linux" ];
  };
}
