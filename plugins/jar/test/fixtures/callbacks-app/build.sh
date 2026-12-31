#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds callbacks-app.jar, a small JAR in the Spring Boot layout with JPA
# entities whose lifecycle callbacks, entity listeners, Spring Data
# auditing and Envers auditing run when they are stored, changed, removed
# or loaded, an order whose lines are stored and removed with it
# (cascades), a default listener and a callback in META-INF/orm.xml,
# and repositories and services that store, find, search, remove and
# close orders, and one that changes them without a save. The Jakarta Persistence, Spring and Envers classes in
# stubs/ are placeholders with the real names; they are compiled but not
# packaged.
#
#   ./build.sh          rebuild callbacks-app.jar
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

mkdir -p "$WORK/stubs"
$JAVAC -d "$WORK/stubs" $(sources stubs)

APP="$WORK/app"
mkdir -p "$APP/BOOT-INF/classes" "$APP/META-INF"
$JAVAC -cp "$WORK/stubs" -d "$APP/BOOT-INF/classes" $(sources app/src)
cp -R app/resources/META-INF/maven "$APP/META-INF/maven"
cp -R app/classpath/. "$APP/BOOT-INF/classes/"
cat > "$WORK/app.mf" <<MF
Manifest-Version: 1.0
Created-By: SDM test fixture
Main-Class: org.springframework.boot.loader.launch.JarLauncher
Start-Class: io.sdmap.cb.App
Spring-Boot-Classes: BOOT-INF/classes/
Spring-Boot-Lib: BOOT-INF/lib/

MF
jar_from "$APP" "$WORK/app.mf" "$WORK/callbacks-app.jar"

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$WORK/callbacks-app.jar" callbacks-app.jar; then
    echo "callbacks-app.jar is reproducible"
  else
    echo "callbacks-app.jar differs from a fresh build" >&2
    exit 1
  fi
else
  cp "$WORK/callbacks-app.jar" callbacks-app.jar
  echo "built callbacks-app.jar"
fi
