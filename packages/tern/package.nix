{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  addDriverRunpath,
  wayland,
  libxkbcommon,
  vulkan-loader,
  libglvnd,
  libxcb,
  libx11,
  libpulseaudio,
  alsa-lib,
  pipewire,
  webkitgtk_4_1,
  gtk3,
  pam,
}:
let
  pname = "tern";
  version = "1.0.0";
  buildId = "20261220-103148-02e75c1";

  sources = {
    x86_64-linux = fetchurl {
      url = "https://dl.stencil.so/builds/tern/${buildId}/Tern-${version}-linux-x86_64.tar.gz";
      hash = "sha256-2TnacVwsRalZentFTJZXa5iWHPOJ9MnLTRVA/LqrlEM=";
    };
    aarch64-linux = fetchurl {
      url = "https://dl.stencil.so/builds/tern/${buildId}/Tern-${version}-linux-arm64.tar.gz";
      hash = "sha256-gb9RYzA08ZKEs+rpwXJnWHyzspj08kaZrczXZTLBgk0=";
    };
  };
in
stdenv.mkDerivation {
  inherit pname version;

  src =
    sources.${stdenv.hostPlatform.system}
      or (throw "Unsupported system for tern: ${stdenv.hostPlatform.system}");

  nativeBuildInputs = [
    autoPatchelfHook
    addDriverRunpath
  ];

  buildInputs = [
    stdenv.cc.cc.lib
  ];

  # Populate DT_RUNPATH rather than wrapping LD_LIBRARY_PATH, which would leak into user shells.
  runtimeDependencies = [
    wayland
    libxkbcommon
    vulkan-loader
    libglvnd
    libxcb
    libx11
    libpulseaudio
    alsa-lib
    pipewire
    webkitgtk_4_1
    gtk3
    pam
  ];

  dontStrip = true;
  # Run autoPatchelf explicitly in postFixup so addDriverRunpath and `tern register` see the patched binary.
  dontAutoPatchelf = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 tern "$out/bin/tern"
    install -Dm644 LICENSE "$out/share/doc/tern/LICENSE"
    install -Dm644 THIRD-PARTY-NOTICES.txt "$out/share/doc/tern/THIRD-PARTY-NOTICES.txt"

    runHook postInstall
  '';

  postFixup = ''
    autoPatchelf "$out/bin/tern"
    addDriverRunpath "$out/bin/tern"
  ''
  + lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
    # Tern skips self-registration when run from /nix/store, so emit desktop entry and icons here.
    HOME="$TMPDIR" XDG_DATA_HOME="$out/share" "$out/bin/tern" register
    test -f "$out/share/applications/so.stencil.tern.desktop"
    test -f "$out/share/icons/hicolor/256x256/apps/so.stencil.tern.png"
    "$out/bin/tern" --version
  '';

  meta = {
    description = "Terminal with the workspace wired in";
    homepage = "https://stencil.so/tern";
    license = lib.licenses.mit;
    mainProgram = "tern";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
