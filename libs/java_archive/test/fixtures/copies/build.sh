#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds copies.jar, a plain JAR of the classes in src/, whose methods
# copy values between objects in the shapes that SdmapJavaArchive.Copies reads.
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

mkdir -p "$WORK/classes"
# shellcheck disable=SC2046
javac --release 17 -encoding UTF-8 -g:source,lines,vars -implicit:none -d "$WORK/classes" \
  $(find src -name '*.java' | LC_ALL=C sort)

printf 'Manifest-Version: 1.0\nCreated-By: SDM test fixture\n\n' > "$WORK/MANIFEST.MF"
(cd "$WORK/classes" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$WORK/list"
args=""
while IFS= read -r f; do args="$args -C $WORK/classes $f"; done < "$WORK/list"
# shellcheck disable=SC2086
jar --create --file "$WORK/copies.jar" --manifest "$WORK/MANIFEST.MF" --date "$DATE" $args

if [ "${1:-}" = "--check" ]; then
  cmp "$WORK/copies.jar" copies.jar
  echo "copies.jar is reproducible"
else
  cp "$WORK/copies.jar" copies.jar
fi
