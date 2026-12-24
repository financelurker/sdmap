# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Bash functions to run sdmap from its container image, or from the release
# built in this checkout (SDMAP_ENGINE=native), as if it were installed.
# Source this file from your shell, for example by linking it into
# ~/.bashrc.d, so that every new shell loads the version of your checkout:
#
#   ln -s /path/to/sdmap/cli/shell/sdmap.sh ~/.bashrc.d/sdmap.sh
#
#   sdmap acquire           # runs in the folder that holds sdmap.json
#   sdmap build
#   sdmap run               # acquire, then build
#   sdmap map-server start  # keeps the map in memory in a container or
#                           # process that stays up; query and diagram
#                           # then ask it directly, without starting sdmap
#   sdmap update            # pulls this repository, rebuilds the image or
#                           # release and reloads these functions and the
#                           # completion; -v shows the output of git and
#                           # the build
#
# sdmap update runs here, in the shell, not in the container; the update
# command of the CLI itself only prints a hint. It also loads the Bash
# completion of sdmap from sdmap-completion.sh next to it.
#
# Settings, as environment variables:
#
#   SDMAP_ENGINE   podman, docker or native (default: podman if installed, else
#                  docker); native runs the release without a container and
#                  needs Erlang/OTP and Elixir to build it
#   SDMAP_IMAGE    image name (default: sdmap), for example sdmap:debian

# This file, with symbolic links resolved, so sdmap update finds the repository.
_SDMAP_SHELL_FILE="$(readlink -f "${BASH_SOURCE[0]}")"

# shellcheck source=sdmap-completion.sh
source "$(dirname "$_SDMAP_SHELL_FILE")/sdmap-completion.sh"

# Prints the engine to use: podman, docker or native.
_sdmap_engine() {
  if [ -n "${SDMAP_ENGINE:-}" ]; then
    printf '%s\n' "$SDMAP_ENGINE"
  elif command -v podman >/dev/null 2>&1; then
    printf 'podman\n'
  else
    printf 'docker\n'
  fi
}

# Runs the release that sdmap update built in this checkout. $1 is the folder
# that holds sdmap.json, where it runs; without one there, or with --config,
# which is relative to the current folder, it runs in the current folder.
_sdmap_native() {
  local dir="$1" bin="${_SDMAP_SHELL_FILE%/shell/*}/_build/prod/rel/sdmap/bin/sdmap" arg
  shift
  if [ ! -x "$bin" ]; then
    printf 'sdmap: the release is not built yet; build it with: sdmap update\n' >&2
    return 127
  fi
  [ -f "$dir/sdmap.json" ] || dir="$PWD"
  for arg in "$@"; do
    case "$arg" in --config | --config=*) dir="$PWD" ;; esac
  done
  (cd "$dir" && exec "$bin" "$@")
}

# Runs sdmap in the container, or with _sdmap_native if the engine is native;
# `sdmap update` runs _sdmap_update. The nearest folder, from here upwards, that
# holds sdmap.json is mounted at /work; without one, nothing is mounted (enough
# for `sdmap help` and `sdmap version`).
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
    # A maven source reads parent POMs from the local Maven repository.
    case "${1:-}" in
      acquire | run)
        if [ -d "$HOME/.m2/repository" ]; then
          opts+=(-e HOME=/home/sdmap -v "$HOME/.m2/repository:/home/sdmap/.m2/repository:ro${label:+,z}")
        fi
        ;;
    esac
  fi

  # Docker runs the container as root, rootless Podman maps root to you. This
  # keeps the files sdmap writes yours.
  if [ "$engine" = docker ]; then opts+=(--user "$(id -u):$(id -g)"); fi

  # A running map server answers queries and diagrams of this project at
  # once; without one, or for anything else, the command runs in a
  # container, or natively, as usual.
  if [ -f "$dir/sdmap.json" ] && _sdmap_servable "$@"; then
    case "${1:-} ${2:-}" in
      "map-server start" | "map-server restart")
        if [ "$engine" = native ]; then
          _sdmap_native "$dir" "$@"
          return
        fi
        _sdmap_map_server_start "$engine" "$image" "$dir" "${opts[@]}" -- "$@"
        return
        ;;
    esac
    _sdmap_color "$@"
    _sdmap_served "$dir" "$@" "${_SDMAP_COLOR[@]}"
    code=$?
    if [ "$code" -ne 125 ]; then return "$code"; fi
  fi

  if [ "$engine" = native ]; then
    _sdmap_native "$dir" "$@"
  elif [ -f "$dir/sdmap.json" ] && _sdmap_builds "$@"; then
    "$engine" run "${opts[@]}" -e SDMAP_MAP_SERVER=shell "$image" "$@"
    code=$?
    _sdmap_map_server_replace "$engine" "$image" "$dir" "${opts[@]}"
    return "$code"
  else
    "$engine" run "${opts[@]}" "$image" "$@"
  fi
}

