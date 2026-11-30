#!/usr/bin/env nix
#!nix shell nixpkgs#bash nixpkgs#curl nixpkgs#jq nixpkgs#gnused nixpkgs#nix -c bash
# shellcheck shell=bash
# Updates version, OpenWrt pkgRelease (-rN), and SRI hash from the latest
# GitHub release asset for aarch64_cortex-a53.
set -euo pipefail

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
file="$dir/package.nix"
arch="aarch64_cortex-a53"

curl_args=(-fsSL -H "Accept: application/vnd.github+json" -H "User-Agent: nixfiles-updater")
token="${GITHUB_TOKEN:-${FORGE_TOKEN:-}}"
if [[ -n $token ]]; then
	curl_args+=(-H "Authorization: Bearer $token")
fi

release="$(curl "${curl_args[@]}" "https://api.github.com/repos/vernette/beszel-agent-openwrt/releases/latest")"
asset="$(jq -re --arg arch "$arch" '
	.assets[]
	| select(.name | test("^beszel-agent-[^-]+-r[0-9]+_" + $arch + "\\.apk$"))
	| "\(.name)\t\(.browser_download_url)"
' <<<"$release" | head -n1)"

name="${asset%%$'\t'*}"
url="${asset#*$'\t'}"
rest="${name#beszel-agent-}"
version="${rest%%-*}"
rest="${rest#*-}"
pkg_release="${rest%%_*}"

current_version="$(sed -n 's/.*version = "\([^"]*\)";/\1/p' "$file" | head -n1)"
current_release="$(sed -n 's/.*pkgRelease = "\([^"]*\)";/\1/p' "$file" | head -n1)"

if [[ $current_version == "$version" && $current_release == "$pkg_release" ]]; then
	echo ":: beszel-agent-openwrt already at ${version}-${pkg_release}"
	exit 0
fi

hash="$(nix store prefetch-file --json "$url" | jq -re '.hash')"
echo ":: beszel-agent-openwrt ${current_version}-${current_release} -> ${version}-${pkg_release}"
sed -i -E \
	-e "s|pkgRelease = \"[^\"]+\";|pkgRelease = \"$pkg_release\";|" \
	-e "s|version = \"[^\"]+\";|version = \"$version\";|" \
	-e "s|hash = \"sha256-[^\"]+\";|hash = \"$hash\";|" \
	"$file"
