#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: Apache-2.0

# Download the OpenShell gateway, CLI, and Docker driver of one release for
# this Linux host, verify their checksums, and print the directory. Releases
# before 0.1.11 build the Docker driver into the gateway and have no driver
# download.
#
# usage: install-openshell.sh <version> <directory>

set -euo pipefail

if [[ "$#" -ne 2 ]]; then
  echo "usage: $0 <version> <directory>" >&2
  exit 2
fi

VERSION="$1"
DEST="$2/$VERSION"
REPO="${OPENSHELL_REPO:-ai-openshell/openshell}"
BASE="https://github.com/$REPO/releases/download/v$VERSION"

case "$(uname -m)" in
  x86_64 | amd64) ARCH=x86_64 ;;
  aarch64 | arm64) ARCH=aarch64 ;;
  *)
    echo "unsupported architecture: $(uname -m)" >&2
    exit 1
    ;;
esac
if [[ "$(uname -s)" != Linux ]]; then
  echo "the compatibility check runs on Linux only" >&2
  exit 1
fi

if [[ -x "$DEST/openshell-gateway" && -x "$DEST/openshell" ]]; then
  echo "$DEST"
  exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fetch() {
  curl -fsSL --retry 3 "$BASE/$1" -o "$tmp/$1"
}

# Archive, the checksum file that lists it, and whether it is required.
ARCHIVES=(
  "openshell-gateway-$ARCH-unknown-linux-gnu.tar.gz openshell-gateway-checksums-sha256.txt required"
  "openshell-$ARCH-unknown-linux-musl.tar.gz openshell-checksums-sha256.txt required"
  "openshell-driver-docker-$ARCH-unknown-linux-gnu.tar.gz openshell-checksums-sha256.txt optional"
)

for entry in "${ARCHIVES[@]}"; do
  read -r archive sums need <<<"$entry"
  [[ -f "$tmp/$sums" ]] || fetch "$sums"
  if [[ "$need" == optional ]] && ! grep -Fq "$archive" "$tmp/$sums"; then
    continue
  fi
  fetch "$archive"
  expected="$(awk -v name="$archive" '$2 == name || $2 == "*" name { print $1 }' "$tmp/$sums")"
  if [[ -z "$expected" ]]; then
    echo "no checksum for $archive in $sums" >&2
    exit 1
  fi
  actual="$(sha256sum "$tmp/$archive" | awk '{ print $1 }')"
  if [[ "$expected" != "$actual" ]]; then
    echo "checksum mismatch for $archive" >&2
    exit 1
  fi
  tar -xzf "$tmp/$archive" -C "$tmp"
done

mkdir -p "$DEST"
install -m 0755 "$tmp/openshell-gateway" "$tmp/openshell" "$DEST/"
if [[ -f "$tmp/openshell-driver-docker" ]]; then
  install -m 0755 "$tmp/openshell-driver-docker" "$DEST/"
fi
echo "$DEST"
