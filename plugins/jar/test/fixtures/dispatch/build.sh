#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds dispatch.jar, a small plain JAR whose classes call methods in the
# ways that method resolution and dispatch tell apart: through interfaces,
# default methods, super classes, super calls, final classes, and types
# of libraries that classes of the JAR extend.
#
#   ./build.sh          rebuild dispatch.jar
#   ./build.sh --check  rebuild into a temporary folder and compare bytes
#
# Needs JDK 21 (javac, jar). The output is reproducible: fixed entry dates,
# sorted entries, and a manifest without tool versions.
set -eu

cd "$(dirname "$0")"
DATE=2026-01-01T00:00:00Z
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

sources() { find "$1" -name '*.java' | LC_ALL=C sort; }

JAVAC="javac --release 17 -encoding UTF-8 -g:source,lines,vars -implicit:none"

mkdir -p "$WORK/classes"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/classes" $(sources src)

(cd "$WORK/classes" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$WORK/list"
args=""
while IFS= read -r f; do args="$args -C $WORK/classes $f"; done < "$WORK/list"
printf 'Manifest-Version: 1.0\nCreated-By: SDM test fixture\n\n' > "$WORK/app.mf"
# shellcheck disable=SC2086
jar --create --file "$WORK/dispatch.jar" --manifest "$WORK/app.mf" --date "$DATE" $args

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$WORK/dispatch.jar" dispatch.jar; then
    echo "dispatch.jar is reproducible"
  else
    echo "dispatch.jar differs from a fresh build" >&2
    exit 1
  fi
else
  cp "$WORK/dispatch.jar" dispatch.jar
  echo "built dispatch.jar"
fi
