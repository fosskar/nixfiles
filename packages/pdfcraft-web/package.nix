{
  lib,
  fetchCrate,
  buildWasmBindgenCli,
  rustPlatform,
  fetchFromGitHub,
  trunk,
  binaryen,
  llvmPackages,
  nix-update-script,
}:
let
  # trunk requires the wasm-bindgen version pinned in Cargo.lock; nixpkgs ships 0.2.127
  wasm-bindgen-cli = buildWasmBindgenCli rec {
    src = fetchCrate {
      pname = "wasm-bindgen-cli";
      version = "0.2.129";
      hash = "sha256-pcecKQd7E8Opw6bkFoE569epUi7gh5qpQF1e5PJY6V8=";
    };

    cargoDeps = rustPlatform.fetchCargoVendor {
      inherit src;
      inherit (src) pname version;
      hash = "sha256-vmUrWVU7kPJJxO5qIVeAkwQyWDELO1Z4Z5gitz2kco8=";
    };
  };
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "pdfcraft-web";
  version = "0.23.2";

  src = fetchFromGitHub {
    owner = "storytold";
    repo = "pdfcraft";
    tag = "v${finalAttrs.version}";
    hash = "sha256-vtTyfe4I65pcPxSBg9jaXex8LF9s23sFitPBT3/GXOw=";
  };

  cargoHash = "sha256-XmJ1BXzxoIokmqZmYdVOMMfn2XkcVBwjH9N8ZlraGOs=";

  nativeBuildInputs = [
    trunk
    wasm-bindgen-cli
    binaryen
    llvmPackages.bintools-unwrapped
  ];

  # fetchCargoVendor skips [[patch.unused]] crates, so offline cargo cannot resolve those patches
  preBuild = ''
    for crate in $(sed -n '/^\[\[patch.unused\]\]/{n;s/^name = "\(.*\)"$/\1/p}' Cargo.lock); do
      sed -i "/^\[patch.crates-io\]/,/^\[/{/^$crate = /d}" Cargo.toml
    done
    sed -i '/^\[\[patch.unused\]\]/,$d' Cargo.lock
  '';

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