# Whether this command line builds the map of the sdmap.json found here, so
# that its map server may have to be replaced.
_sdmap_builds() {
  local arg
  case "${1:-}" in
    build | run) ;;
    *) return 1 ;;
  esac
  for arg in "$@"; do
    case "$arg" in --config | --config=*) return 1 ;; esac
  done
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

# Sets _SDMAP_COLOR to what the map server needs besides this command line:
# --color always or never for query impact and path, whose --color auto (the
# default) depends on the terminal, which only this side knows. The rule is
# that of the sdmap command (SdmapCli.Help.terminal/1). Runs in the current
# shell, since standard output in a $(...) is never a terminal.
_sdmap_color() {
  local arg command="" color=auto option=""
  _SDMAP_COLOR=()
  if [ "${1:-}" != query ]; then return 0; fi
  shift
  for arg in "$@"; do
    if [ -n "$option" ]; then
      if [ "$option" = --color ]; then color="$arg"; fi
      option=""
      continue
    fi
    case "$arg" in
      --) return 0 ;;
      --color=*) color="${arg#*=}" ;;
      -*) if [[ "$_SDMAP_VALUE_OPTIONS" == *" $arg "* ]]; then option="$arg"; fi ;;
      *) command="${command:-$arg}" ;;
    esac
  done
  # An option without its value is an error, which the server reports.
  if [ -n "$option" ] || [ "$color" != auto ]; then return 0; fi
  case "$command" in
    impact | path) ;;
    *) return 0 ;;
  esac
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != dumb ]; then
    _SDMAP_COLOR=(--color always)
  else
    _SDMAP_COLOR=(--color never)
  fi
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

# After a build in a container: if it found that the map server runs other
# code (it then wrote replace=yes into the state file), restarts the server
# with the image and the options it had. Arguments: engine, image, project
# folder, the options of the container run.
_sdmap_map_server_replace() {
  local state key value
  local -a args=()
  state="$(_sdmap_cache_dir "$3")/map-server.state" || return 0
  grep -qs '^replace=yes$' "$state" || return 0
  # The state file of a server that ended without removing it.
  if ! _sdmap_served "$3" map-server status >/dev/null 2>&1; then
    rm -f "$state"
    return 0
  fi
  while IFS='=' read -r key value; do
    case "$key" in
      idle_timeout) args+=(--idle-timeout "$value") ;;
      max_memory) args+=(--max-memory "$value") ;;
    esac
  done <"$state"
  if _sdmap_map_server_start "$@" -- map-server restart "${args[@]}" >/dev/null; then
    printf 'note: the map server now runs this version of SDMap\n' >&2
  else
    _sdmap_served "$3" map-server stop >/dev/null 2>&1
    printf 'warning: the map server of another version of SDMap is no longer used, and no new one could be started: sdmap map-server start [outdated_map_server]\n' >&2
  fi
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

# Builds the release in the cli folder $1; the other arguments go to mix
# release. If the code does not compile, the last release stays as it is. Reads
# no input, so that no question of mix waits unseen.
_sdmap_build_release() (
  cd "$1" && shift && export MIX_ENV=prod &&
    mix local.hex --if-missing --force &&
    mix deps.get --only prod --check-locked &&
    mix release --overwrite "$@"
) </dev/null

# Pulls the repository this file belongs to (fast-forward only), rebuilds the
# image, or the release with SDMAP_ENGINE=native, and reloads this file in the
# current shell, so the new functions and completion are ready right away.
#
# By default it prints one line per step and shows the output of git and the
# build only for a step that fails. -v or --verbose shows all output.
#
# Its own options come first; the first other argument, and everything after
# it, goes to the build command (podman build, docker build or mix release).
# -- ends its own options. So a -v after a build argument goes to the build
# (podman build -v adds a volume):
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
  if [ "$engine" = native ]; then
    _sdmap_update_step "building the release" \
      _sdmap_build_release "${file%/shell/*}" "$@" || return
  else
    _sdmap_update_step "building image $image with $engine" \
      "$engine" build -t "$image" "$@" "$repo" || return
  fi
  # shellcheck source=/dev/null
  source "$file" || return
  if [ "$before" = "$after" ]; then
    printf 'sdmap update: done (already up to date at %s)\n' "$after"
  else
    printf 'sdmap update: done (%s..%s)\n' "$before" "$after"
  fi
}

