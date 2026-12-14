{
  lib,
  stdenv,
  autoPatchelfHook,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs_24,
  prisma_6,
  prisma-engines_6,
  ffmpeg-headless,
  geist-font,
  makeWrapper,
  openssl,
  python3,
  sqlite,
  zstd,
  nix-update-script,
}:
let
  version = "1.4.0";
  prismaEnv = {
    PRISMA_SCHEMA_ENGINE_BINARY = "${prisma-engines_6}/bin/schema-engine";
    PRISMA_QUERY_ENGINE_BINARY = "${prisma-engines_6}/bin/query-engine";
    PRISMA_QUERY_ENGINE_LIBRARY = "${prisma-engines_6}/lib/libquery_engine.node";
    PRISMA_ENGINES_CHECKSUM_IGNORE_MISSING = "1";
  };
in
buildNpmPackage (_finalAttrs: {
  pname = "readmeabook";
  inherit version;

  src = fetchFromGitHub {
    owner = "kikootwo";
    repo = "ReadMeABook";
    tag = "v${version}";
    hash = "sha256-JPiVWFT/J9Z2uSZk/vqSwun0zVjFkKR2nGK5z9GMbww=";
  };

  patches = [
    ./language-filter.patch
  ];

  nodejs = nodejs_24;
  npmDepsHash = "sha256-UHUuHaDo+Uiwemh02IlY7z1TDOQ7qnxvo6ewVg3UG3c=";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
    openssl
    python3
  ];

  buildInputs = [
    openssl
    sqlite
    stdenv.cc.cc.lib
    zstd
  ];

  env = prismaEnv // {
    PRISMA_SKIP_POSTINSTALL_GENERATE = "1";
    NEXT_TELEMETRY_DISABLED = "1";
    TURBOPACK = "0";
  };

  postPatch = ''
        substituteInPlace src/lib/utils/cover-art-url.ts \
          --replace-fail "export const THUMBNAIL_CACHE_DIR = '/app/cache/thumbnails';" \
                         "export const THUMBNAIL_CACHE_DIR = (process.env.RMAB_CACHE_DIR || '/app/cache') + '/thumbnails';"

        substituteInPlace src/lib/services/thumbnail-cache.service.ts \
          --replace-fail "const LIBRARY_CACHE_DIR = '/app/cache/library';" \
                         "const LIBRARY_CACHE_DIR = (process.env.RMAB_CACHE_DIR || '/app/cache') + '/library';"

        substituteInPlace 'src/app/api/cache/library/[filename]/route.ts' \
          --replace-fail "const LIBRARY_CACHE_DIR = '/app/cache/library';" \
                         "const LIBRARY_CACHE_DIR = (process.env.RMAB_CACHE_DIR || '/app/cache') + '/library';"

        mkdir -p src/app/fonts
        cp "${geist-font}/share/fonts/truetype/Geist[wght].ttf" src/app/fonts/Geist.ttf
        cp "${geist-font}/share/fonts/truetype/GeistMono[wght].ttf" src/app/fonts/GeistMono.ttf

        substituteInPlace src/app/layout.tsx \
          --replace-fail 'import { Geist, Geist_Mono } from "next/font/google";' \
                         'import localFont from "next/font/local";' \
          --replace-fail 'const geistSans = Geist({
      variable: "--font-geist-sans",
      subsets: ["latin"],
    });' \
                         'const geistSans = localFont({
      src: "./fonts/Geist.ttf",
      variable: "--font-geist-sans",
    });' \
          --replace-fail 'const geistMono = Geist_Mono({
      variable: "--font-geist-mono",
      subsets: ["latin"],
    });' \
                         'const geistMono = localFont({
      src: "./fonts/GeistMono.ttf",
      variable: "--font-geist-mono",
    });'
  '';

  preBuild = ''
    npx --no-install prisma generate
  '';

  installPhase = ''
    runHook preInstall

    appDir=$out/share/readmeabook
    mkdir -p "$appDir" "$out/bin"

    cp -r .next/standalone/. "$appDir/"
    cp -r .next/static "$appDir/.next/static"
    cp -r public "$appDir/public"
    cp -r prisma "$appDir/prisma"
    mkdir -p "$appDir/src/generated"
    cp -r src/generated/prisma "$appDir/src/generated/prisma"
    cp -r scripts "$appDir/scripts"
    cp package.json "$appDir/package.json"

    # Drop foreign-arch and musl prebuilds so autoPatchelfHook only patches host glibc binaries
    find "$appDir/node_modules" -type d -name prebuilds -prune | while read -r dir; do
      for p in "$dir"/*; do
        [ -e "$p" ] || continue
        if [ "$(basename "$p")" != "linux-x64" ]; then
          rm -rf "$p"
        else
          rm -f "$p"/*.musl.node
        fi
      done
    done

    makeWrapper ${lib.getExe nodejs_24} "$out/bin/readmeabook" \
      --chdir "$appDir" \
      --add-flags "$appDir/server.js" \
      --prefix PATH : "${lib.makeBinPath [ ffmpeg-headless ]}" \
      --set NODE_ENV "production" \
      --set NEXT_TELEMETRY_DISABLED "1" \
      --set NEXT_MANUAL_SIG_HANDLE "true" \
      --set PRISMA_SCHEMA_ENGINE_BINARY "${prismaEnv.PRISMA_SCHEMA_ENGINE_BINARY}" \
      --set PRISMA_QUERY_ENGINE_BINARY "${prismaEnv.PRISMA_QUERY_ENGINE_BINARY}" \
      --set PRISMA_QUERY_ENGINE_LIBRARY "${prismaEnv.PRISMA_QUERY_ENGINE_LIBRARY}" \
      --set PRISMA_ENGINES_CHECKSUM_IGNORE_MISSING "1"

    makeWrapper ${lib.getExe prisma_6} "$out/bin/readmeabook-prisma" \
      --chdir "$appDir" \
      --set PRISMA_SCHEMA_ENGINE_BINARY "${prismaEnv.PRISMA_SCHEMA_ENGINE_BINARY}" \
      --set PRISMA_QUERY_ENGINE_BINARY "${prismaEnv.PRISMA_QUERY_ENGINE_BINARY}" \
      --set PRISMA_QUERY_ENGINE_LIBRARY "${prismaEnv.PRISMA_QUERY_ENGINE_LIBRARY}" \
      --set PRISMA_ENGINES_CHECKSUM_IGNORE_MISSING "1"

    runHook postInstall
  '';

  passthru = {
    updateScript = nix-update-script { };
  };

  meta = {
    description = "Self-hosted audiobook request manager and downloader backed by Audible";
    homepage = "https://github.com/kikootwo/ReadMeABook";
    license = lib.licenses.agpl3Only;
    mainProgram = "readmeabook";
    platforms = lib.platforms.linux;
  };
})
