#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds external-app.jar, a small JAR in the Spring Boot layout whose
# classes implement an interface of the library it bundles
# (BOOT-INF/lib/external-api.jar) and call it, and external-api.jar, that
# library on its own. The app also has an enum whose constants have class
# bodies.
#
#   ./build.sh          rebuild both JARs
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

# jar_from DIR OUT: packages the files below DIR, in sorted order.
jar_from() {
  (cd "$1" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$WORK/list"
  args=""
  while IFS= read -r f; do args="$args -C $1 $f"; done < "$WORK/list"
  # shellcheck disable=SC2086
  jar --create --file "$2" --manifest "$WORK/app.mf" --date "$DATE" $args
}

JAVAC="javac --release 17 -encoding UTF-8 -g:source,lines,vars -implicit:none"
printf 'Manifest-Version: 1.0\nCreated-By: SDM test fixture\n\n' > "$WORK/app.mf"

mkdir -p "$WORK/api" "$WORK/out"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/api" $(sources api)
jar_from "$WORK/api" "$WORK/out/external-api.jar"

APP="$WORK/app"
mkdir -p "$APP/BOOT-INF/classes" "$APP/BOOT-INF/lib"
# shellcheck disable=SC2046
$JAVAC -cp "$WORK/api" -d "$APP/BOOT-INF/classes" $(sources app)
cp "$WORK/out/external-api.jar" "$APP/BOOT-INF/lib/"
jar_from "$APP" "$WORK/out/external-app.jar"

if [ "${1:-}" = "--check" ]; then
  for f in external-api.jar external-app.jar; do
    if ! cmp -s "$WORK/out/$f" "$f"; then
      echo "$f differs from a fresh build" >&2
      exit 1
    fi
  done
  echo "the JARs are reproducible"
else
  cp "$WORK/out/external-api.jar" "$WORK/out/external-app.jar" .
  echo "built external-api.jar and external-app.jar"
fi
