#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds copies.jar, a small plain JAR whose classes copy values between
# objects: through getters and setters, fields, conversions, local
# variables and the constructor of a record, and in ways that are no copy.
#
#   ./build.sh          rebuild copies.jar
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
jar --create --file "$WORK/copies.jar" --manifest "$WORK/app.mf" --date "$DATE" $args

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$WORK/copies.jar" copies.jar; then
    echo "copies.jar is reproducible"
  else
    echo "copies.jar differs from a fresh build" >&2
    exit 1
  fi
else
  cp "$WORK/copies.jar" copies.jar
  echo "built copies.jar"
fi
