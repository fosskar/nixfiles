{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
}:
let
  sources = lib.importJSON ./sources.json;
  dlBase = "https://dl.earendil.com/pi-roam/stable/files";
  semver = lib.head (lib.splitString "-" sources.piEnvVersion);
  version = "${semver}-build.${sources.build}";

  piSystem =
    {
      x86_64-linux = "linux-x64";
      aarch64-linux = "linux-arm64";
    }
    .${stdenv.hostPlatform.system}
      or (throw "Unsupported system for pi-roam: ${stdenv.hostPlatform.system}");

  nodeSpec = sources.node.${stdenv.hostPlatform.system};

  roamSrc = fetchurl {
    url = "${dlBase}/${sources.piRoam.file}";
    inherit (sources.piRoam) hash;
  };

  nodeSrc = fetchurl {
    url = "${dlBase}/${nodeSpec.file}";
    inherit (nodeSpec) hash;
  };

  piEnvTarballs = lib.mapAttrsToList (
    _: spec:
    fetchurl {
      url = "${dlBase}/${spec.file}";
      inherit (spec) hash;
    }
  ) sources.piEnv;
in
stdenv.mkDerivation {
  pname = "pi-roam";
  inherit version;

  dontUnpack = true;
  dontBuild = true;
  dontStrip = true;
  # Keep autoPatchelf scoped to bundled node so it skips static-pie and foreign-arch pi-env daemons.
  dontAutoPatchelf = true;

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [ stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/pi-roam/node" "$out/lib/pi-roam/pi-env" "$out/bin"

    tar -xzf ${roamSrc} -C "$out/lib/pi-roam"
    tar -xzf ${nodeSrc} -C "$out/lib/pi-roam/node"

    for tarball in ${lib.concatStringsSep " " piEnvTarballs}; do
      tar -xzf "$tarball" -C "$out/lib/pi-roam/pi-env"
    done

    chmod +x "$out/lib/pi-roam/bin/pi-roam"
    ln -s ../lib/pi-roam/bin/pi-roam "$out/bin/pi-roam"
    ln -s "../lib/pi-roam/pi-env/pi-env-${piSystem}/pi-env" "$out/bin/pi-env"

    runHook postInstall
  '';

  postFixup = ''
    autoPatchelf "$out/lib/pi-roam/node"
  ''
  + lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
    "$out/lib/pi-roam/node/bin/node" --version
    "$out/lib/pi-roam/node/bin/esbuild" --version
    "$out/bin/pi-env" --version
    HOME="$TMPDIR" "$out/bin/pi-roam" --help >/dev/null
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
