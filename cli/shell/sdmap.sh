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
#   sdmap init              # asks for the engine and notes it
#   sdmap add               # makes the folder here a project of SDMap
#   sdmap acquire           # works on the project here, from any of its
#                           # folders
#   sdmap build
#   sdmap run               # acquire, then build
#   sdmap server start  # keeps the map in memory in a container or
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
#   SDMAP_ENGINE   podman, docker or native (default: the engine of sdmap init,
#                  else podman if installed, else docker); native runs the
#                  release without a container and needs Erlang/OTP and Elixir
#                  to build it
#   SDMAP_IMAGE    image name (default: sdmap), for example sdmap:debian

# This file, with symbolic links resolved, so sdmap update finds the repository.
_SDMAP_SHELL_FILE="$(readlink -f "${BASH_SOURCE[0]}")"

# shellcheck source=sdmap-completion.sh
source "$(dirname "$_SDMAP_SHELL_FILE")/sdmap-completion.sh"

# Prints the engine to use: podman, docker or native.
_sdmap_engine() {
  local noted=""
  if _sdmap_dirs && [ -r "$_SDMAP_CONFIG/config.json" ]; then
    noted="$(sed -n 's/.*"engine"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p' "$_SDMAP_CONFIG/config.json" | head -n 1)"
  fi
  if [ -n "${SDMAP_ENGINE:-}" ]; then
    printf '%s\n' "$SDMAP_ENGINE"
  elif [ -n "$noted" ]; then
    printf '%s\n' "$noted"
  elif command -v podman >/dev/null 2>&1; then
    printf 'podman\n'
  else
    printf 'docker\n'
  fi
}

# Runs the release that sdmap update built in this checkout, here; it finds
# the project itself.
_sdmap_native() {
  local bin="${_SDMAP_SHELL_FILE%/shell/*}/_build/prod/rel/sdmap/bin/sdmap"
  if [ ! -x "$bin" ]; then
    printf 'sdmap: the release is not built yet; build it with: sdmap update\n' >&2
    return 127
  fi
  "$bin" "$@"
}

# Adds to the array opts what the container needs for a project of SDMap,
# or for sdmap init and add: the user's folders of SDMap (_sdmap_dirs) and
# the folders $@ (the project's, or the one to add), each at its own path,
# so that the paths in config.json hold in the container too, and HOME and
# the XDG variables that lead to them. The runtime folder stays out, since
# a container cannot check who may enter it; the server's state file is in
# the state folder then (_sdmap_state_file). With $label set, SELinux
# relabels them for all containers (:z), since a server and a command share
# them.
_sdmap_mount_project() {
  local folder
  _sdmap_dirs || return 0
  opts+=(-e "HOME=$HOME" -e "XDG_CONFIG_HOME=${_SDMAP_CONFIG%/sdmap}" -e "XDG_CACHE_HOME=${_SDMAP_CACHE%/sdmap}")
  opts+=(-e "XDG_DATA_HOME=${_SDMAP_DATA%/sdmap}" -e "XDG_STATE_HOME=${_SDMAP_STATE%/sdmap}" -w "$(pwd -P)")
  mkdir -p "$_SDMAP_CONFIG" "$_SDMAP_CACHE" "$_SDMAP_DATA" "$_SDMAP_STATE"
  for folder in "$_SDMAP_CONFIG" "$_SDMAP_CACHE" "$_SDMAP_DATA" "$_SDMAP_STATE" "$@"; do
    opts+=(-v "$folder:$folder${label:+:z}")
  done
}

