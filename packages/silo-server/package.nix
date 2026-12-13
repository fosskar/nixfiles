{
  lib,
  buildGo127Module,
  fetchFromGitHub,
  fetchPnpmDeps,
  go_1_27,
  libwebp,
  makeWrapper,
  nix-update-script,
  nodejs_24,
  pkg-config,
  pnpm_10,
  pnpmConfigHook,
  silo-ffmpeg,
  stdenvNoCC,
  vips,
}:
let
  # upstream has no tags or releases yet
  version = "0-unstable-2026-12-13";
  rev = "db2ac8d8ba16fca4db4988d621c497f285cc2098";

  src = fetchFromGitHub {
    owner = "Silo-Server";
    repo = "silo-server";
    inherit rev;
    hash = "sha256-xQjkxbAGwU+NVgjTgHyx7fCgMP2y8/rCGdIC6BdQckQ=";
  };

  frontend = stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "silo-server-frontend";
    inherit version src;
    sourceRoot = "${src.name}/web";

    pnpmDeps = fetchPnpmDeps {
      inherit (finalAttrs)
        pname
        version
        src
        sourceRoot
        ;
      pnpm = pnpm_10;
      fetcherVersion = 5;
      hash = "sha256-6ctkydbRH7l8xKym+sf+iWmy2q8DthY8S1G22mJZ4KI=";
    };

    nativeBuildInputs = [
      nodejs_24
      pnpm_10
      pnpmConfigHook
    ];

    # Skip pnpm run build: it runs prebuilt tsrs binary which fails on NixOS.
    buildPhase = ''
      runHook preBuild
      pnpm exec vite build
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      cp -r dist $out
      runHook postInstall
    '';
  });
in
buildGo127Module {
  pname = "silo-server";
  inherit version src;

  vendorHash = "sha256-hK8f7SYLo36HFU95+Mm3fpB2xcFCT1DyyHWmsMZocyE=";

  # go.mod bumped to 1.27.5 for stdlib fixes before staging reached nixos-unstable
  # (https://redirect.github.com/NixOS/nixpkgs/pull/599489)
  postPatch = lib.optionalString (lib.versionOlder go_1_27.version "1.27.5") ''
    substituteInPlace go.mod --replace-fail "go 1.27.5" "go ${go_1_27.version}"
  '';

  nativeBuildInputs = [
    makeWrapper
    pkg-config
  ];
  buildInputs = [
    libwebp
    vips
  ];

  subPackages = [ "cmd/silo" ];

  # web/embed.go embeds web/dist
  preBuild = ''
    cp -r ${frontend} web/dist
  '';

  ldflags = [
    "-s"
    "-w"
    "-X github.com/Silo-Server/silo-server/internal/buildinfo.revisionOverride=${rev}"
  ];

  # the tests need postgres and redis
  doCheck = false;

  # ffmpeg and ffprobe are looked up on PATH
  postInstall = ''
    wrapProgram $out/bin/silo --suffix PATH : ${lib.makeBinPath [ silo-ffmpeg ]}
  '';

  passthru = {
    inherit frontend;
    updateScript = nix-update-script {
      extraArgs = [
        "--version=branch"
        "--subpackage"
        "frontend"
      ];
    };
  };

  meta = {
    description = "Self-hosted media server with requests and Jellyfin-compatible APIs";
    homepage = "https://github.com/Silo-Server/silo-server";
    license = lib.licenses.agpl3Plus;
    mainProgram = "silo";
  };
}
