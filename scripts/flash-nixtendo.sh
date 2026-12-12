#!/usr/bin/env bash
# Copyright (c) Joel Benway
# SPDX-License-Identifier: MIT
# Flash a Nixtendo SD image (.img or .img.zst) to a whole-disk device.
# Usage: ./flash-nixtendo.sh /dev/sdX [image]
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

die() { echo "error: $*" >&2; exit 1; }

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "usage: $0 /dev/sdX [image]" >&2
  echo "Pass the WHOLE SD card device, not a partition." >&2
  [[ -n "${1:-}" ]] || lsblk -o NAME,SIZE,TYPE,TRAN,RM,MODEL >&2
  exit 1
fi

DEV="$(readlink -f -- "$1")"
[[ -b "$DEV" ]] || die "not a block device: $1"

if [[ -n "${2:-}" ]]; then
  IMG=$2
else
  mapfile -t CANDIDATES < <(find "$SCRIPT_DIR" -maxdepth 1 -type f \( -name '*.img' -o -name '*.img.zst' \) | sort)
  [[ ${#CANDIDATES[@]} -eq 1 ]] || die "pass the image path; found ${#CANDIDATES[@]} image(s) next to the script"
  IMG=${CANDIDATES[0]}
fi
[[ -f "$IMG" ]] || die "image not found: $IMG"

# Must be a whole disk, not a partition (matches /dev/sdX1 and /dev/mmcblk0p1).
[[ ! -e "/sys/class/block/$(basename "$DEV")/partition" ]] \
  || die "$DEV is a partition; pass the whole disk (e.g. /dev/sdX, not /dev/sdX1)"

# Refuse if the device or any partition is mounted.
if lsblk -no MOUNTPOINT "$DEV" 2>/dev/null | grep -q .; then
  die "$DEV (or a partition) is mounted; unmount it first"
fi

# Refuse if it is the root device.
ROOT_SRC="$(findmnt -no SOURCE / 2>/dev/null || true)"
if [[ -n "$ROOT_SRC" && "$ROOT_SRC" == "$DEV"* ]]; then
  die "$DEV is the root device"
fi

if [[ "$IMG" == *.zst ]]; then
  command -v zstd >/dev/null || die "zstd is required to flash $IMG"
  IMGSIZE=$(zstd -l -v "$IMG" | sed -n 's/^Decompressed Size:.*(\([0-9][0-9]*\) B)$/\1/p')
  [[ -n "$IMGSIZE" ]] || die "could not read the decompressed size of $IMG"
else
  IMGSIZE=$(stat -c%s "$IMG")
fi

DEVSIZE=$(lsblk -bndo SIZE "$DEV" 2>/dev/null | head -1)
DEVSIZE=${DEVSIZE:-0}
(( DEVSIZE >= IMGSIZE )) \
  || die "target ($DEVSIZE bytes) is smaller than image ($IMGSIZE bytes)"

echo "Image:  $IMG ($IMGSIZE bytes)"
echo "Target: $DEV ($DEVSIZE bytes)"
lsblk -o NAME,SIZE,TYPE,TRAN,RM,MODEL "$DEV" 2>/dev/null || true
RM=$(lsblk -ndo RM "$DEV" 2>/dev/null | tr -d '[:space:]' || true)
if [[ "$RM" != "1" ]]; then
  echo "WARNING: $DEV is not marked removable (RM=${RM:-?}); double-check it is the SD card." >&2
fi
echo

if [[ -f "$IMG.sha256" ]]; then
  echo "Verifying image checksum..."
  ( cd "$(dirname -- "$IMG")" && sha256sum -c "$(basename -- "$IMG").sha256" ) \
    || die "image checksum mismatch (download it again)"
fi

echo
read -r -p "Type the target device path ($DEV) to confirm overwrite: " CONFIRM
[[ "$CONFIRM" == "$DEV" ]] || die "confirmation did not match; aborted"

if [[ "$IMG" == *.zst ]]; then
  zstd -dc "$IMG" | sudo dd of="$DEV" bs=4M status=progress conv=fsync
else
  sudo dd if="$IMG" of="$DEV" bs=4M status=progress conv=fsync
fi
sync

echo
echo "Flashing complete. Partition table:"
sudo fdisk -l "$DEV" 2>/dev/null || true
echo
echo "Expected: p1 ~30M FAT32 starting at sector 8192; p2 Linux starting at sector 69632."