# Runs sdmap in the container, or with _sdmap_native if the engine is native;
# `sdmap update` runs _sdmap_update. The container gets the user's folders of
# SDMap and the folders of the maps the command works on, each at its own
# path (_sdmap_mount_project): those that acquire, build, run, clean and open
# name (or all, with --all), those that query and diagram ask, the project
# here for diagnose, the folder of the file that --config names, the folder
# that add adds; none for server, which reads only the folders of SDMap.
sdmap() {
  if [ "${1:-}" = update ]; then
    shift
    _sdmap_update "$@"
    return
  fi

  local engine image dir label="" code
  engine="$(_sdmap_engine)"
  # sdmap init --engine runs with the engine it chooses.
  if [ "${1:-}" = init ]; then engine="$(_sdmap_init_engine "$@")" || engine="$(_sdmap_engine)"; fi
  image="${SDMAP_IMAGE:-sdmap}"
  local -a opts=(--rm -i)
  if [ -t 0 ] && [ -t 1 ]; then opts+=(-t); fi

  local config="" root
  local -a roots=()
  config="$(_sdmap_config_option "$@")"
  dir=""
  local name
  case "${1:-}" in
    diagnose) if [ -z "$config" ] && _sdmap_project; then dir="$_SDMAP_ROOT"; fi ;;
    query | diagram)
      # All maps, or those of --map.
      if [ -z "$config" ]; then
        while IFS=$'\t' read -r name root; do roots+=("$root"); done < <(_sdmap_query_maps "$@")
      fi
      ;;
  esac
  # With SELinux enforcing, the container may read a folder only once it is
  # relabeled.
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then label=":Z"; fi

  if [ "$engine" != native ]; then
    # The folders of the maps the command works on.
    if [ -n "$config" ]; then
      roots=("$(dirname -- "$config")")
    elif [ "${#roots[@]}" -gt 0 ]; then
      :
    elif [ -n "$dir" ]; then
      roots=("$dir")
    else
      case "${1:-}" in
        acquire | build | run | clean | open)
          while IFS=$'\t' read -r name root; do roots+=("$root"); done < <(_sdmap_target_roots "$@")
          ;;
        add) roots=("$(_sdmap_add_folder "$@")") ;;
      esac
    fi
    _sdmap_mount_project "${roots[@]}"
    # A maven source reads parent POMs from the local Maven repository.
    case "${1:-}" in
      acquire | run)
        if [ -d "$HOME/.m2/repository" ]; then
          opts+=(-v "$HOME/.m2/repository:$HOME/.m2/repository:ro${label:+,z}")
        fi
        ;;
    esac
  fi

  # Docker runs the container as root, rootless Podman maps root to you. This
  # keeps the files sdmap writes yours.
  if [ "$engine" = docker ]; then opts+=(--user "$(id -u):$(id -g)"); fi

  # The running server of the user answers queries and diagrams at once;
  # without one, or for anything else, the command runs in a container, or
  # natively, as usual.
  if _sdmap_servable "$@"; then
    case "${1:-} ${2:-}" in
      "server start" | "server restart")
        if [ "$engine" = native ]; then
          _sdmap_native "$@"
          return
        fi
        _sdmap_server_start "$engine" "$image" "${opts[@]}" -- "$@"
        return
        ;;
    esac
    _sdmap_color "$@"
    _sdmap_served "$@" "${_SDMAP_COLOR[@]}"
    code=$?
    if [ "$code" -ne 125 ]; then return "$code"; fi
  fi

  if [ "$engine" = native ]; then
    _sdmap_native "$@"
  elif [ "${1:-}" = open ]; then
    _sdmap_open "$engine" "$image" "${opts[@]}" -- "$@"
  elif _sdmap_builds "$@"; then
    # The container cannot reach the server: this side tells it.
    "$engine" run "${opts[@]}" -e SDMAP_SERVER=shell "$image" "$@"
    code=$?
    # The server reads only the folders of SDMap.
    opts=(--rm -i)
    _sdmap_mount_project
    if [ "$engine" = docker ]; then opts+=(--user "$(id -u):$(id -g)"); fi
    if ! _sdmap_server_replace "$engine" "$image" "${opts[@]}"; then
      while IFS=$'\t' read -r name root; do
        if [ "$1" = clean ]; then
          _sdmap_served server forget "$name" >/dev/null
        elif [ "$code" -ne 2 ]; then
          _sdmap_served server reload "$name" >/dev/null
        fi
      done < <(_sdmap_target_roots "$@")
    fi
    return "$code"
  else
    "$engine" run "${opts[@]}" "$image" "$@"
  fi
}

