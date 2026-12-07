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
  pname = "photocraft-web";
  version = "0.24.2";

  src = fetchFromGitHub {
    owner = "storytold";
    repo = "photocraft";
    tag = "v${finalAttrs.version}";
    hash = "sha256-1r969AFHATy0sTjewUwcA0Bt51Xmo/9HVpGWEjy8DZA=";
  };

  cargoHash = "sha256-2zSsHiGb261PiWfwgYhhemaWrGW6T22jbnqtX1teu78=";

  nativeBuildInputs = [
    trunk
    storytold.wasm-bindgen-cli_0_2_130
    binaryen
    llvmPackages.bintools-unwrapped
  ];

  env.PHOTOCRAFT_BUILD_SHA = finalAttrs.src.tag;

  preBuild = storytold.stripUnusedPatches;

  buildPhase = ''
    runHook preBuild
    (cd apps/photocraft-web && HOME=$TMPDIR trunk build --offline --frozen --release)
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
    description = "PhotoCraft image editor compiled to WebAssembly, as a static site";
    homepage = "https://github.com/storytold/photocraft";
    license = [
      lib.licenses.mit
      lib.licenses.asl20
    ];
    platforms = lib.platforms.all;
  };
})
