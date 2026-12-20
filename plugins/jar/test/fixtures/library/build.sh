#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds library.jar, a small library with a module descriptor, and
# library-plain.jar, the same classes without it. Their classes have the
# members that the public API tells apart: public, protected, package
# private and private members, overloads, static and deprecated methods,
# nested classes, bridge and lambda methods, final classes, and packages
# that the module exports to all, to one module, or not at all.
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

JAVAC="javac --release 17 -encoding UTF-8 -g:source,lines,vars -implicit:none -Xlint:-module"

mkdir -p "$WORK/classes/META-INF/maven/io.sdmap/library"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/classes" $(sources src)
printf 'groupId=io.sdmap\nartifactId=library\nversion=1.0.0\n' \
  > "$WORK/classes/META-INF/maven/io.sdmap/library/pom.properties"
printf 'Manifest-Version: 1.0\nCreated-By: SDM test fixture\n\n' > "$WORK/lib.mf"

# jar FILE [EXCLUDED]: the classes as a JAR, without the entry EXCLUDED.
jar_of() {
  (cd "$WORK/classes" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) |
    grep -v -x "${2:-}" > "$WORK/list" || true
  args=""
  while IFS= read -r f; do args="$args -C $WORK/classes $f"; done < "$WORK/list"
  # shellcheck disable=SC2086
  jar --create --file "$WORK/$1" --manifest "$WORK/lib.mf" --date "$DATE" $args
}

jar_of library.jar
jar_of library-plain.jar module-info.class

status=0
for f in library.jar library-plain.jar; do
  if [ "${1:-}" = "--check" ]; then
    if cmp -s "$WORK/$f" "$f"; then
      echo "$f is reproducible"
    else
      echo "$f differs from a fresh build" >&2
      status=1
    fi
  else
    cp "$WORK/$f" "$f"
    echo "built $f"
  fi
done
exit $status
