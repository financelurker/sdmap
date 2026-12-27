#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Runs the sdmap container image on the work directory left by
# petclinic-map.sh and checks that the image's base system (Alpine or Debian)
# does not change the output: built from the same snapshot and configuration,
# the map must be byte-identical to the one built there. The image also runs
# acquire, without network, but its snapshot is replaced by the reference one
# before the build, because a refreshed snapshot records its retrieval time.
#
#   .github/scripts/container-map.sh IMAGE SOURCE_DIR WORK_DIR
set -eu

IMAGE=$1
SOURCE=$(realpath "$2")
WORK=$3

rm -rf "$WORK"
mkdir -p "$WORK"
cp "$SOURCE/sdmap.json" "$SOURCE/app.jar" "$WORK/"
WORK=$(realpath "$WORK")

run() {
  docker run --rm --network none --user "$(id -u):$(id -g)" \
    -v "$WORK":/work "$IMAGE" "$@"
}

run version
run acquire --config sdmap.json
rm -rf "$WORK/sdmap/snapshot"
cp -R "$SOURCE/sdmap/snapshot" "$WORK/sdmap/snapshot"
run build --config sdmap.json
diff -r "$SOURCE/sdmap/map" "$WORK/sdmap/map"
diff -r "$SOURCE/sdmap/mermaid" "$WORK/sdmap/mermaid"
diff -r "$SOURCE/sdmap/json" "$WORK/sdmap/json"
echo "map built with $IMAGE is byte-identical"
