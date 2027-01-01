{
  lib,
  rustPlatform,
  fetchFromGitHub,
  pkg-config,
  aws-lc,
  nix-update-script,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "phonetpm";
  version = "0.5.0";

  src = fetchFromGitHub {
    owner = "Lassulus";
    repo = "phonetpm";
    tag = "v${finalAttrs.version}";
    hash = "sha256-F/CX4xcuge32pPGZ66f3Y+ybOZyDBI3J7Ha/+uitl2o=";
  };

  cargoHash = "sha256-z5M3DOaNmpDjqomTJTiuAGfdeHqZPgGYMyjIjiFxOjw=";

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ aws-lc ];

  # host side only; the workspace also holds the android core
  cargoBuildFlags = [
    "-p"
    "phonetpm"
  ];
  doCheck = false;

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Android phone as a biometric ssh-agent and age backend over iroh";
    homepage = "https://github.com/Lassulus/phonetpm";
    license = lib.licenses.mit;
    mainProgram = "phonetpm";
    platforms = lib.platforms.linux;
  };
})
