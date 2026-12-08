{
  fetchFromGitHub,
  jellyfin-ffmpeg,
  lib,
  nv-codec-headers-12,
  nv-codec-headers-13,
  python3,
}:
let
  version = "8.1.3-silo3";

  siloOverlay = fetchFromGitHub {
    owner = "Silo-Server";
    repo = "silo-ffmpeg";
    tag = "v${version}";
    hash = "sha256-1G618QEhYAj3Ss9DxcYM0Oq60ApB8/ASVB1fZgdxc9M=";
  };
in
jellyfin-ffmpeg.overrideAttrs (old: {
  pname = "silo-ffmpeg";
  inherit version;
  __intentionallyOverridingVersion = true;

  nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ python3 ];
  # silo_subtitles_cuda needs cuMemHostAlloc/cuMemFreeHost from nv-codec-headers >= 13
  buildInputs = map (p: if p == nv-codec-headers-12 then nv-codec-headers-13 else p) (
    old.buildInputs or [ ]
  );

  configureFlags = (lib.remove "--extra-version=Jellyfin" (old.configureFlags or [ ])) ++ [
    "--extra-version=Silo"
  ];

  # apply upstream jellyfin patches first, then overlay silo's tone-mapping
  # and gpu subtitle filters into libavfilter
  postPatch = ''
    ${old.postPatch or ""}

    bash ${siloOverlay}/scripts/apply-overlay.sh .
    chmod -R u+w libavfilter
  '';

  meta = (old.meta or { }) // {
    description = "FFmpeg distribution for Silo with custom HDR tone-mapping and GPU subtitle filters";
    homepage = "https://github.com/Silo-Server/silo-ffmpeg";
    changelog = "https://github.com/Silo-Server/silo-ffmpeg/releases/tag/v${version}";
  };
})
