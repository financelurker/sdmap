# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Bash functions to run sdm from its container image as if it were installed.
# Source this file from your shell, for example by linking it into
# ~/.bashrc.d, so that every new shell loads the version of your checkout:
#
#   ln -s /path/to/software-documentation-map/cli/shell/sdm.sh ~/.bashrc.d/sdm.sh
#
#   sdm acquire           # runs the image in the folder that holds sdm.json
#   sdm build
#   sdm run               # acquire, then build
#   sdm-update            # pulls this repository, rebuilds the image and
#                         # reloads these functions and the completion
#
# It also loads the Bash completion of sdm from sdm-completion.sh next to it.
#
# Settings, as environment variables:
#
#   SDM_ENGINE   podman or docker (default: podman if installed, else docker)
#   SDM_IMAGE    image name (default: sdm), for example sdm:debian

# This file, with symbolic links resolved, so sdm-update finds the repository.
_SDM_SHELL_FILE="$(readlink -f "${BASH_SOURCE[0]}")"

# shellcheck source=sdm-completion.sh
source "$(dirname "$_SDM_SHELL_FILE")/sdm-completion.sh"

# Prints the container engine to use.
_sdm_engine() {
  if [ -n "${SDM_ENGINE:-}" ]; then
    printf '%s\n' "$SDM_ENGINE"
  elif command -v podman >/dev/null 2>&1; then
    printf 'podman\n'
  else
    printf 'docker\n'
  fi
}

# Runs sdm in the container. The nearest folder, from here upwards, that holds
# sdm.json is mounted at /work; without one, nothing is mounted (enough for
# `sdm help` and `sdm version`).
sdm() {
  local engine image dir label=""
  engine="$(_sdm_engine)"
  image="${SDM_IMAGE:-sdm}"
  local -a opts=(--rm -i)
  if [ -t 0 ] && [ -t 1 ]; then opts+=(-t); fi

  dir="$PWD"
  while [ "$dir" != / ] && [ ! -f "$dir/sdm.json" ]; do dir="$(dirname "$dir")"; done

  if [ -f "$dir/sdm.json" ]; then
    # With SELinux enforcing, the container may read the folder only once it
    # is relabeled.
    if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then label=":Z"; fi
    opts+=(-v "$dir:/work$label")
  fi

  # Docker runs the container as root, rootless Podman maps root to you. This
  # keeps the files sdm writes yours.
  if [ "$engine" = docker ]; then opts+=(--user "$(id -u):$(id -g)"); fi

  "$engine" run "${opts[@]}" "$image" "$@"
}

# Pulls the repository this file belongs to (fast-forward only), rebuilds the
# image and reloads this file in the current shell, so the new functions and
# completion are ready right away. Arguments go to the engine's build
# command, for example:
#
#   SDM_IMAGE=sdm:debian sdm-update --build-arg BASE=debian
sdm-update() {
  local file="$_SDM_SHELL_FILE" engine repo
  engine="$(_sdm_engine)"
  repo="$(git -C "$(dirname "$file")" rev-parse --show-toplevel)" || return
  git -C "$repo" pull --ff-only || return
  "$engine" build -t "${SDM_IMAGE:-sdm}" "$@" "$repo" || return
  # shellcheck source=/dev/null
  source "$file"
}
