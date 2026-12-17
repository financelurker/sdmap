#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds the web map and the Mermaid diagrams of spring-petclinic with the
# sdm release and checks that the build is deterministic: a second build,
# with another time zone, locale and scheduler count, must give
# byte-identical files, and the queries impact and path the same answers.
#
#   .github/scripts/petclinic-map.sh SDM PETCLINIC_JAR WORK_DIR
set -eu

SDM=$(realpath "$1")
JAR=$(realpath "$2")
WORK=$3

rm -rf "$WORK"
mkdir -p "$WORK"
cp "$JAR" "$WORK/app.jar"
cat > "$WORK/sdm.json" <<'JSON'
{
  "config_version": "0.1.0",
  "name": "Spring PetClinic",
  "snapshot": "sdm/snapshot",
  "sources": [
    {"id": "petclinic", "type": "jar", "mode": "refreshed", "options": {"path": "app.jar"}}
  ],
  "analyzers": [{"type": "jar"}, {"type": "spring"}],
  "outputs": [
    {"type": "webmap", "path": "sdm/map"},
    {"type": "mermaid", "path": "sdm/mermaid"},
    {"type": "json", "path": "sdm/json"}
  ]
}
JSON

cd "$WORK"
"$SDM" version
"$SDM" acquire
"$SDM" build
cp -R sdm/map first-build
cp -R sdm/mermaid first-mermaid
cp -R sdm/json first-json

TZ=Pacific/Kiritimati LANG=de_AT.UTF-8 LC_ALL=C ERL_FLAGS="+S 1:1" "$SDM" build
diff -r first-build sdm/map
diff -r first-mermaid sdm/mermaid
diff -r first-json sdm/json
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
  "$SDM" query "$@" --format json > first-query.json
  "$SDM" query "$@"
  TZ=Pacific/Kiritimati LANG=de_AT.UTF-8 LC_ALL=C ERL_FLAGS="+S 1:1" "$SDM" query "$@" --format json > second-query.json
  cmp first-query.json second-query.json
done
set +f
rm -f first-query.json second-query.json
echo "impact and path answer alike"
