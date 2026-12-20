# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Bash functions to run sdmap from its container image as if it were installed.
# Source this file from your shell, for example by linking it into
# ~/.bashrc.d, so that every new shell loads the version of your checkout:
#
#   ln -s /path/to/software-documentation-map/cli/shell/sdmap.sh ~/.bashrc.d/sdmap.sh
#
#   sdmap acquire           # runs the image in the folder that holds sdmap.json
#   sdmap build
#   sdmap run               # acquire, then build
#   sdmap map-server start  # keeps the map in memory in a container that
#                           # stays up; query and diagram then ask it
#                           # directly, without starting a container
#   sdmap update            # pulls this repository, rebuilds the image and
#                           # reloads these functions and the completion;
#                           # -v shows the output of git and the build
#
# sdmap update runs here, in the shell, not in the container; the update
# command of the CLI itself only prints a hint. It also loads the Bash
# completion of sdmap from sdmap-completion.sh next to it.
#
# Settings, as environment variables:
#
#   SDMAP_ENGINE   podman or docker (default: podman if installed, else docker)
#   SDMAP_IMAGE    image name (default: sdmap), for example sdmap:debian

# This file, with symbolic links resolved, so sdmap update finds the repository.
_SDMAP_SHELL_FILE="$(readlink -f "${BASH_SOURCE[0]}")"

# shellcheck source=sdmap-completion.sh
source "$(dirname "$_SDMAP_SHELL_FILE")/sdmap-completion.sh"

# Prints the container engine to use.
_sdmap_engine() {
  if [ -n "${SDMAP_ENGINE:-}" ]; then
    printf '%s\n' "$SDMAP_ENGINE"
  elif command -v podman >/dev/null 2>&1; then
    printf 'podman\n'
  else
    printf 'docker\n'
  fi
}

# Runs sdmap in the container, except `sdmap update`, which runs _sdmap_update. The
# nearest folder, from here upwards, that holds sdmap.json is mounted at /work;
# without one, nothing is mounted (enough for `sdmap help` and `sdmap version`).
sdmap() {
  if [ "${1:-}" = update ]; then
    shift
    _sdmap_update "$@"
    return
  fi

  local engine image dir label="" code
  engine="$(_sdmap_engine)"
  image="${SDMAP_IMAGE:-sdmap}"
  local -a opts=(--rm -i)
  if [ -t 0 ] && [ -t 1 ]; then opts+=(-t); fi

  dir="$PWD"
  while [ "$dir" != / ] && [ ! -f "$dir/sdmap.json" ]; do dir="$(dirname "$dir")"; done

  if [ -f "$dir/sdmap.json" ]; then
    # With SELinux enforcing, the container may read the folder only once it
    # is relabeled.
    if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then label=":Z"; fi
    opts+=(-v "$dir:/work$label")
  fi

  # Docker runs the container as root, rootless Podman maps root to you. This
  # keeps the files sdmap writes yours.
  if [ "$engine" = docker ]; then opts+=(--user "$(id -u):$(id -g)"); fi

  # A running map server answers queries and diagrams of this project at
  # once; without one, or for anything else, the command runs in a
  # container as usual.
  if [ -f "$dir/sdmap.json" ] && _sdmap_servable "$@"; then
    case "${1:-} ${2:-}" in
      "map-server start" | "map-server restart")
        _sdmap_image_present "$engine" "$image" || return
        _sdmap_map_server_start "$engine" "$image" "$dir" "${opts[@]}" -- "$@"
        return
        ;;
    esac
    _sdmap_served "$dir" "$@"
    code=$?
    if [ "$code" -ne 125 ]; then return "$code"; fi
  fi

  _sdmap_image_present "$engine" "$image" || return
  "$engine" run "${opts[@]}" "$image" "$@"
}

# Whether the image is there. Without this check, the engine would look for
# a missing image in a registry (Podman even asks which one); sdmap update
# builds it instead. Arguments: engine, image.
_sdmap_image_present() {
  if ! "$1" image inspect "$2" >/dev/null 2>&1; then
    printf 'sdmap: image %s not found; run sdmap update\n' "$2" >&2
    return 2
  fi
}

# Whether the map server may answer this command line: query, diagram and
# map-server, without --config (the server serves only the sdmap.json it was
# started for) and without --no-cache or --verbose, which need a run here.
_sdmap_servable() {
  case "${1:-}" in
    query | diagram | map-server) ;;
    *) return 1 ;;
  esac
  local arg
  for arg in "$@"; do
    case "$arg" in
      --config | --config=* | --no-cache | --verbose | -h | --help) return 1 ;;
    esac
  done
}

