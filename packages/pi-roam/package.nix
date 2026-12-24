{
  lib,
  stdenv,
  importNpmLock,
  makeWrapper,
  small,
}:
let
  packageJson = lib.importJSON ./package.json;
  version = packageJson.dependencies."@earendil-works/pi-roam";

  # Pi Roam requires node >= 26.15.1, which nixpkgs-unstable does not ship yet.
  nodejs = small.nodejs_26;

  piSystem =
    {
      x86_64-linux = "linux-x64";
      aarch64-linux = "linux-arm64";
    }
    .${stdenv.hostPlatform.system}
      or (throw "Unsupported system for pi-roam: ${stdenv.hostPlatform.system}");

  nodeModules = importNpmLock.buildNodeModules {
    npmRoot = ./.;
    inherit nodejs;
    derivationArgs = {
      npmFlags = [ "--ignore-scripts" ];
      dontStrip = true;
      dontPatchELF = true;
    };
  };
in
stdenv.mkDerivation {
  pname = "pi-roam";
  inherit version;

  dontUnpack = true;
  dontBuild = true;
  dontStrip = true;
  # pi-env ships static daemons for other systems too, which it copies to remote machines.
  dontPatchELF = true;

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/pi-roam" "$out/bin"
    cp -a ${nodeModules}/node_modules "$out/lib/pi-roam/node_modules"

    makeWrapper ${lib.getExe nodejs} "$out/bin/pi-roam" \
      --add-flags "$out/lib/pi-roam/node_modules/@earendil-works/pi-roam/dist/pi-roam.js"
    ln -s "../lib/pi-roam/node_modules/@earendil-works/pi-env/bin/pi-env-${piSystem}/pi-env" "$out/bin/pi-env"

    runHook postInstall
  '';

  doInstallCheck = stdenv.buildPlatform.canExecute stdenv.hostPlatform;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/lib/pi-roam/node_modules/esbuild/bin/esbuild" --version
    "$out/bin/pi-env" --version
    HOME="$TMPDIR" "$out/bin/pi-roam" --help >/dev/null
    runHook postInstallCheck
  '';

  meta = {
    description = "Shared web-based agentic operating system and plugin platform built on Pi";
    homepage = "https://pi.dev/roam";
    license = lib.licenses.mit;
    mainProgram = "pi-roam";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
