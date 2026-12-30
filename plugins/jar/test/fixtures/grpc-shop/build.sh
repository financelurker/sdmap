#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds a shop that serves two gRPC services (proto/shop.proto) and a
# checkout that calls both of them in one method:
#
#   shop-server.jar     Spring gRPC: PricingEndpoint (shop.v1.Pricing) and
#                       WarehouseEndpoint (shop.v1.Warehouse), as @GrpcService
#                       beans of the application "shop"
#   checkout-client.jar grpc-spring: CheckoutService with two stubs
#                       injected by @GrpcClient("shop")
#                       (grpc.client.shop.address); ChannelConfig's
#                       ManagedChannel and stub @Beans, which plain
#                       Spring injects: RefundService (by @Qualifier),
#                       ReturnService (a stub bean), QuoteService (one
#                       of three channels, unnamed) and StockService (a
#                       target from an environment variable); and
#                       AuditClient and StockCheck, which build their
#                       stubs on channels of GrpcChannels, plain code;
#                       IndirectService, whose requests are made in a
#                       method reference and in lambdas (Optional.map,
#                       CompletableFuture.supplyAsync, a retry helper)
#
# The gRPC code in api/ comes from protoc 37.0 (protobuf 4.37.0) with
# protoc-gen-grpc-java 1.86.0; the message classes stand in for protoc's
# (only what the code uses). The annotations and placeholders of
# ../grpc-app/stubs/, ../spring-grpc-app/stubs/, ../grpc-spring-app/stubs/
# and the Spring bean annotations of ../shop-app/stubs/ and
# ../http-clients-app/stubs/ carry the real names and are compiled but
# not packaged.
#
#   ./build.sh          rebuild the two JARs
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
  $(sources $DEVH/stubs/net/devh/boot/grpc/client) \
  $(sources ../shop-app/stubs/org/springframework/beans) \
  ../http-clients-app/stubs/org/springframework/beans/factory/annotation/Qualifier.java

# Stand-ins for the bundled libraries: only their coordinates.
for lib in grpc:$GRPC/lib:grpc-stub-1.86.0 spring:$SPRING/lib:spring-grpc-core-1.1.2 \
  devh:$DEVH/lib:grpc-spring-boot-starter-3.1.0; do
  name=${lib%%:*}; rest=${lib#*:}; dir=${rest%%:*}; file=${rest#*:}
  mkdir -p "$WORK/lib-$name"
  cp -R "$dir/." "$WORK/lib-$name/"
  jar_from "$WORK/lib-$name" "$WORK/lib.mf" "$WORK/$file.jar"
done

# app NAME OUT START_CLASS LIBRARY...: builds OUT.jar from NAME/ in the
# Spring Boot layout, with the shop's gRPC code and the libraries.
app() {
  name=$1; out=$2; start=$3; shift 3
  APP="$WORK/$name"
  mkdir -p "$APP/BOOT-INF/classes" "$APP/BOOT-INF/lib" "$APP/META-INF"
  # shellcheck disable=SC2046
  $JAVAC -cp "$WORK/stubs" -d "$APP/BOOT-INF/classes" $(sources api) $(sources "$name/src")
  cp -R "$name/resources/." "$APP/BOOT-INF/classes/"
  mv "$APP/BOOT-INF/classes/META-INF/maven" "$APP/META-INF/maven"
  rmdir "$APP/BOOT-INF/classes/META-INF"
  for lib in "$@"; do cp "$WORK/$lib.jar" "$APP/BOOT-INF/lib/"; done
  cat > "$WORK/$out.mf" <<MF
Manifest-Version: 1.0
Created-By: SDM test fixture
Main-Class: org.springframework.boot.loader.launch.JarLauncher
Start-Class: $start
Spring-Boot-Version: 4.1.0
Spring-Boot-Classes: BOOT-INF/classes/
Spring-Boot-Lib: BOOT-INF/lib/

MF
  jar_from "$APP" "$WORK/$out.mf" "$WORK/$out.jar"
}

app server shop-server io.sdmap.shop.server.ShopServer grpc-stub-1.86.0 spring-grpc-core-1.1.2
app client checkout-client io.sdmap.shop.client.CheckoutApplication grpc-stub-1.86.0 \
  grpc-spring-boot-starter-3.1.0

status=0
for out in shop-server checkout-client; do
  if [ "${1:-}" = "--check" ]; then
    if cmp -s "$WORK/$out.jar" "$out.jar"; then
      echo "$out.jar is reproducible"
    else
      echo "$out.jar differs from a fresh build" >&2
      status=1
    fi
  else
    cp "$WORK/$out.jar" "$out.jar"
    echo "built $out.jar"
  fi
done
exit $status