# Prints the engine that sdmap init (the command line $@) names, if it names
# one of podman, docker and native; returns 1 otherwise.
_sdmap_init_engine() {
  local arg next=""
  for arg in "$@"; do
    if [ -n "$next" ]; then
      case "$arg" in podman | docker | native) printf '%s\n' "$arg"; return 0 ;; esac
      return 1
    fi
    case "$arg" in
      --engine) next=1 ;;
      --engine=podman | --engine=docker | --engine=native) printf '%s\n' "${arg#*=}"; return 0 ;;
    esac
  done
  return 1
}

# Prints the folder that sdmap add (the command line $@) adds, with links
# resolved: its folder argument, else the current one.
_sdmap_add_folder() {
  local folder="" skip="" arg
  shift
  for arg in "$@"; do
    if [ -n "$skip" ]; then skip=""; continue; fi
    case "$arg" in
      --name | --source) skip=1 ;;
      -*) ;;
      *) folder="${folder:-$arg}" ;;
    esac
  done
  (cd "${folder:-.}" 2>/dev/null && pwd -P) || printf '%s\n' "$PWD"
}

# Prints the names and folders, separated by a tab, of the maps that
# acquire, build, run, clean or open (the command line $@) name, or of all
# with --all; unknown names are left to sdmap, which reports them.
_sdmap_target_roots() {
  local arg name path all="" skip=""
  local -A named=()
  shift
  for arg in "$@"; do
    if [ -n "$skip" ]; then skip=""; continue; fi
    case "$arg" in
      --all) all=1 ;;
      --config) skip=1 ;;
      -*) ;;
      *) named["$arg"]=1 ;;
    esac
  done
  _sdmap_dirs || return 0
  while IFS=$'\t' read -r name path; do
    if [ -n "$all" ] || [ -n "${named[$name]:-}" ]; then printf '%s\t%s\n' "$name" "$path"; fi
  done < <(_sdmap_projects)
}