# _sdmap_cache_dir and _sdmap_served, the client of the map server, are in
# sdmap-completion.sh, which completes elements with them.

# sdmap map-server start|restart with the container image: runs the map server
# in a container that stays up (named after the project folder), on the
# host's network so that it can listen on the host's 127.0.0.1, and waits
# until its map is loaded. Arguments: engine, image, project folder, the
# options of the container run, --, then the sdmap command line.
_sdmap_map_server_start() {
  local engine="$1" image="$2" dir="$3" name status i
  shift 3
  local -a run_opts=()
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do
    case "$1" in
      -i | -t | --rm) ;;
      *) run_opts+=("$1") ;;
    esac
    shift
  done
  shift
  name="sdmap-map-server-$(printf '%s' "$dir" | cksum | cut -d ' ' -f 1)"
  if [ "$2" = restart ]; then
    _sdmap_served "$dir" map-server stop >/dev/null
    for ((i = 0; i < 100; i++)); do
      [ -e "$(_sdmap_cache_dir "$dir")/map-server.state" ] || break
      sleep 0.1
    done
  elif _sdmap_served "$dir" map-server status >/dev/null 2>&1; then
    printf 'map server: already running\n'
    _sdmap_served "$dir" map-server status
    return
  fi
  shift 2
  "$engine" rm -f "$name" >/dev/null 2>&1
  "$engine" run -d --rm --name "$name" --network host "${run_opts[@]}" "$image" \
    map-server serve "$@" >/dev/null || return 2
  for ((i = 0; i < 6000; i++)); do
    status="$(_sdmap_served "$dir" map-server status 2>/dev/null)"
    if [ -n "$status" ] && [[ "$status" != *"state     loading"* ]]; then
      printf '%s\n' "$status"
      [[ "$status" == *"state     ready"* ]] && return 0
      return 2
    fi
    if ! "$engine" container inspect "$name" >/dev/null 2>&1; then
      printf 'sdmap map-server: the server stopped; see: %s logs %s\n' "$engine" "$name" >&2
      return 2
    fi
    sleep 0.1
  done
  printf 'sdmap map-server: the map is not loaded after 10 minutes; see: %s logs %s\n' "$engine" "$name" >&2
  return 2
}

# Runs one step of sdmap update, named by $1, with the command that follows.
# Quiet (_SDMAP_UPDATE_VERBOSE empty): the output of the command is captured and
# shown on standard error only if the command fails. Verbose: it is shown as it
# comes. Returns the exit code of the command.
_sdmap_update_step() {
  local name="$1" out status
  shift
  printf 'sdmap update: %s ...\n' "$name"
  if [ -n "$_SDMAP_UPDATE_VERBOSE" ]; then
    "$@" && return
    status=$?
  else
    out="$("$@" 2>&1)" && return
    status=$?
    printf '%s\n' "$out" >&2
  fi
  printf 'sdmap update: %s failed (exit code %d)\n' "$name" "$status" >&2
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
#   sdmap update -v
#   SDMAP_IMAGE=sdmap:debian sdmap update --build-arg BASE=debian
#   sdmap update -v -- --no-cache
_sdmap_update() {
  local file="$_SDMAP_SHELL_FILE" engine image repo before after _SDMAP_UPDATE_VERBOSE=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -v | --verbose) _SDMAP_UPDATE_VERBOSE=1; shift ;;
      --) shift; break ;;
      *) break ;;
    esac
  done
  engine="$(_sdmap_engine)"
  image="${SDMAP_IMAGE:-sdmap}"
  repo="$(git -C "$(dirname "$file")" rev-parse --show-toplevel)" || return
  before="$(git -C "$repo" rev-parse --short HEAD)" || return
  _sdmap_update_step "pulling $repo" git -C "$repo" pull --ff-only || return
  after="$(git -C "$repo" rev-parse --short HEAD)" || return
  _sdmap_update_step "building image $image with $engine" \
    "$engine" build -t "$image" "$@" "$repo" || return
  # shellcheck source=/dev/null
  source "$file" || return
  if [ "$before" = "$after" ]; then
    printf 'sdmap update: done (already up to date at %s)\n' "$after"
  else
    printf 'sdmap update: done (%s..%s)\n' "$before" "$after"
  fi
}

