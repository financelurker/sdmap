#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds modules-core.jar and modules-web.jar, two modules of one
# application as plain JARs: the web module calls the core module, extends
# a class of it, gets a bean of it injected, implements an interface of it,
# has the repository of an entity of it and hands tasks to threads by classes
# of it; the core module reads a table.
# The Spring and JPA types are the placeholders of ../callbacks-app,
# ../order-app and ../injection-app; they are compiled but not packaged.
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

mkdir -p "$WORK/stubs" "$WORK/stub-src" "$WORK/core" "$WORK/web" "$WORK/out"
cp -R ../callbacks-app/stubs/. ../order-app/stubs/. ../injection-app/stubs/. "$WORK/stub-src/"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/stubs" $(sources "$WORK/stub-src")
# shellcheck disable=SC2046
$JAVAC -cp "$WORK/stubs" -d "$WORK/core" $(sources core)
cp core/schema.sql "$WORK/core/"
jar_from "$WORK/core" "$WORK/out/modules-core.jar"
# shellcheck disable=SC2046
$JAVAC -cp "$WORK/stubs:$WORK/core" -d "$WORK/web" $(sources web)
jar_from "$WORK/web" "$WORK/out/modules-web.jar"

if [ "${1:-}" = "--check" ]; then
  for f in modules-core.jar modules-web.jar; do
    if ! cmp -s "$WORK/out/$f" "$f"; then
      echo "$f differs from a fresh build" >&2
      exit 1
    fi
  done
  echo "the JARs are reproducible"
else
  cp "$WORK/out/modules-core.jar" "$WORK/out/modules-web.jar" .
  echo "built modules-core.jar and modules-web.jar"
fi
