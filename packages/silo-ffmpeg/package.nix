{
  fetchFromGitHub,
  ffmpeg_8-full,
  jellyfin-ffmpeg,
  lib,
  nix-update-script,
  nv-codec-headers-12,
  nv-codec-headers-13,
  python3,
}:
let
  version = "8.1.3-silo9";

  # silo-ffmpeg v8.1.3-silo* targets jellyfin-ffmpeg v8.1.3-2 (see UPSTREAM.env);
  # pin through ffmpeg_8-full.override so nixpkgs' <8.1.4 compat patches still apply
  # while nixpkgs' jellyfin-ffmpeg is ahead on 8.1.4+.
  jellyfinVersion = "8.1.3-2";
  jellyfinSrc = fetchFromGitHub {
    owner = "jellyfin";
    repo = "jellyfin-ffmpeg";
    tag = "v${jellyfinVersion}";
    hash = "sha256-m6A/d7WszBzAqRAVkzN0PL0do9vZlceucDBgwT5VILE=";
  };

  baseFfmpeg =
    if lib.hasPrefix "8.1.3-" version then
      jellyfin-ffmpeg.override {
        ffmpeg_8-full = ffmpeg_8-full // {
          override =
            args:
            ffmpeg_8-full.override (
              args
              // {
                version = jellyfinVersion;
                source = jellyfinSrc;
              }
            );
        };
      }
    else
      jellyfin-ffmpeg;

  siloOverlay = fetchFromGitHub {
    owner = "Silo-Server";
    repo = "silo-ffmpeg";
    tag = "v${version}";
    hash = "sha256-0SdufcLgEIciIhRCRyTHJ3slIpbZqdBYEVRIVuZDKtI=";
  };
in
baseFfmpeg.overrideAttrs (old: {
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

  # Apply upstream jellyfin patches first, then overlay silo's libavfilter filters.
  # Stage the overlay writable first so `cp -a` inside apply-overlay.sh does not
  # mark libavfilter/ read-only before its own patches touch libavfilter/allfilters.c.
  postPatch = ''
    ${old.postPatch or ""}

    overlay=$(mktemp -d)
    cp -r ${siloOverlay}/. "$overlay"
    chmod -R u+w "$overlay"
    bash "$overlay/scripts/apply-overlay.sh" .
  '';

  passthru = (old.passthru or { }) // {
    inherit siloOverlay;
    updateScript = nix-update-script {
      extraArgs = [
        "--override-filename"
        "packages/silo-ffmpeg/package.nix"
        "--url"
        "https://github.com/Silo-Server/silo-ffmpeg"
        "--version-regex"
        "^v([0-9.]+-silo[0-9]+)$"
        "--no-src"
        "--subpackage"
        "siloOverlay"
      ];
    };
  };

  meta = (old.meta or { }) // {
    description = "FFmpeg distribution for Silo with custom HDR tone-mapping and GPU subtitle filters";
    homepage = "https://github.com/Silo-Server/silo-ffmpeg";
    changelog = "https://github.com/Silo-Server/silo-ffmpeg/releases/tag/v${version}";
  };
})
