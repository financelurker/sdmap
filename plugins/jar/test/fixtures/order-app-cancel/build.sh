#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds order-app-cancel.jar: order-app with cancel.patch applied, the
# change that the README example "One change, three views" maps. It reuses
# the sources and the build of ../order-app.
#
#   ./build.sh          rebuild order-app-cancel.jar
#   ./build.sh --check  rebuild into a temporary folder and compare bytes
#
# Needs JDK 21 (javac, jar) and patch. The output is reproducible, as the
# one of ../order-app.
set -eu

cd "$(dirname "$0")"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

cp -R ../order-app/. "$WORK/order-app/"
patch --quiet --directory="$WORK/order-app" -p1 < cancel.patch
"$WORK/order-app/build.sh" > /dev/null

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$WORK/order-app/order-app.jar" order-app-cancel.jar; then
    echo "order-app-cancel.jar is reproducible"
  else
    echo "order-app-cancel.jar differs from a fresh build" >&2
    exit 1
  fi
else
  cp "$WORK/order-app/order-app.jar" order-app-cancel.jar
  echo "built order-app-cancel.jar"
fi
