#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Checks the LICENSES folder of the sdm release: the license texts are there,
# and DEPENDENCIES.md lists every application in lib/ and the runtime system
# (erts-*) with its version. Application names have no hyphen, so the first
# one in a folder name starts the version.
#
#   .github/scripts/release-licenses.sh RELEASE_DIR
set -eu

REL=$1
LICENSES="$REL/LICENSES"
status=0

for text in AGPL-3.0-only.txt Apache-2.0.txt BSD-2-Clause-Leaflet.txt CC-BY-4.0.txt; do
  if [ ! -s "$LICENSES/$text" ]; then
    echo "missing license text: $text" >&2
    status=1
  fi
done

for dir in "$REL"/lib/*-* "$REL"/erts-*; do
  base=$(basename "$dir")
  app=${base%%-*}
  vsn=${base#*-}
  if ! grep -qF "| \`$app\` | $vsn |" "$LICENSES/DEPENDENCIES.md"; then
    echo "not in DEPENDENCIES.md: $app $vsn" >&2
    status=1
  fi
done

[ "$status" -eq 0 ] && echo "license list of $REL is complete"
exit "$status"
