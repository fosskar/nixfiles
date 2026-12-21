#!/usr/bin/env nix
#!nix shell nixpkgs#bash nixpkgs#curl nixpkgs#jq nixpkgs#nix -c bash
# shellcheck shell=bash
# Updates sources.json from the Pi Roam stable manifest.
set -euo pipefail

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
file="$dir/sources.json"

manifest="$(curl -fsSL "https://dl.earendil.com/pi-roam/stable/manifest.json")"

build="$(jq -re '.build' <<<"$manifest")"
current_build="$(jq -re '.build' "$file")"

if [[ $build == "$current_build" ]]; then
	echo ":: pi-roam already at ${build}"
	exit 0
fi

to_sri() {
	nix hash convert --hash-algo sha256 --to sri "$1"
}

node_version="$(jq -re '.node' <<<"$manifest")"
pi_env_version="$(jq -re '.piEnv' <<<"$manifest")"

roam_file="$(jq -re '.pieces["pi-roam"].file' <<<"$manifest")"
roam_hash="$(to_sri "$(jq -re '.pieces["pi-roam"].sha256' <<<"$manifest")")"

node_x64_file="$(jq -re '.pieces.node["linux-x64"].file' <<<"$manifest")"
node_x64_hash="$(to_sri "$(jq -re '.pieces.node["linux-x64"].sha256' <<<"$manifest")")"

node_arm64_file="$(jq -re '.pieces.node["linux-arm64"].file' <<<"$manifest")"
node_arm64_hash="$(to_sri "$(jq -re '.pieces.node["linux-arm64"].sha256' <<<"$manifest")")"

pi_env_json='{}'
while IFS= read -r plat; do
	env_file="$(jq -re --arg p "$plat" '.pieces.piEnv[$p].file' <<<"$manifest")"
	env_hash="$(to_sri "$(jq -re --arg p "$plat" '.pieces.piEnv[$p].sha256' <<<"$manifest")")"
	pi_env_json="$(jq --arg p "$plat" --arg f "$env_file" --arg h "$env_hash" \
		'. + {($p): {file: $f, hash: $h}}' <<<"$pi_env_json")"
done < <(jq -re '.pieces.piEnv | keys | sort[]' <<<"$manifest")

echo ":: pi-roam ${current_build} -> ${build}"
jq -n \
	--arg build "$build" \
	--arg nodeVersion "$node_version" \
	--arg piEnvVersion "$pi_env_version" \
	--arg roamFile "$roam_file" \
	--arg roamHash "$roam_hash" \
	--arg nodeX64File "$node_x64_file" \
	--arg nodeX64Hash "$node_x64_hash" \
	--arg nodeArm64File "$node_arm64_file" \
	--arg nodeArm64Hash "$node_arm64_hash" \
	--argjson piEnv "$pi_env_json" \
	'{
    build: $build,
    nodeVersion: $nodeVersion,
    piEnvVersion: $piEnvVersion,
    piRoam: { file: $roamFile, hash: $roamHash },
    node: {
      "x86_64-linux": { file: $nodeX64File, hash: $nodeX64Hash },
      "aarch64-linux": { file: $nodeArm64File, hash: $nodeArm64Hash }
    },
    piEnv: $piEnv
  }' >"$file"
