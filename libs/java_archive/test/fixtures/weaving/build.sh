#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds plain.jar, the classes in src/ as javac compiles them,
# woven.jar, the same classes after the compiler of AspectJ wove the
# aspects in aspects/ into them, with the aspects, and load-time.jar, the
# classes and the aspects as javac compiles them, with the
# META-INF/aop.xml for AspectJ to weave them while they load.
#
#   ./build.sh          rebuild all
#   ./build.sh --check  rebuild into a temporary folder and compare bytes
#
# Needs JDK 21 (javac, jar) and curl, for AspectJ from Maven Central
# (AJ_HOME names a folder that has it already or keeps it). The output is reproducible:
# fixed entry dates, sorted entries, and a manifest without tool versions.
set -eu

cd "$(dirname "$0")"
DATE=2026-01-01T00:00:00Z
AJ_VERSION=1.9.27
AJ_SHA256=6c3b157c907a55d30b9f1a340710899ef40d2ef06ebccd08ad65715fb091c5c9
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

TOOLS="${AJ_HOME:-$WORK}/aspectjtools-$AJ_VERSION.jar"
mkdir -p "$(dirname "$TOOLS")"
[ -f "$TOOLS" ] || curl -fsSL --retry 6 --retry-all-errors -o "$TOOLS" \
  "https://repo1.maven.org/maven2/org/aspectj/aspectjtools/$AJ_VERSION/aspectjtools-$AJ_VERSION.jar"
echo "$AJ_SHA256  $TOOLS" | sha256sum -c - > /dev/null

mkdir -p "$WORK/plain" "$WORK/woven" "$WORK/load-time"
# shellcheck disable=SC2046
javac --release 17 -encoding UTF-8 -g:source,lines,vars -implicit:none -d "$WORK/plain" \
  $(find src -name '*.java' | LC_ALL=C sort)
# shellcheck disable=SC2046
java -cp "$TOOLS" org.aspectj.tools.ajc.Main -17 -encoding UTF-8 -g -nowarn \
  -cp "$TOOLS" -inpath "$WORK/plain" -d "$WORK/woven" \
  $(find aspects -name '*.java' -o -name '*.aj' | LC_ALL=C sort)

cp -R "$WORK/plain/." load-time/. "$WORK/load-time"
# shellcheck disable=SC2046
javac --release 17 -encoding UTF-8 -g:source,lines,vars -implicit:none -proc:none -nowarn \
  -cp "$WORK/plain:$TOOLS" -d "$WORK/load-time" \
  $(find aspects load-time -name '*.java' | LC_ALL=C sort)

printf 'Manifest-Version: 1.0\nCreated-By: SDM test fixture\n\n' > "$WORK/MANIFEST.MF"
for name in plain woven load-time; do
  (cd "$WORK/$name" && find . -type f ! -name '*.java' | sed 's|^\./||' | LC_ALL=C sort) > "$WORK/list"
  set --  "${1:-}"
  args=""
  while IFS= read -r f; do args="$args -C $WORK/$name $f"; done < "$WORK/list"
  # shellcheck disable=SC2086
  jar --create --file "$WORK/$name.jar" --manifest "$WORK/MANIFEST.MF" --date "$DATE" $args

  if [ "$1" = "--check" ]; then
    cmp "$WORK/$name.jar" "$name.jar"
    echo "$name.jar is reproducible"
  else
    cp "$WORK/$name.jar" "$name.jar"
  fi
done
