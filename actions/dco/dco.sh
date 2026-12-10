#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: Apache-2.0

# Developer Certificate of Origin check: every non-merge commit in base..head
# carries a Signed-off-by trailer with its author's email address.
#
# usage: dco.sh <base> <head>

set -euo pipefail

if [[ "$#" -ne 2 ]]; then
  echo "usage: $0 <base> <head>" >&2
  exit 2
fi

failed=0
checked=0
while read -r sha; do
  checked=$((checked + 1))
  email="$(git log -1 --format=%ae "$sha")"
  if git log -1 --format='%(trailers:key=Signed-off-by,valueonly)' "$sha" | grep -Fqi "<$email>"; then
    echo "signed off: $sha"
  else
    echo "::error::Commit $sha has no Signed-off-by trailer for its author. Amend it with git commit --amend --signoff, or sign off every commit with git rebase --signoff."
    failed=1
  fi
done < <(git rev-list --no-merges "$1..$2")

echo "checked $checked commits"
exit "$failed"
