#!/usr/bin/env nix
#!nix shell nixpkgs#bash nixpkgs#git nixpkgs#gnused nixpkgs#gnugrep nixpkgs#coreutils nixpkgs#nix -c bash
# shellcheck shell=bash
# usage: update.sh [--hash-only]
set -euo pipefail

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
file="$dir/package.nix"
root="$(git -C "$dir" rev-parse --show-toplevel)"
plugin="github.com/caddy-dns/desec"

if [[ ${1:-} != --hash-only ]]; then
	current="$(sed -n "s|.*\"$plugin@\\(v[^\"]*\\)\".*|\\1|p" "$file")"
	latest="$(git ls-remote --tags --refs "https://$plugin" |
		sed -n 's|.*refs/tags/\(v[0-9]*\.[0-9]*\.[0-9]*\)$|\1|p' | sort -V | tail -n1)"
	if [[ -z $latest ]]; then
		echo "no release tag found for $plugin" >&2
		exit 1
	fi
	if [[ $current == "$latest" ]]; then
		echo ":: $plugin already at $latest"
	else
		echo ":: $plugin $current -> $latest"
		sed -i "s|\"$plugin@$current\"|\"$plugin@$latest\"|" "$file"
	fi
fi

# a fixed-output path depends only on name and hash, so a stale hash still
# matches the old store path; fake it to force the fetch and read the real one
sed -i -E 's|hash = "sha256-[^"]+";|hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";|' "$file"
set +e
output="$(nix build "$root#caddy.src" --no-link 2>&1)"
status=$?
set -e
got="$(printf '%s\n' "$output" | sed -n 's/.*got:[[:space:]]*//p' | tail -n1)"
if [[ -z $got ]]; then
	printf '%s\n' "$output" >&2
	exit "$status"
fi
sed -i "s|sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=|$got|" "$file"
echo ":: caddy plugin hash $got"
nix build "$root#caddy.src" --no-link
