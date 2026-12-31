#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds mvc-app.jar, a small JAR in the Spring Boot layout with Spring MVC
# controllers like those of the Spring pet clinic: model attributes,
# validation with BindingResult, redirects, ModelAndView and helpers, and with
# handlers of errors, code that runs only if something uses a result, and beans and
# values that Spring injects, from the sources in this folder. The Spring and Reactor
# types in stubs/ here and in the folders of OTHERS are placeholders with the real
# names; they are compiled but not packaged.
#
#   ./build.sh          rebuild mvc-app.jar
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

# Placeholder annotations.
mkdir -p "$WORK/stubs"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/stubs" $(sources stubs)

OTHERS=../injection-app/stubs:../shop-app/stubs:../messaging-app/stubs

# The app in the Spring Boot layout.
APP="$WORK/app"
mkdir -p "$APP/BOOT-INF/classes" "$APP/META-INF"
# shellcheck disable=SC2046
$JAVAC -cp "$WORK/stubs" -sourcepath "$OTHERS" -d "$APP/BOOT-INF/classes" $(sources app/src)
cp -R app/resources/. "$APP/BOOT-INF/classes/"
mv "$APP/BOOT-INF/classes/META-INF/maven" "$APP/META-INF/maven"
rmdir "$APP/BOOT-INF/classes/META-INF"
cat > "$WORK/app.mf" <<MF
Manifest-Version: 1.0
Created-By: SDM test fixture
Main-Class: org.springframework.boot.loader.launch.JarLauncher
Start-Class: io.sdmap.mvc.MvcApplication
Spring-Boot-Classes: BOOT-INF/classes/
Spring-Boot-Lib: BOOT-INF/lib/

MF
jar_from "$APP" "$WORK/app.mf" "$WORK/mvc-app.jar"

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$WORK/mvc-app.jar" mvc-app.jar; then
    echo "mvc-app.jar is reproducible"
  else
    echo "mvc-app.jar differs from a fresh build" >&2
    exit 1
  fi
else
  cp "$WORK/mvc-app.jar" mvc-app.jar
  echo "built mvc-app.jar"
fi