# Prints the value of --config on the command line $@, made absolute, if any.
_sdmap_config_option() {
  local arg next="" value=""
  for arg in "$@"; do
    if [ -n "$next" ]; then value="$arg"; break; fi
    case "$arg" in
      --config) next=1 ;;
      --config=*) value="${arg#*=}"; break ;;
    esac
  done
  [ -n "$value" ] || return 0
  case "$value" in /*) ;; *) value="$PWD/$value" ;; esac
  printf '%s\n' "$value"
}

# sdmap open with a container engine: the container prints the path of the
# web map (--print), and the browser of the host opens it, as the CLI would:
# $BROWSER, else open on macOS, else xdg-open. Arguments: engine, image, the
# options of the container run, --, then the sdmap command line.
_sdmap_open() {
  local engine="$1" image="$2" path program="" candidate arg
  shift 2
  local -a run_opts=()
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do
    case "$1" in -t) ;; *) run_opts+=("$1") ;; esac
    shift
  done
  shift
  for arg in "$@"; do
    if [ "$arg" = --print ]; then "$engine" run "${run_opts[@]}" "$image" "$@"; return; fi
  done
  path="$("$engine" run "${run_opts[@]}" "$image" "$@" --print)" || return
  local IFS=:
  for candidate in ${BROWSER:-}; do
    if command -v "$candidate" >/dev/null 2>&1; then program="$candidate"; break; fi
  done
  unset IFS
  if [ -z "$program" ]; then
    if [[ "${OSTYPE:-}" == darwin* ]]; then program=open; else program=xdg-open; fi
  fi
  if command -v "$program" >/dev/null 2>&1; then
    "$program" "$path"
  else
    printf 'note: found no browser to open it with; open it yourself\n%s\n' "$path" >&2
  fi
}

# Whether this command line builds or removes maps by name, so that the
# server has to load them again, let go of them or be replaced.
_sdmap_builds() {
  local arg
  case "${1:-}" in
    build | run | clean) ;;
    *) return 1 ;;
  esac
  for arg in "$@"; do
    case "$arg" in --config | --config=*) return 1 ;; esac
  done
}

# Whether the server of the user may answer this command line: query,
# diagram and server, without --config (which has a server of its own) and
# without --no-cache or, but for a query, --verbose, which need a run here.
_sdmap_servable() {
  case "${1:-}" in
    query | diagram | server) ;;
    *) return 1 ;;
  esac
  local arg
  for arg in "$@"; do
    case "$arg" in
      --config | --config=* | --no-cache | -h | --help) return 1 ;;
      --verbose) [ "$1" = query ] || return 1 ;;
    esac
  done
}

# Sets _SDMAP_COLOR to what the server needs besides this command line:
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

# _sdmap_dirs, _sdmap_project, _sdmap_state_file and _sdmap_served, the
# client of the server, are in sdmap-completion.sh, which completes elements with them.

# sdmap server start|restart with the container image: runs the server of
# the user in a container that stays up (sdmap-server), on the host's
# network so that it can listen on the host's 127.0.0.1, and waits until
# its maps are loaded. Arguments: engine, image, the options of the
# container run, --, then the sdmap command line.
_sdmap_server_start() {
  local engine="$1" image="$2" name=sdmap-server status i code
  shift 2
  local -a run_opts=()
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do
    case "$1" in
      -i | -t | --rm) ;;
      *) run_opts+=("$1") ;;
    esac
    shift
  done
  shift
  if [ "$2" = restart ]; then
    _sdmap_served server stop >/dev/null
    for ((i = 0; i < 100; i++)); do
      [ -e "$(_sdmap_state_file)" ] || break
      sleep 0.1
    done
  elif _sdmap_served server status >/dev/null 2>&1; then
    printf 'server: already running\n'
    _sdmap_served server status
    return
  fi
  shift 2
  "$engine" rm -f "$name" >/dev/null 2>&1
  "$engine" run -d --rm --name "$name" --network host "${run_opts[@]}" "$image" \
    server serve "$@" >/dev/null || return 2
  for ((i = 0; i < 6000; i++)); do
    status="$(_sdmap_served server status 2>&1)"
    code=$?
    if [ "$code" -ne 125 ] && [[ "$status" != "state     loading"* ]]; then
      if [ "$code" -eq 0 ]; then printf '%s\n' "$status"; else printf '%s\n' "$status" >&2; fi
      return "$code"
    fi
    if ! "$engine" container inspect "$name" >/dev/null 2>&1; then
      printf 'sdmap server: the server stopped; see: %s logs %s\n' "$engine" "$name" >&2
      return 2
    fi
    sleep 0.1
  done
  printf 'sdmap server: the maps are not loaded after 10 minutes; see: %s logs %s\n' "$engine" "$name" >&2
  return 2
}

# After a build in a container: if it found that the server runs other
# code (it then wrote replace=yes into the state file), restarts the server
# with the image and the options it had, and returns 0. Returns 1 if it
# had nothing to replace. Arguments: engine, image, the options of the
# container run.
_sdmap_server_replace() {
  local state key value
  local -a args=()
  state="$(_sdmap_state_file)" || return 1
  grep -qs '^replace=yes$' "$state" || return 1
  # The state file of a server that ended without removing it.
  if ! _sdmap_served server status >/dev/null 2>&1; then
    rm -f "$state"
    return 0
  fi
  while IFS='=' read -r key value; do
    case "$key" in
      idle_timeout) args+=(--idle-timeout "$value") ;;
      max_memory) args+=(--max-memory "$value") ;;
      maps) while IFS= read -r -d , key; do args+=(--map "$key"); done <<<"$value," ;;
    esac
  done <"$state"
  if _sdmap_server_start "$@" -- server restart "${args[@]}" >/dev/null; then
    printf 'note: the server now runs this version of SDMap\n' >&2
  else
    _sdmap_served server stop >/dev/null 2>&1
    printf 'warning: the server of another version of SDMap is no longer used, and no new one could be started: sdmap server start [outdated_server]\n' >&2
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

