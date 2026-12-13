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
#                         # reloads these functions and the completion;
#                         # -v shows the output of git and the build
#
# It also loads the Bash completion of sdm from sdm-completion.sh next to it
# and completes the options of sdm-update.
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

# Runs one step of sdm-update, named by $1, with the command that follows.
# Quiet (_SDM_UPDATE_VERBOSE empty): the output of the command is captured and
# shown on standard error only if the command fails. Verbose: it is shown as it
# comes. Returns the exit code of the command.
_sdm_update_step() {
  local name="$1" out status
  shift
  printf 'sdm-update: %s ...\n' "$name"
  if [ -n "$_SDM_UPDATE_VERBOSE" ]; then
    "$@" && return
    status=$?
  else
    out="$("$@" 2>&1)" && return
    status=$?
    printf '%s\n' "$out" >&2
  fi
  printf 'sdm-update: %s failed (exit code %d)\n' "$name" "$status" >&2
  return "$status"
}

# Pulls the repository this file belongs to (fast-forward only), rebuilds the
# image and reloads this file in the current shell, so the new functions and
# completion are ready right away.
#
# By default it prints one line per step and shows the output of git and the
# build only for a step that fails. -v or --verbose shows all output.
#
# Its own options come first; the first other argument, and everything after
# it, goes to the engine's build command. -- ends its own options. So a -v
# after a build argument goes to the build (podman build -v adds a volume):
#
#   sdm-update -v
#   SDM_IMAGE=sdm:debian sdm-update --build-arg BASE=debian
#   sdm-update -v -- --no-cache
sdm-update() {
  local file="$_SDM_SHELL_FILE" engine image repo before after _SDM_UPDATE_VERBOSE=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -v | --verbose) _SDM_UPDATE_VERBOSE=1; shift ;;
      --) shift; break ;;
      *) break ;;
    esac
  done
  engine="$(_sdm_engine)"
  image="${SDM_IMAGE:-sdm}"
  repo="$(git -C "$(dirname "$file")" rev-parse --show-toplevel)" || return
  before="$(git -C "$repo" rev-parse --short HEAD)" || return
  _sdm_update_step "pulling $repo" git -C "$repo" pull --ff-only || return
  after="$(git -C "$repo" rev-parse --short HEAD)" || return
  _sdm_update_step "building image $image with $engine" \
    "$engine" build -t "$image" "$@" "$repo" || return
  # shellcheck source=/dev/null
  source "$file" || return
  if [ "$before" = "$after" ]; then
    printf 'sdm-update: done (already up to date at %s)\n' "$after"
  else
    printf 'sdm-update: done (%s..%s)\n' "$before" "$after"
  fi
}

# Completes the options of sdm-update while no build argument came yet.
_sdm_update_complete() {
  local i
  COMPREPLY=()
  for ((i = 1; i < COMP_CWORD; i++)); do
    case "${COMP_WORDS[i]}" in
      -v | --verbose) ;;
      *) return ;;
    esac
  done
  if [[ "${COMP_WORDS[COMP_CWORD]}" == -* ]]; then
    mapfile -t COMPREPLY < <(compgen -W "--verbose" -- "${COMP_WORDS[COMP_CWORD]}")
  fi
}

complete -F _sdm_update_complete sdm-update
