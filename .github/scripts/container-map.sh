#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Runs the sdm container image on the work directory left by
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
cp "$SOURCE/sdm.json" "$SOURCE/app.jar" "$WORK/"
WORK=$(realpath "$WORK")

run() {
  docker run --rm --network none --user "$(id -u):$(id -g)" \
    -v "$WORK":/work "$IMAGE" "$@"
}

run version
run acquire
rm -rf "$WORK/sdm/snapshot"
cp -R "$SOURCE/sdm/snapshot" "$WORK/sdm/snapshot"
run build
diff -r "$SOURCE/sdm/map" "$WORK/sdm/map"
diff -r "$SOURCE/sdm/mermaid" "$WORK/sdm/mermaid"
diff -r "$SOURCE/sdm/json" "$WORK/sdm/json"
echo "map built with $IMAGE is byte-identical"
