#!/usr/bin/env bash
set -euo pipefail

# Renovate strips env in postUpgradeTask; restore flakes and NIX_REMOTE=daemon.
export NIX_CONFIG="experimental-features = nix-command flakes"
export NIX_REMOTE=daemon

name=$1
pkg=packages/$name/package.nix

sed -i -E 's/vendorHash = "sha256-[^"]+";/vendorHash = lib.fakeHash;/' "$pkg"

set +e
output=$(nix build ".#$name" -L 2>&1)
status=$?
set -e

hash=$(printf '%s\n' "$output" | sed -n 's/.*got:[[:space:]]*//p' | tail -n1)

if [[ -z $hash ]]; then
	printf '%s\n' "$output" >&2
	exit "$status"
fi

sed -i "s|vendorHash = lib\.fakeHash;|vendorHash = \"$hash\";|" "$pkg"

nix build ".#$name" -L
