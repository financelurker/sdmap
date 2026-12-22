#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds effects-app.jar, a small JAR in the Spring Boot layout whose methods
# make their effects in a telling order, for the order and the levels of
# the queries: writes and reads around calls, a loop, try and finally, a
# lambda that runs later, events with listeners, a private method. The
# Spring types are the placeholders of ../order-app and ../events-app;
# they are compiled but not packaged.
#
#   ./build.sh          rebuild effects-app.jar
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

# jar_from DIR MANIFEST OUT: packages the files below DIR, in sorted order.
jar_from() {
  (cd "$1" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$WORK/list"
  set --  "$1" "$2" "$3"
  args=""
  while IFS= read -r f; do args="$args -C $1 $f"; done < "$WORK/list"
  # shellcheck disable=SC2086
  jar --create --file "$3" --manifest "$2" --date "$DATE" $args
}

JAVAC="javac --release 17 -encoding UTF-8 -g:source,lines,vars -implicit:none"

# Placeholder annotations, those of the two other fixtures together.
mkdir -p "$WORK/stubs" "$WORK/stub-src"
cp -R ../order-app/stubs/. ../events-app/stubs/. "$WORK/stub-src/"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/stubs" $(sources "$WORK/stub-src")

# The app in the Spring Boot layout.
APP="$WORK/app"
mkdir -p "$APP/BOOT-INF/classes" "$APP/META-INF"
# shellcheck disable=SC2046
$JAVAC -cp "$WORK/stubs" -d "$APP/BOOT-INF/classes" $(sources app/src)
cp -R app/resources/. "$APP/BOOT-INF/classes/"
mv "$APP/BOOT-INF/classes/META-INF/maven" "$APP/META-INF/maven"
rmdir "$APP/BOOT-INF/classes/META-INF"
cat > "$WORK/app.mf" <<MF
Manifest-Version: 1.0
Created-By: SDM test fixture
Main-Class: org.springframework.boot.loader.launch.JarLauncher
Start-Class: io.sdmap.effects.EffectsApplication
Spring-Boot-Classes: BOOT-INF/classes/
Spring-Boot-Lib: BOOT-INF/lib/

MF
jar_from "$APP" "$WORK/app.mf" "$WORK/effects-app.jar"

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$WORK/effects-app.jar" effects-app.jar; then
    echo "effects-app.jar is reproducible"
  else
    echo "effects-app.jar differs from a fresh build" >&2
    exit 1
  fi
else
  cp "$WORK/effects-app.jar" effects-app.jar
  echo "built effects-app.jar"
fi
