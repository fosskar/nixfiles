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
  version = "0.4.3";

  src = fetchFromGitHub {
    owner = "Lassulus";
    repo = "phonetpm";
    tag = "v${finalAttrs.version}";
    hash = "sha256-14cLgKlNQOrNPzjIcu9F/wXofggjfrKeAwJdDtWg2ns=";
  };

  cargoHash = "sha256-mLC8bGyI4QEKFNLDB+z6mPUQmYlCvDtepk/g90GzKlo=";

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ aws-lc ];

  # host side only; the workspace also holds the android core
  cargoBuildFlags = [
    "-p"
    "phonetpm"
  ];
  cargoTestFlags = finalAttrs.cargoBuildFlags;

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Android phone as a biometric ssh-agent and age backend over iroh";
    homepage = "https://github.com/Lassulus/phonetpm";
    license = lib.licenses.mit;
    mainProgram = "phonetpm";
    platforms = lib.platforms.linux;
  };
})
