#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: Apache-2.0

# Copy the extension protos from the pinned OpenShell release into proto/.
# With --check, fail instead when proto/ differs from that release.
#
# usage: protos.sh [--check] [extension directory]
#
# The extension directory defaults to the current directory. Its
# .openshell-version file names the pinned release.

set -euo pipefail

check=0
if [[ "${1:-}" == "--check" ]]; then
  check=1
  shift
fi
ROOT="$(cd "${1:-.}" && pwd)"
VERSION="$(tr -d '[:space:]' <"$ROOT/.openshell-version")"
REPO="${OPENSHELL_REPO:-ai-openshell/openshell}"
# The files extensions build against, and their imports. Google well-known
# types come from the code generator.
FILES=(extension.proto supervisor_middleware.proto)

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

for file in "${FILES[@]}"; do
  curl -fsSL --retry 3 \
    "https://raw.githubusercontent.com/$REPO/v$VERSION/proto/$file" \
    -o "$tmp/$file"
done
printf '%s\n' "$VERSION" >"$tmp/VERSION"

if [[ "$check" -eq 1 ]]; then
  if ! diff -r "$tmp" "$ROOT/proto"; then
    echo "::error::proto/ does not match OpenShell v$VERSION. Run actions/protos/protos.sh from the workflows repository to sync it."
    exit 1
  fi
  echo "proto/ matches OpenShell v$VERSION"
  exit 0
fi

rm -rf "$ROOT/proto"
mkdir -p "$ROOT/proto"
cp "$tmp"/* "$ROOT/proto/"
echo "proto/ synced to OpenShell v$VERSION"
