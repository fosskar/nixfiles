{
  lib,
  stdenv,
  fetchurl,
  nix-update-script,
}:
let
  pname = "weaver";
  version = "0.17.8";
in
stdenv.mkDerivation {
  inherit pname version;

  # upstream's static musl build with embedded web ui, par2/par3 and archive extraction
  src = fetchurl {
    url = "https://github.com/scryer-media/weaver/releases/download/weaver-v${version}/weaver-linux-x86_64-portable.tar.gz";
    hash = "sha256-kO/ZSXesmJn/BwL0En9EmBwebz4FrD7nPvkpyBsdyVc=";
  };

  sourceRoot = ".";

  installPhase = ''
    runHook preInstall

    install -Dm755 weaver $out/bin/weaver

    runHook postInstall
  '';

  passthru.updateScript = nix-update-script {
    extraArgs = [
      "--url"
      "https://github.com/scryer-media/weaver"
      "--use-github-releases"
      "--version-regex"
      "weaver-v(.*)"
    ];
  };

  meta = {
    description = "Self-hosted Usenet and torrent downloader with streaming extraction and PAR2/PAR3 repair";
    homepage = "https://www.scryer.media/weaver/";
    license = lib.licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "weaver";
  };
}
