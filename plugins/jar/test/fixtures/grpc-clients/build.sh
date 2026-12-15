#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds three small Spring Boot apps that call the greeter that
# ../spring-grpc-app/spring-grpc-app.jar serves (spring.application.name
# "greeter", sdm.greeter.v1.Greeter), each configured another way:
#
#   plain-client.jar   plain grpc-java: forTarget("dns:///Greeter:443") and
#                      forAddress("greeter", 9090)
#   spring-client.jar  Spring gRPC: @ImportGrpcClients on the channel
#                      "greeter" (spring.grpc.client.channel.greeter.target),
#                      createChannel("legacy") (Spring gRPC 1.0's
#                      spring.grpc.client.channels.legacy.address) and
#                      createChannel("dns:///greeter:443")
#   devh-client.jar    grpc-spring: @GrpcClient("greeter")
#                      (grpc.client.greeter.address) and @GrpcClient("other")
#                      (grpc.client.GLOBAL.address)
#
# The generated gRPC code comes from ../grpc-app (the greeter package of
# app/src/); the annotations and placeholders of ../grpc-app/stubs/,
# ../spring-grpc-app/stubs/ and ../grpc-spring-app/stubs/ carry the real
# names and are compiled but not packaged.
#
#   ./build.sh          rebuild the three JARs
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
SPRING=../spring-grpc-app
DEVH=../grpc-spring-app

mkdir -p "$WORK/stubs"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/stubs" $(sources $GRPC/stubs) $(sources $SPRING/stubs) \
  $(sources $DEVH/stubs/net/devh/boot/grpc/client) $(sources $DEVH/stubs/org)

# Stand-ins for the bundled libraries: only their coordinates.
for lib in grpc:$GRPC/lib:grpc-stub-1.86.0 spring:$SPRING/lib:spring-grpc-core-1.1.2 \
  devh:$DEVH/lib:grpc-spring-boot-starter-3.1.0; do
  name=${lib%%:*}; rest=${lib#*:}; dir=${rest%%:*}; file=${rest#*:}
  mkdir -p "$WORK/lib-$name"
  cp -R "$dir/." "$WORK/lib-$name/"
  jar_from "$WORK/lib-$name" "$WORK/lib.mf" "$WORK/$file.jar"
done

# app NAME START_CLASS LIBRARY...: builds NAME-client.jar from NAME/ in the
# Spring Boot layout, with the greeter's generated code and the libraries.
app() {
  name=$1; start=$2; shift 2
  APP="$WORK/$name"
  mkdir -p "$APP/BOOT-INF/classes" "$APP/BOOT-INF/lib" "$APP/META-INF"
  # shellcheck disable=SC2046
  $JAVAC -cp "$WORK/stubs" -d "$APP/BOOT-INF/classes" \
    $(sources $GRPC/app/src/org/sdm/grpc/greeter) $(sources "$name/src")
  cp -R "$name/resources/." "$APP/BOOT-INF/classes/"
  mv "$APP/BOOT-INF/classes/META-INF/maven" "$APP/META-INF/maven"
  rmdir "$APP/BOOT-INF/classes/META-INF"
  for lib in "$@"; do cp "$WORK/$lib.jar" "$APP/BOOT-INF/lib/"; done
  cat > "$WORK/$name.mf" <<MF
Manifest-Version: 1.0
Created-By: SDM test fixture
Main-Class: org.springframework.boot.loader.launch.JarLauncher
Start-Class: $start
Spring-Boot-Version: 4.1.0
Spring-Boot-Classes: BOOT-INF/classes/
Spring-Boot-Lib: BOOT-INF/lib/

MF
  jar_from "$APP" "$WORK/$name.mf" "$WORK/$name-client.jar"
}

app plain org.sdm.clients.plain.TargetClient grpc-stub-1.86.0
app spring org.sdm.clients.spring.ClientApplication grpc-stub-1.86.0 spring-grpc-core-1.1.2
app devh org.sdm.clients.devh.NamedClient grpc-stub-1.86.0 grpc-spring-boot-starter-3.1.0

status=0
for name in plain spring devh; do
  if [ "${1:-}" = "--check" ]; then
    if cmp -s "$WORK/$name-client.jar" "$name-client.jar"; then
      echo "$name-client.jar is reproducible"
    else
      echo "$name-client.jar differs from a fresh build" >&2
      status=1
    fi
  else
    cp "$WORK/$name-client.jar" "$name-client.jar"
    echo "built $name-client.jar"
  fi
done
exit $status
