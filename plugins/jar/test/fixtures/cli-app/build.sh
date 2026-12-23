#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds cli-app.jar, a small plain JAR with the commands of two command
# line programs: one with picocli (subcommands, a command method, a mixin,
# options inherited from a superclass whose call() runs the command's
# doCall()) and a shell with Spring Shell 2 and 3. The annotations in
# stubs/ are placeholders with the real names; they are compiled but not
# packaged.
#
#   ./build.sh          rebuild cli-app.jar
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

JAVAC="javac --release 17 -encoding UTF-8 -g:source,lines,vars -implicit:none"

mkdir -p "$WORK/stubs" "$WORK/classes"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/stubs" $(sources stubs)
# shellcheck disable=SC2046
$JAVAC -cp "$WORK/stubs" -d "$WORK/classes" $(sources src)
cp -R resources/. "$WORK/classes/"

(cd "$WORK/classes" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$WORK/list"
args=""
while IFS= read -r f; do args="$args -C $WORK/classes $f"; done < "$WORK/list"
printf 'Manifest-Version: 1.0\nCreated-By: SDM test fixture\nMain-Class: io.sdmap.tool.Tool\n\n' > "$WORK/app.mf"
# shellcheck disable=SC2086
jar --create --file "$WORK/cli-app.jar" --manifest "$WORK/app.mf" --date "$DATE" $args

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$WORK/cli-app.jar" cli-app.jar; then
    echo "cli-app.jar is reproducible"
  else
    echo "cli-app.jar differs from a fresh build" >&2
    exit 1
  fi
else
  cp "$WORK/cli-app.jar" cli-app.jar
  echo "built cli-app.jar"
fi
