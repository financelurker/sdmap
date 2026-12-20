#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds petclinic-thymeleaf-app.jar, a small JAR in the Spring Boot layout
# with Thymeleaf templates like the Spring pet clinic (a layout with the
# navigation, forms, lists and message keys), from the
# sources in this folder. The Spring annotations in stubs/ are placeholders
# with the real names; they are compiled but not packaged.
#
#   ./build.sh          rebuild petclinic-thymeleaf-app.jar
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

# Stand-ins for the bundled libraries (thymeleaf-spring6): only their
# coordinates, one JAR per folder of libs/.
mkdir -p "$WORK/libs"
printf 'Manifest-Version: 1.0\nCreated-By: SDM test fixture\n\n' > "$WORK/lib.mf"
for dir in libs/*/; do
  name=$(basename "$dir")
  jar_from "$dir" "$WORK/lib.mf" "$WORK/libs/$name.jar"
done

# The app in the Spring Boot layout.
APP="$WORK/app"
mkdir -p "$APP/BOOT-INF/classes" "$APP/BOOT-INF/lib" "$APP/META-INF"
# shellcheck disable=SC2046
$JAVAC -cp "$WORK/stubs" -d "$APP/BOOT-INF/classes" $(sources app/src)
cp -R app/resources/. "$APP/BOOT-INF/classes/"
mv "$APP/BOOT-INF/classes/META-INF/maven" "$APP/META-INF/maven"
rmdir "$APP/BOOT-INF/classes/META-INF"
cp "$WORK"/libs/*.jar "$APP/BOOT-INF/lib/"
cat > "$WORK/app.mf" <<MF
Manifest-Version: 1.0
Created-By: SDM test fixture
Main-Class: org.springframework.boot.loader.launch.JarLauncher
Start-Class: io.sdmap.petclinic.PetClinicApplication
Spring-Boot-Classes: BOOT-INF/classes/
Spring-Boot-Lib: BOOT-INF/lib/

MF
jar_from "$APP" "$WORK/app.mf" "$WORK/petclinic-thymeleaf-app.jar"

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$WORK/petclinic-thymeleaf-app.jar" petclinic-thymeleaf-app.jar; then
    echo "petclinic-thymeleaf-app.jar is reproducible"
  else
    echo "petclinic-thymeleaf-app.jar differs from a fresh build" >&2
    exit 1
  fi
else
  cp "$WORK/petclinic-thymeleaf-app.jar" petclinic-thymeleaf-app.jar
  echo "built petclinic-thymeleaf-app.jar"
fi
