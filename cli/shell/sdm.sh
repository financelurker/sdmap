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
#   sdm map-server start  # keeps the map in memory in a container that
#                         # stays up; query and diagram then ask it
#                         # directly, without starting a container
#   sdm update            # pulls this repository, rebuilds the image and
#                         # reloads these functions and the completion;
#                         # -v shows the output of git and the build
#
# sdm update runs here, in the shell, not in the container; the update
# command of the CLI itself only prints a hint. It also loads the Bash
# completion of sdm from sdm-completion.sh next to it.
#
# Settings, as environment variables:
#
#   SDM_ENGINE   podman or docker (default: podman if installed, else docker)
#   SDM_IMAGE    image name (default: sdm), for example sdm:debian

# This file, with symbolic links resolved, so sdm update finds the repository.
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

# Runs sdm in the container, except `sdm update`, which runs _sdm_update. The
# nearest folder, from here upwards, that holds sdm.json is mounted at /work;
# without one, nothing is mounted (enough for `sdm help` and `sdm version`).
sdm() {
  if [ "${1:-}" = update ]; then
    shift
    _sdm_update "$@"
    return
  fi

  local engine image dir label="" code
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

  # A running map server answers queries and diagrams of this project at
  # once; without one, or for anything else, the command runs in a
  # container as usual.
  if [ -f "$dir/sdm.json" ] && _sdm_servable "$@"; then
    case "${1:-} ${2:-}" in
      "map-server start" | "map-server restart")
        _sdm_map_server_start "$engine" "$image" "$dir" "${opts[@]}" -- "$@"
        return
        ;;
    esac
    _sdm_served "$dir" "$@"
    code=$?
    if [ "$code" -ne 125 ]; then return "$code"; fi
  fi

  "$engine" run "${opts[@]}" "$image" "$@"
}

# Whether the map server may answer this command line: query, diagram and
# map-server, without --config (the server serves only the sdm.json it was
# started for) and without --no-cache or --verbose, which need a run here.
_sdm_servable() {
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

# Prints the cache folder of the project whose sdm.json is in folder $1: the
# "cache" of sdm.json (relative to it), else sdm/cache.
_sdm_cache_dir() {
  local cache
  cache="$(sed -n 's/.*"cache"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$1/sdm.json" | head -n 1)"
  case "$cache" in
    "") printf '%s\n' "$1/sdm/cache" ;;
    /*) return 1 ;;
    *) printf '%s\n' "$1/$cache" ;;
  esac
}

# Sends the command line after $1 (the project folder) to the project's map
# server over 127.0.0.1, with the token of its state file, and prints the
# answer: standard error line by line, then standard output. Returns the
# server's exit code, or 125 if there is no server or it leaves the command
# to the container. See SdmCli.MapServer for the protocol.
_sdm_served() {
  local state port="" token="" key value code n line i fd
  state="$(_sdm_cache_dir "$1")/map-server.state" || return 125
  [ -r "$state" ] || return 125
  while IFS='=' read -r key value; do
    case "$key" in
      port) port="$value" ;;
      token) token="$value" ;;
    esac
  done <"$state"
  if [ -z "$port" ] || [ -z "$token" ]; then return 125; fi
  shift
  { exec {fd}<>"/dev/tcp/127.0.0.1/$port"; } 2>/dev/null || return 125
  printf 'SDM1\0%s\0-\0%s\0' "$token" "$#" >&"$fd"
  if [ "$#" -gt 0 ]; then printf '%s\0' "$@" >&"$fd"; fi
  if ! IFS= read -r code <&"$fd" || ! IFS= read -r n <&"$fd" || [ "$code" = 125 ]; then
    exec {fd}>&-
    return 125
  fi
  for ((i = 0; i < n; i++)); do
    IFS= read -r line <&"$fd"
    printf '%s\n' "$line" >&2
  done
  cat <&"$fd"
  exec {fd}>&-
  return "$code"
}

# sdm map-server start|restart with the container image: runs the map server
# in a container that stays up (named after the project folder), on the
# host's network so that it can listen on the host's 127.0.0.1, and waits
# until its map is loaded. Arguments: engine, image, project folder, the
# options of the container run, --, then the sdm command line.
_sdm_map_server_start() {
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
  name="sdm-map-server-$(printf '%s' "$dir" | cksum | cut -d ' ' -f 1)"
  if [ "$2" = restart ]; then
    _sdm_served "$dir" map-server stop >/dev/null
    for ((i = 0; i < 100; i++)); do
      [ -e "$(_sdm_cache_dir "$dir")/map-server.state" ] || break
      sleep 0.1
    done
  elif _sdm_served "$dir" map-server status >/dev/null 2>&1; then
    printf 'map server: already running\n'
    _sdm_served "$dir" map-server status
    return
  fi
  shift 2
  "$engine" rm -f "$name" >/dev/null 2>&1
  "$engine" run -d --rm --name "$name" --network host "${run_opts[@]}" "$image" \
    map-server serve "$@" >/dev/null || return 2
  for ((i = 0; i < 6000; i++)); do
    status="$(_sdm_served "$dir" map-server status 2>/dev/null)"
    if [ -n "$status" ] && [[ "$status" != *"state     loading"* ]]; then
      printf '%s\n' "$status"
      [[ "$status" == *"state     ready"* ]] && return 0
      return 2
    fi
    if ! "$engine" container inspect "$name" >/dev/null 2>&1; then
      printf 'sdm map-server: the server stopped; see: %s logs %s\n' "$engine" "$name" >&2
      return 2
    fi
    sleep 0.1
  done
  printf 'sdm map-server: the map is not loaded after 10 minutes; see: %s logs %s\n' "$engine" "$name" >&2
  return 2
}

# Runs one step of sdm update, named by $1, with the command that follows.
# Quiet (_SDM_UPDATE_VERBOSE empty): the output of the command is captured and
# shown on standard error only if the command fails. Verbose: it is shown as it
# comes. Returns the exit code of the command.
_sdm_update_step() {
  local name="$1" out status
  shift
  printf 'sdm update: %s ...\n' "$name"
  if [ -n "$_SDM_UPDATE_VERBOSE" ]; then
    "$@" && return
    status=$?
  else
    out="$("$@" 2>&1)" && return
    status=$?
    printf '%s\n' "$out" >&2
  fi
  printf 'sdm update: %s failed (exit code %d)\n' "$name" "$status" >&2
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
#   sdm update -v
#   SDM_IMAGE=sdm:debian sdm update --build-arg BASE=debian
#   sdm update -v -- --no-cache
_sdm_update() {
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
    printf 'sdm update: done (already up to date at %s)\n' "$after"
  else
    printf 'sdm update: done (%s..%s)\n' "$before" "$after"
  fi
}

