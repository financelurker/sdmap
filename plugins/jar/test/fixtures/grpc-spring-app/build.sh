#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds grpc-spring-app.jar, a small Spring Boot app with grpc-spring
# (net.devh) services and clients, from the sources in this folder and the
# generated gRPC code of ../grpc-app (its proto/, api/src/ and the greeter
# package of app/src/). The grpc-spring and Spring annotations in stubs/,
# the Spring and Spring gRPC ones in ../spring-grpc-app/stubs/org/ and the
# grpc-java placeholders in ../grpc-app/stubs/ carry the real names; they
# are compiled but not packaged. The code generated from orders.proto sits
# in a bundled module JAR (orders-api) below BOOT-INF/lib/, the rest in
# BOOT-INF/classes/.
#
#   ./build.sh          rebuild grpc-spring-app.jar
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
printf 'Manifest-Version: 1.0\nCreated-By: SDM test fixture\n\n' > "$WORK/lib.mf"

GRPC=../grpc-app

# Placeholders for grpc-java, protobuf, Spring, Spring gRPC and grpc-spring.
mkdir -p "$WORK/stubs"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/stubs" $(sources $GRPC/stubs) $(sources ../spring-grpc-app/stubs/org) \
  $(sources stubs)

# Stand-ins for the bundled grpc-stub and grpc-spring libraries: only their
# coordinates.
mkdir -p "$WORK/lib-grpc" "$WORK/lib-devh"
cp -R $GRPC/lib/. "$WORK/lib-grpc/"
cp -R lib/. "$WORK/lib-devh/"
jar_from "$WORK/lib-grpc" "$WORK/lib.mf" "$WORK/grpc-stub-1.86.0.jar"
jar_from "$WORK/lib-devh" "$WORK/lib.mf" "$WORK/grpc-spring-boot-starter-3.1.0.RELEASE.jar"

# The module with the code generated from proto/orders.proto.
API="$WORK/api"
mkdir -p "$API"
# shellcheck disable=SC2046
$JAVAC -cp "$WORK/stubs" -d "$API" $(sources $GRPC/api/src)
cp -R $GRPC/api/resources/. "$API/"
jar_from "$API" "$WORK/lib.mf" "$WORK/orders-api-1.0.0.jar"

# The app in the Spring Boot layout.
APP="$WORK/app"
mkdir -p "$APP/BOOT-INF/classes" "$APP/BOOT-INF/lib" "$APP/META-INF"
# shellcheck disable=SC2046
$JAVAC -cp "$WORK/stubs:$API" -d "$APP/BOOT-INF/classes" \
  $(sources $GRPC/app/src/io/sdmap/grpc/greeter) $(sources app/src)
cp -R app/resources/. "$APP/BOOT-INF/classes/"
mv "$APP/BOOT-INF/classes/META-INF/maven" "$APP/META-INF/maven"
rmdir "$APP/BOOT-INF/classes/META-INF"
cp "$WORK/grpc-stub-1.86.0.jar" "$WORK/grpc-spring-boot-starter-3.1.0.RELEASE.jar" \
  "$WORK/orders-api-1.0.0.jar" "$APP/BOOT-INF/lib/"
cat > "$WORK/app.mf" <<MF
Manifest-Version: 1.0
Created-By: SDM test fixture
Main-Class: org.springframework.boot.loader.launch.JarLauncher
Start-Class: io.sdmap.dgrpc.DevhApplication
Spring-Boot-Version: 4.1.0
Spring-Boot-Classes: BOOT-INF/classes/
Spring-Boot-Lib: BOOT-INF/lib/

MF
jar_from "$APP" "$WORK/app.mf" "$WORK/grpc-spring-app.jar"

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$WORK/grpc-spring-app.jar" grpc-spring-app.jar; then
    echo "grpc-spring-app.jar is reproducible"
  else
    echo "grpc-spring-app.jar differs from a fresh build" >&2
    exit 1
  fi
else
  cp "$WORK/grpc-spring-app.jar" grpc-spring-app.jar
  echo "built grpc-spring-app.jar"
fi
