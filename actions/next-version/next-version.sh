#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: Apache-2.0

# Print the next release version of the extension in a directory. Versions
# follow the pinned OpenShell minor line: X.Y.N works with every OpenShell
# X.Y.x. N is one more than the highest existing vX.Y.* tag, or 0.
#
# usage: next-version.sh [extension directory]

set -euo pipefail

ROOT="$(cd "${1:-.}" && pwd)"
pinned="$(tr -d '[:space:]' <"$ROOT/.openshell-version")"
if [[ ! "$pinned" =~ ^([0-9]+)\.([0-9]+)\.[0-9]+$ ]]; then
  echo "the pinned OpenShell version must be a stable release, found $pinned" >&2
  exit 1
fi
line="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}"

highest="$(git -C "$ROOT" tag --list "v$line.*" |
  sed -n "s|^v$line\.\([0-9][0-9]*\)$|\1|p" | sort -n | tail -n 1)"
if [[ -z "$highest" ]]; then
  echo "$line.0"
else
  echo "$line.$((highest + 1))"
fi
