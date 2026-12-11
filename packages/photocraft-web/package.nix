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
      version = "0.2.130";
      hash = "sha256-9Og1O/6/VC3sc5hBjoIWBErmLW2UHGMsTQO+6+m/dng=";
    };

    cargoDeps = rustPlatform.fetchCargoVendor {
      inherit src;
      inherit (src) pname version;
      hash = "sha256-j81sUf1m5yXU4FJfGj7GV+hdqVCV8mRmNb0QIsMCjqw=";
    };
  };
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "photocraft-web";
  version = "0.24.6";

  src = fetchFromGitHub {
    owner = "storytold";
    repo = "photocraft";
    tag = "v${finalAttrs.version}";
    hash = "sha256-x9Y8LQIQuoEZyIYXjTjbaD26ZWOEqJMDS4jhPA1+wto=";
  };

  cargoHash = "sha256-fsbGGMrBPgFK6iyuF+yccnrzfPFdP7ETSbJn/Ot0BZI=";

  nativeBuildInputs = [
    trunk
    wasm-bindgen-cli
    binaryen
    llvmPackages.bintools-unwrapped
  ];

  env.PHOTOCRAFT_BUILD_SHA = finalAttrs.src.tag;

  # fetchCargoVendor skips [[patch.unused]] crates, so offline cargo cannot resolve those patches
  preBuild = ''
    for crate in $(sed -n '/^\[\[patch.unused\]\]/{n;s/^name = "\(.*\)"$/\1/p}' Cargo.lock); do
      sed -i "/^\[patch.crates-io\]/,/^\[/{/^$crate = /d}" Cargo.toml
    done
    sed -i '/^\[\[patch.unused\]\]/,$d' Cargo.lock
  '';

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
