#!/usr/bin/env bash
# Copyright (c) Joel Benway
# SPDX-License-Identifier: MIT
# Seed the Cachix cache with everything the SD image needs to build.
# Usage: CACHIX_AUTH_TOKEN=... scripts/seed-cache.sh [cache-name]
set -euo pipefail

CACHE=${1:-nixtendo}
cd "$(dirname "$0")/.."

[[ -n "${CACHIX_AUTH_TOKEN:-}" ]] \
  || { echo "error: set CACHIX_AUTH_TOKEN (see 'cachix authtoken')" >&2; exit 1; }

if command -v cachix >/dev/null; then
  CACHIX=$(command -v cachix)
else
  CACHIX="$(nix build --no-link --print-out-paths nixpkgs#cachix)/bin/cachix"
fi

image=$(nix build .#sdImage --no-link --print-out-paths)
drv=$(nix-store -q --deriver "$image")

# Build inputs only: drop derivations, sources, and the image/ext4 outputs
# themselves (several GiB each, and rebuilt on every run anyway).
mapfile -t paths < <(
  nix-store -qR --include-outputs "$drv" |
    grep -v '\.drv$' |
    grep -vE -- '-source$|\.tar\.(gz|xz|bz2|zst)$' |
    grep -vE 'nixos-image-sd-card|ext4-fs'
)

echo "Pushing ${#paths[@]} store paths to $CACHE.cachix.org ..."
printf '%s\0' "${paths[@]}" | xargs -0 -n 1000 "$CACHIX" push "$CACHE"
echo "Done. The release workflow now substitutes these instead of rebuilding."
