#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds addresses.jar, a plain JAR of the classes in src/ and inline/,
# whose methods assemble paths and URIs in the shapes that
# SdmapJavaArchive.Addresses reads. inline/ is compiled with
# -XDstringConcat=inline, so that its concatenation uses StringBuilder as
# code compiled for Java 8 does. The Spring class in stubs/ is a
# placeholder with the real name; it is compiled but not packaged.
#
#   ./build.sh          rebuild addresses.jar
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

mkdir -p "$WORK/stubs" "$WORK/classes"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/stubs" $(sources stubs)
# shellcheck disable=SC2046
$JAVAC -cp "$WORK/stubs" -d "$WORK/classes" $(sources src)
# shellcheck disable=SC2046
$JAVAC -XDstringConcat=inline -cp "$WORK/stubs:$WORK/classes" -d "$WORK/classes" $(sources inline)

printf 'Manifest-Version: 1.0\nCreated-By: SDM test fixture\n\n' > "$WORK/MANIFEST.MF"
(cd "$WORK/classes" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$WORK/list"
args=""
while IFS= read -r f; do args="$args -C $WORK/classes $f"; done < "$WORK/list"
# shellcheck disable=SC2086
jar --create --file "$WORK/addresses.jar" --manifest "$WORK/MANIFEST.MF" --date "$DATE" $args

if [ "${1:-}" = "--check" ]; then
  cmp "$WORK/addresses.jar" addresses.jar
  echo "addresses.jar is reproducible"
else
  cp "$WORK/addresses.jar" addresses.jar
fi
