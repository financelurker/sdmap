#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds the web map and the Mermaid diagrams of spring-petclinic with the
# sdmap release and checks that the build is deterministic: a second build,
# with another time zone, locale and scheduler count, must give
# byte-identical files, and the queries impact and path the same answers.
#
#   .github/scripts/petclinic-map.sh SDMAP PETCLINIC_JAR WORK_DIR
set -eu

SDMAP=$(realpath "$1")
JAR=$(realpath "$2")
WORK=$3

rm -rf "$WORK"
mkdir -p "$WORK"
cp "$JAR" "$WORK/app.jar"
cat > "$WORK/sdmap.json" <<'JSON'
{
  "config_version": "0.1.0",
  "name": "Spring PetClinic",
  "snapshot": "sdmap/snapshot",
  "sources": [
    {"id": "petclinic", "type": "jar", "mode": "refreshed", "options": {"path": "app.jar"}}
  ],
  "analyzers": [{"type": "jar"}, {"type": "spring"}],
  "outputs": [
    {"type": "webmap", "path": "sdmap/map"},
    {"type": "mermaid", "path": "sdmap/mermaid"},
    {"type": "json", "path": "sdmap/json"}
  ]
}
JSON

cd "$WORK"
"$SDMAP" version
"$SDMAP" acquire --config sdmap.json
"$SDMAP" build --config sdmap.json

# In a terminal, sdmap writes in color, on standard output (help) and standard
# error (build). How it recognizes one depends on the version of Erlang/OTP.
for command in help 'build --config sdmap.json'; do
  TERM=xterm NO_COLOR='' script -qec "'$SDMAP' $command" /dev/null | grep "$(printf '\033\[1')" > /dev/null ||
    { echo "sdmap $command writes no color in a terminal" >&2; exit 1; }
done
echo "help and build write in color in a terminal"

cp -R sdmap/map first-build
cp -R sdmap/mermaid first-mermaid
cp -R sdmap/json first-json

TZ=Pacific/Kiritimati LANG=de_AT.UTF-8 LC_ALL=C ERL_FLAGS="+S 1:1" "$SDMAP" build --config sdmap.json
diff -r first-build sdmap/map
diff -r first-mermaid sdmap/mermaid
diff -r first-json sdmap/json
echo "second build is byte-identical"
rm -rf first-build first-mermaid first-json

# impact and path read the whole map: they must answer alike in another
# time zone, locale and scheduler count, too.
set -f
for args in 'impact|owners' 'impact|POST /owners/new' 'path|POST /owners/new|owners'; do
  IFS='|'
  # shellcheck disable=SC2086
  set -- $args
  unset IFS
  "$SDMAP" query "$@" --config sdmap.json --format json > first-query.json
  "$SDMAP" query "$@" --config sdmap.json
  TZ=Pacific/Kiritimati LANG=de_AT.UTF-8 LC_ALL=C ERL_FLAGS="+S 1:1" "$SDMAP" query "$@" --config sdmap.json --format json > second-query.json
  cmp first-query.json second-query.json
done
set +f
rm -f first-query.json second-query.json
echo "impact and path answer alike"
