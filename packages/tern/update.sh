#!/usr/bin/env nix
#!nix shell nixpkgs#bash nixpkgs#curl nixpkgs#jq nixpkgs#gnused nixpkgs#nix -c bash
# shellcheck shell=bash
# Updates version, buildId, and per-arch SRI hashes from build.stencil.so stable channel.
set -euo pipefail

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
file="$dir/package.nix"

x64_json="$(curl -fsSL "https://build.stencil.so/api/products/tern/latest/linux-x86_64?channel=stable")"
arm64_json="$(curl -fsSL "https://build.stencil.so/api/products/tern/latest/linux-arm64?channel=stable")"

version="$(jq -re '.build.version' <<<"$x64_json")"
build_id="$(jq -re '.build.id' <<<"$x64_json")"
arm64_version="$(jq -re '.build.version' <<<"$arm64_json")"
arm64_build_id="$(jq -re '.build.id' <<<"$arm64_json")"

if [[ $version != "$arm64_version" || $build_id != "$arm64_build_id" ]]; then
	echo "mismatch between x86_64 (${version} / ${build_id}) and arm64 (${arm64_version} / ${arm64_build_id})" >&2
	exit 1
fi

current_version="$(sed -n 's/.*version = "\([^"]*\)";/\1/p' "$file" | head -n1)"
current_build_id="$(sed -n 's/.*buildId = "\([^"]*\)";/\1/p' "$file" | head -n1)"

if [[ $current_version == "$version" && $current_build_id == "$build_id" ]]; then
	echo ":: tern already at ${version} (${build_id})"
	exit 0
fi

x64_hex="$(jq -re '.file.sha256' <<<"$x64_json")"
arm64_hex="$(jq -re '.file.sha256' <<<"$arm64_json")"

x64_sri="$(nix hash convert --hash-algo sha256 --to sri "$x64_hex")"
arm64_sri="$(nix hash convert --hash-algo sha256 --to sri "$arm64_hex")"

echo ":: tern ${current_version} (${current_build_id}) -> ${version} (${build_id})"
sed -i -E \
	-e "s|version = \"[^\"]+\";|version = \"$version\";|" \
	-e "s|buildId = \"[^\"]+\";|buildId = \"$build_id\";|" \
	-e "/x86_64-linux = fetchurl \{/,/\};/ s|hash = \"sha256-[^\"]+\";|hash = \"$x64_sri\";|" \
	-e "/aarch64-linux = fetchurl \{/,/\};/ s|hash = \"sha256-[^\"]+\";|hash = \"$arm64_sri\";|" \
	"$file"
