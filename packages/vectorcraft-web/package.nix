{
  lib,
  callPackage,
  rustPlatform,
  fetchFromGitHub,
  trunk,
  binaryen,
  llvmPackages,
  nix-update-script,
}:
let
  storytold = callPackage ../../lib/storytold-wasm.nix { };
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "vectorcraft-web";
  version = "0.25.2";

  src = fetchFromGitHub {
    owner = "storytold";
    repo = "vectorcraft";
    tag = "v${finalAttrs.version}";
    hash = "sha256-ghy/ws5FbLHHXQVSOygEvDLVjsHgy4co0nhirJjmElE=";
  };

  cargoHash = "sha256-BcFnqi6aqCiwZtjcWg84yYv53OpMQiCjquxAdq5Lylc=";

  nativeBuildInputs = [
    trunk
    storytold.wasm-bindgen-cli
    binaryen
    llvmPackages.bintools-unwrapped
  ];

  preBuild = storytold.stripUnusedPatches;

  buildPhase = ''
    runHook preBuild
    (cd apps/vectorcraft-web && HOME=$TMPDIR trunk build --offline --frozen --release)
    runHook postBuild
  '';

  passthru.updateScript = nix-update-script { };

  # the test suite targets the native workspace, not the wasm bundle
  doCheck = false;

  installPhase = ''
    runHook preInstall
    cp -r dist/web $out
    runHook postInstall
  '';

  meta = {
    description = "VectorCraft vector illustration editor compiled to WebAssembly, as a static site";
    homepage = "https://github.com/storytold/vectorcraft";
    license = [
      lib.licenses.mit
      lib.licenses.asl20
    ];
    platforms = lib.platforms.all;
  };
})
