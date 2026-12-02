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
  pname = "pdfcraft-web";
  version = "0.23.1";

  src = fetchFromGitHub {
    owner = "storytold";
    repo = "pdfcraft";
    tag = "v${finalAttrs.version}";
    hash = "sha256-2Qkuzall+VKonPWw3joFYtlVq/eri5hFhgS+avOeoPc=";
  };

  cargoHash = "sha256-Lv0SSPqxq0lJE3zb0JCQKz1hSjnSThdxZnkqb54fO04=";

  nativeBuildInputs = [
    trunk
    storytold.wasm-bindgen-cli
    binaryen
    llvmPackages.bintools-unwrapped
  ];

  preBuild = storytold.stripUnusedPatches;

  buildPhase = ''
    runHook preBuild
    (cd apps/pdfcraft-web && HOME=$TMPDIR trunk build --offline --frozen --release)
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
    description = "PdfCraft PDF workbench compiled to WebAssembly, as a static site";
    homepage = "https://github.com/storytold/pdfcraft";
    license = [
      lib.licenses.mit
      lib.licenses.asl20
    ];
    platforms = lib.platforms.all;
  };
})
