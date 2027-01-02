#!/usr/bin/env nix
#!nix shell nixpkgs#bash nixpkgs#curl nixpkgs#jq nixpkgs#nodejs_26 -c bash
# shellcheck shell=bash
# Updates package.json and package-lock.json to the latest Pi Roam release on npm.
set -euo pipefail

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pkg="@earendil-works/pi-roam"

manifest="$(curl -fsSL "https://registry.npmjs.org/${pkg/\//%2f}/latest")"
version="$(jq -re '.version' <<<"$manifest")"
current="$(jq -re --arg p "$pkg" '.dependencies[$p]' "$dir/package.json")"

if [[ $version == "$current" ]]; then
	echo ":: pi-roam already at ${version}"
	exit 0
fi

echo ":: pi-roam ${current} -> ${version}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
jq --arg p "$pkg" --arg v "$version" '.version = $v | .dependencies[$p] = $v' "$dir/package.json" >"$tmp/package.json"
(cd "$tmp" && HOME="$tmp" npm install --package-lock-only --ignore-scripts --no-audit --no-fund)
cp "$tmp/package.json" "$tmp/package-lock.json" "$dir/"
