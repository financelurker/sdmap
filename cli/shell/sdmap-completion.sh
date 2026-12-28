# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Bash completion for the sdmap command. sdmap.sh sources it; if you run
# the release instead of the container image, source this file alone,
# for example by linking it into ~/.bashrc.d:
#
#   ln -s /path/to/sdmap/cli/shell/sdmap-completion.sh ~/.bashrc.d/
#
# Completes the commands, their options, and files after --config; after
# diagram, the kind of diagram (sequence, structure) and its options; after query, its
# subcommands, its options and the values of --format and --direction; the
# names of the views after --view (see _sdmap_views); after diagnose,
# what to diagnose (map) and its options, and executables after --browser. After
# update, the command of the shell function in sdmap.sh, it completes --verbose
# until the first argument for the image build. After help, the command to
# explain. Every command but update offers --help.
#
# The element of query show, links, chain, impact, similar and family, both
# of query path, and the entry of diagram sequence and structure are
# completed from the map: the names and keys that start with the word,
# ignoring case (sdmap query complete). The project's server answers at
# once; the client for it (_sdmap_served) is here, so that sdmap.sh and a Tab
# need no start of sdmap. Without the server, sdmap answers, which takes a
# while (with sdmap.sh, it starts a container for each Tab); a hint says once
# per shell to start the server.

# The commands of sdmap; a test checks that they match the CLI.
_SDMAP_COMMANDS="init add ls acquire build run clean open query diagram server diagnose update version help"

# The options of acquire.
_SDMAP_OPTIONS="--all --config --verbose --details --help"

# The options of build and run.
_SDMAP_BUILD_OPTIONS="--all --config --verbose --details --no-cache --help"

# The options of clean.
_SDMAP_CLEAN_OPTIONS="--all --config --help"

# The options of ls and open.
_SDMAP_LS_OPTIONS="--format --help"
_SDMAP_OPEN_OPTIONS="--config --print --help"

# The options of init and add.
_SDMAP_INIT_OPTIONS="--engine --help"
_SDMAP_ADD_OPTIONS="--name --source --help"

# The options of diagram sequence and structure.
_SDMAP_DIAGRAM_OPTIONS="--map --config --verbose --no-cache --depth --view --structures --similar --help"

# The options of query (each subcommand takes a part of them).
_SDMAP_QUERY_OPTIONS="--map --config --format --view --limit --type --technology --exported --direction --depth --color --details --help"

# The options of diagnose map.
_SDMAP_SERVER_OPTIONS="--config --idle-timeout --max-memory --help"

_SDMAP_DIAGNOSE_OPTIONS="--config --output --seed --steps --slowdown --browser --help"

# The names of the views of the map, for --view: from views.txt, which sdmap
# build and run put into the cache, so that a Tab needs no start of sdmap. The
# configuration is the one after --config on the command line, whose cache is
# sdmap/cache next to it, else that of the project here (_sdmap_project).
# Without that file (no build yet, or another "cache" in the configuration),
# sdmap query views gives them.
# Only lines that are view names count.
_sdmap_views() {
  local config="" k names="" name path
  local -a args=(query views)
  for ((k = 1; k < COMP_CWORD; k++)); do
    case "${COMP_WORDS[k]}" in
      --config) config="${COMP_WORDS[k + 1]}" ;;
      --map) args+=(--map "${COMP_WORDS[k + 1]}") ;;
    esac
  done
  config="${config/#\~/$HOME}"
  if [ -n "$config" ]; then
    if [ -f "$(dirname -- "$config")/sdmap/cache/views.txt" ]; then
      names="$(head -c 65536 -- "$(dirname -- "$config")/sdmap/cache/views.txt")"
    fi
    args=(query views --config "$config")
  elif _sdmap_dirs; then
    # The views of all maps the query asks, each once.
    while IFS=$'\t' read -r name path; do
      if [ -f "$_SDMAP_CACHE/$name/views.txt" ]; then
        names+="$(head -c 65536 -- "$_SDMAP_CACHE/$name/views.txt")"$'\n'
      fi
    done < <(_sdmap_query_maps "${COMP_WORDS[@]:1:COMP_CWORD-1}")
  fi
  if [ -z "$names" ]; then
    # With several maps, the views are indented under the name of each.
    names="$(sdmap "${args[@]}" </dev/null 2>/dev/null | awk '/^  /{i = i $1 "\n"; next} {t = t $1 "\n"} END {printf "%s", (i != "" ? i : t)}')"
  fi
  printf '%s\n' "$names" | grep -E '^[a-z][a-z0-9_-]{0,63}$' | sort -u
}

# Sets the variable $1 to the folder sdmap in $2 if it is an absolute path,
# else in $3, as SdmapCli.Dirs takes an XDG variable.
_sdmap_xdg() {
  local base="$2"
  case "$base" in /*) ;; *) base="$3" ;; esac
  while [[ "$base" == */ && "$base" != / ]]; do base="${base%/}"; done
  printf -v "$1" '%s/sdmap' "${base%/}"
}

# Sets _SDMAP_CONFIG, _SDMAP_CACHE, _SDMAP_DATA, _SDMAP_STATE and
# _SDMAP_RUNTIME to the user's folders of SDMap, as SdmapCli.Dirs finds them
# (see "Projects and their folders" in cli/README.md). Returns 1 if HOME is
# not an absolute path, when there are none.
_sdmap_dirs() {
  local home="${HOME:-}" library mode
  case "$home" in /*) ;; *) return 1 ;; esac
  _sdmap_xdg _SDMAP_CONFIG "${XDG_CONFIG_HOME:-}" "$home/.config"
  _SDMAP_RUNTIME=""
  if [[ "${OSTYPE:-}" == darwin* ]]; then
    library="$home/Library"
    _sdmap_xdg _SDMAP_CACHE "${XDG_CACHE_HOME:-}" "$library/Caches"
    _sdmap_xdg _SDMAP_DATA "${XDG_DATA_HOME:-}" "$library/Application Support"
    _sdmap_xdg _SDMAP_STATE "${XDG_STATE_HOME:-}" "$library/Application Support"
    mode="$(stat -f %Lp "${XDG_RUNTIME_DIR:-/nonexistent}" 2>/dev/null)"
  else
    _sdmap_xdg _SDMAP_CACHE "${XDG_CACHE_HOME:-}" "$home/.cache"
    _sdmap_xdg _SDMAP_DATA "${XDG_DATA_HOME:-}" "$home/.local/share"
    _sdmap_xdg _SDMAP_STATE "${XDG_STATE_HOME:-}" "$home/.local/state"
    mode="$(stat -c %a "${XDG_RUNTIME_DIR:-/nonexistent}" 2>/dev/null)"
  fi
  # The runtime folder holds the token of the server: only if only you can
  # enter it.
  case "${XDG_RUNTIME_DIR:-}" in
    /*) if [ -d "$XDG_RUNTIME_DIR" ] && [ -O "$XDG_RUNTIME_DIR" ] && [ "$mode" = 700 ]; then
      _sdmap_xdg _SDMAP_RUNTIME "$XDG_RUNTIME_DIR" ""
    fi ;;
  esac
  if [ -z "$_SDMAP_RUNTIME" ] && [[ "${OSTYPE:-}" == darwin* ]]; then
    case "${TMPDIR:-}" in /*) _sdmap_xdg _SDMAP_RUNTIME "$TMPDIR" "" ;; esac
  fi
  : "${_SDMAP_RUNTIME:=$_SDMAP_STATE}"
}

# Prints the projects of SDMap that config.json names, one per line as name,
# a tab and its folder. It reads config.json as sdmap add writes it, each
# project's name before its path.
_sdmap_projects() {
  [ -r "$_SDMAP_CONFIG/config.json" ] || return 0
  grep -o '"name"[[:space:]]*:[[:space:]]*"[^"]*"[[:space:]]*,[[:space:]]*"path"[[:space:]]*:[[:space:]]*"[^"]*"' \
    "$_SDMAP_CONFIG/config.json" |
    sed 's/^"name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*"path"[[:space:]]*:[[:space:]]*"\([^"]*\)"$/\1\t\2/'
}

# Prints the maps that query or diagram (the command line $@) asks, one per
# line as name, a tab and its folder: those that --map names, else all.
# Names that name no map are left to sdmap, which reports them.
_sdmap_query_maps() {
  local arg name path next=""
  local -A named=()
  for arg in "$@"; do
    if [ -n "$next" ]; then named["$arg"]=1; next=""; continue; fi
    case "$arg" in
      --map) next=1 ;;
      --map=*) named["${arg#*=}"]=1 ;;
    esac
  done
  _sdmap_dirs || return 0
  while IFS=$'\t' read -r name path; do
    if [ "${#named[@]}" -eq 0 ] || [ -n "${named[$name]:-}" ]; then
      printf '%s\t%s\n' "$name" "$path"
    fi
  done < <(_sdmap_projects)
}

# Finds the project that a command run here works on, as SdmapCli.Project
# does: the project of SDMap whose folder holds the current one (the
# innermost). Sets _SDMAP_ROOT to its folder and _SDMAP_NAME to its name;
# returns 1 if there is none.
_sdmap_project() {
  local here name path
  _SDMAP_ROOT=""
  _SDMAP_NAME=""
  here="$(pwd -P)"
  _sdmap_dirs || return 1
  while IFS=$'\t' read -r name path; do
    case "$here/" in
      "${path%/}/"*)
        if [ "${#path}" -gt "${#_SDMAP_ROOT}" ]; then
          _SDMAP_ROOT="$path"
          _SDMAP_NAME="$name"
        fi
        ;;
    esac
  done < <(_sdmap_projects)
  [ -n "$_SDMAP_ROOT" ]
}

# Prints the state file of the server of the project in folder $1: in the
# runtime folder, or in the state folder with a container engine, which
# leaves out the runtime folder (see sdmap.sh). Returns 1 if no project of
# SDMap is in that folder.
_sdmap_state_file() {
  local name path
  if _sdmap_dirs; then
    while IFS=$'\t' read -r name path; do
      [ "$path" = "$1" ] || continue
      if [ "$(type -t _sdmap_engine)" = function ] && [ "$(_sdmap_engine)" != native ]; then
        printf '%s\n' "$_SDMAP_STATE/$name/server.state"
      else
        printf '%s\n' "$_SDMAP_RUNTIME/$name/server.state"
      fi
      return 0
    done < <(_sdmap_projects)
  fi
  return 1
}

# Sends the command line after $1 (the project folder) to the project's map
# server over 127.0.0.1, with the token of its state file, and prints the
# answer: standard error line by line, then standard output. Returns the
# server's exit code, or 125 if there is no server or it leaves the command
# to the container. See SdmapCli.Server for the protocol.
_sdmap_served() {
  local state port="" token="" key value code n line i fd
  state="$(_sdmap_state_file "$1")" || return 125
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

# The options that take a value, of any command.
_SDMAP_VALUE_OPTIONS=" --map --config --depth --output --seed --steps --slowdown --browser --format --view --limit --type --technology --direction --color --idle-timeout --max-memory "

# Splits $1, the command line up to the cursor, into words as the shell
# would: _SDMAP_WORDS gets them without quotes and escapes, _SDMAP_RAW as
# typed, the last being the word to complete (maybe empty). _SDMAP_QUOTE is
# the quote that the word to complete opened and did not close, if any.
_sdmap_split() {
  local line="$1" k c raw="" val="" in_word=""
  _SDMAP_WORDS=()
  _SDMAP_RAW=()
  _SDMAP_QUOTE=""
  for ((k = 0; k < ${#line}; k++)); do
    c="${line:k:1}"
    if [ "$_SDMAP_QUOTE" = "'" ]; then
      raw+="$c"
      if [ "$c" = "'" ]; then _SDMAP_QUOTE=""; else val+="$c"; fi
    elif [ "$_SDMAP_QUOTE" = '"' ]; then
      raw+="$c"
      if [ "$c" = '"' ]; then
        _SDMAP_QUOTE=""
      elif [ "$c" = '\' ] && [[ "${line:k+1:1}" == [\$\`\"\\] ]]; then
        k=$((k + 1))
        raw+="${line:k:1}"
        val+="${line:k:1}"
      else
        val+="$c"
      fi
    elif [ "$c" = "'" ] || [ "$c" = '"' ]; then
      _SDMAP_QUOTE="$c"
      raw+="$c"
      in_word=1
    elif [ "$c" = '\' ]; then
      k=$((k + 1))
      raw+="$c${line:k:1}"
      val+="${line:k:1}"
      in_word=1
    elif [[ "$c" == [[:space:]] ]]; then
      if [ -n "$in_word" ]; then
        _SDMAP_WORDS+=("$val")
        _SDMAP_RAW+=("$raw")
        raw=""
        val=""
        in_word=""
      fi
    else
      raw+="$c"
      val+="$c"
      in_word=1
    fi
  done
  _SDMAP_WORDS+=("$val")
  _SDMAP_RAW+=("$raw")
}

# Says once per shell, on the terminal, how completing elements gets fast,
# then writes the prompt and the line again below it.
_sdmap_hint() {
  [ -n "${_SDMAP_HINTED:-}" ] && return
  _SDMAP_HINTED=1
  printf '\n%s\n%s%s' "$1" "${PS1@P}" "${COMP_LINE:-}" >&2
}

# The elements that start with $1, for the element of query and diagram,
# in COMPREPLY. $2 is the value of --config, $3 that of --view, if any. The
# project's server answers at once (sdmap query complete); without one,
# sdmap answers from the cache, which takes a while: the installed one, or
# the function of sdmap.sh, which starts a container for it (or the release,
# with SDMAP_ENGINE=native).
_sdmap_references() {
  local word="$1" config="$2" view="$3" out="" code=125 last common name path
  shift 3
  local -a args=(query complete "$word") lines=() maps=() roots=()
  if [ -n "$view" ]; then args+=(--view "$view"); fi
  for name in "$@"; do maps+=(--map "$name"); done
  args+=("${maps[@]}")
  if [ -z "$config" ]; then
    # The server of a map answers when the question asks only that map.
    while IFS=$'\t' read -r name path; do roots+=("$path"); done < <(_sdmap_query_maps "${maps[@]}")
    if [ "${#roots[@]}" -eq 1 ]; then
      out="$(_sdmap_served "${roots[0]}" "${args[@]}" 2>/dev/null)"
      code=$?
    fi
  fi
  if [ "$code" = 125 ]; then
    case "$(type -t sdmap)" in
      file | function) ;;
      *) return ;;
    esac
    if [ -n "$config" ]; then
      args+=(--config "${config/#\~/$HOME}")
    else
      _sdmap_hint "sdmap: without the server, completing elements is slow: sdmap server start"
    fi
    out="$(sdmap "${args[@]}" </dev/null 2>/dev/null)"
    code=$?
  fi
  if [ "$code" != 0 ] || [ -z "$out" ]; then return; fi
  mapfile -t lines <<<"$out"
  last="${lines[${#lines[@]} - 1]}"
  if [[ "$last" == "# "*$'\t'* ]]; then
    # Too many to show: complete as far as they all agree, if further.
    common="${last#*$'\t'}"
    if [ "${#common}" -le "${#word}" ]; then return; fi
    lines=("$common")
    compopt -o nospace 2>/dev/null
  fi
  _sdmap_insertable "${lines[@]}"
}

# Puts the references into COMPREPLY in the form that replaces the word
# being completed: quoted like it (escaped, if it opened no quote), and
# without what comes before the shell's own start of the word (after a
# colon, for example, which ends a word for the completion).
_sdmap_insertable() {
  local typed="${_SDMAP_RAW[${#_SDMAP_RAW[@]} - 1]}" cur="${COMP_WORDS[COMP_CWORD]}" ref form drop
  drop=$((${#typed} - ${#cur}))
  if [ "$drop" -lt 0 ]; then drop=0; fi
  COMPREPLY=()
  for ref in "$@"; do
    [ -n "$ref" ] || continue
    case "$_SDMAP_QUOTE" in
      "'") form="'${ref//\'/\'\\\'\'}" ;;
      '"') form="\"$(printf '%s' "$ref" | sed 's/[$`"\\]/\\&/g')" ;;
      *) printf -v form '%q' "$ref" ;;
    esac
    COMPREPLY+=("${form:drop}")
  done
}

# Completes the element of query show, links, chain, impact, similar and
# family, both of query path, and the entry of diagram sequence and
# structure. Returns 1 if the word to complete is none of them.
_sdmap_complete_element() {
  if [ -n "${COMP_LINE+set}" ]; then
    _sdmap_split "${COMP_LINE:0:COMP_POINT}"
  else
    _SDMAP_WORDS=("${COMP_WORDS[@]:0:COMP_CWORD+1}")
    _SDMAP_RAW=("${_SDMAP_WORDS[@]}")
    _SDMAP_QUOTE=""
  fi
  local n=${#_SDMAP_WORDS[@]} k word config="" view=""
  local -a maps=()
  local -a positional=()
  for ((k = 1; k < n - 1; k++)); do
    word="${_SDMAP_WORDS[k]}"
    if [[ "$_SDMAP_VALUE_OPTIONS" == *" $word "* ]]; then
      case "$word" in
        --config) config="${_SDMAP_WORDS[k + 1]}" ;;
        --view) view="${_SDMAP_WORDS[k + 1]}" ;;
        --map) maps+=("${_SDMAP_WORDS[k + 1]}") ;;
      esac
      k=$((k + 1))
    elif [[ "$word" != -* ]]; then
      positional+=("$word")
    fi
  done
  # The word to complete is the value of an option, or an option.
  if [ "$k" -ge "$n" ] || [[ "${_SDMAP_WORDS[n - 1]}" == -* ]]; then return 1; fi
  case "${positional[0]:-} ${positional[1]:-}" in
    "query show" | "query links" | "query chain" | "query impact" | "query similar" | \
      "query family" | "diagram sequence" | "diagram structure")
      [ "${#positional[@]}" -eq 2 ] || return 1
      ;;
    "query path") [ "${#positional[@]}" -le 3 ] || return 1 ;;
    *) return 1 ;;
  esac
  _sdmap_references "${_SDMAP_WORDS[n - 1]}" "$config" "$view" "${maps[@]}"
}

# Prints the names of the maps (the projects of SDMap) that the words from
# $1 up to the one being completed do not name yet; none after --all or
# --config, which take the place of names.
_sdmap_map_names() {
  local k name path
  local -A taken=()
  for ((k = $1; k < COMP_CWORD; k++)); do
    case "${COMP_WORDS[k]}" in
      --all | --config | --config=*) return ;;
      *) taken["${COMP_WORDS[k]}"]=1 ;;
    esac
  done
  _sdmap_dirs || return
  while IFS=$'\t' read -r name path; do
    [ -n "${taken[$name]:-}" ] || printf '%s\n' "$name"
  done < <(_sdmap_projects)
}

_sdmap_complete() {
  local cur="${COMP_WORDS[COMP_CWORD]}" prev="" command="" i j
  if [ "$COMP_CWORD" -gt 0 ]; then prev="${COMP_WORDS[COMP_CWORD - 1]}"; fi
  COMPREPLY=()

  # The element of a query or diagram, from the map.
  if _sdmap_complete_element; then return; fi

  # The command is the first word after sdmap that is not an option or the
  # value of --config.
  for ((i = 1; i < COMP_CWORD; i++)); do
    case "${COMP_WORDS[i]}" in
      --map | --config | --depth | --output | --seed | --steps | --slowdown | --browser | --format | --view | --limit | --type | --technology | --direction | --color | --idle-timeout | --max-memory) i=$((i + 1)) ;;
      -*) ;;
      *) command="${COMP_WORDS[i]}"; break ;;
    esac
  done

  if [ "$prev" = --config ]; then
    # Configuration files, and folders to descend into.
    compopt -o filenames 2>/dev/null
    mapfile -t COMPREPLY < <(compgen -f -X '!*.json' -- "$cur"; compgen -d -- "$cur")
  elif [ "$prev" = --map ]; then
    mapfile -t COMPREPLY < <(compgen -W "$(_sdmap_dirs && _sdmap_projects | cut -f1)" -- "$cur")
  elif [ "$prev" = --browser ]; then
    compopt -o filenames 2>/dev/null
    mapfile -t COMPREPLY < <(compgen -f -- "$cur")
  elif [ "$prev" = --engine ]; then
    mapfile -t COMPREPLY < <(compgen -W "podman docker native" -- "$cur")
  elif [ "$prev" = --format ]; then
    mapfile -t COMPREPLY < <(compgen -W "text json" -- "$cur")
  elif [ "$prev" = --view ]; then
    mapfile -t COMPREPLY < <(compgen -W "$(_sdmap_views)" -- "$cur")
  elif [ "$prev" = --direction ]; then
    mapfile -t COMPREPLY < <(compgen -W "in out both" -- "$cur")
  elif [ "$prev" = --color ]; then
    mapfile -t COMPREPLY < <(compgen -W "auto always never" -- "$cur")
  elif [[ "$prev" == --idle-timeout || "$prev" == --max-memory || "$prev" == --output || "$prev" == --seed || "$prev" == --steps || "$prev" == --slowdown || "$prev" == --limit || "$prev" == --type || "$prev" == --technology || "$prev" == --name || "$prev" == --source ]]; then
    return
  elif [[ "$cur" == -* ]]; then
    case "$command" in
      "") mapfile -t COMPREPLY < <(compgen -W "--config --help" -- "$cur") ;;
      acquire) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_OPTIONS" -- "$cur") ;;
      build | run) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_BUILD_OPTIONS" -- "$cur") ;;
      clean) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_CLEAN_OPTIONS" -- "$cur") ;;
      ls) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_LS_OPTIONS" -- "$cur") ;;
      open) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_OPEN_OPTIONS" -- "$cur") ;;
      init) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_INIT_OPTIONS" -- "$cur") ;;
      add) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_ADD_OPTIONS" -- "$cur") ;;
      query) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_QUERY_OPTIONS" -- "$cur") ;;
      diagram) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_DIAGRAM_OPTIONS" -- "$cur") ;;
      server) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_SERVER_OPTIONS" -- "$cur") ;;
      diagnose) mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_DIAGNOSE_OPTIONS" -- "$cur") ;;
      version) mapfile -t COMPREPLY < <(compgen -W "--help" -- "$cur") ;;
      update)
        for ((j = i + 1; j < COMP_CWORD; j++)); do
          case "${COMP_WORDS[j]}" in
            -v | --verbose) ;;
            *) return ;;
          esac
        done
        mapfile -t COMPREPLY < <(compgen -W "--verbose" -- "$cur")
        ;;
    esac
  elif [ -z "$command" ]; then
    mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_COMMANDS" -- "$cur")
  elif [ "$command" = add ]; then
    # The folder to add, once.
    for ((j = i + 1; j < COMP_CWORD; j++)); do
      case "${COMP_WORDS[j]}" in
        --name | --source) j=$((j + 1)) ;;
        -*) ;;
        *) return ;;
      esac
    done
    compopt -o filenames 2>/dev/null
    mapfile -t COMPREPLY < <(compgen -d -- "$cur")
  elif [[ "$command" == acquire || "$command" == build || "$command" == run || "$command" == clean ]]; then
    # The names of the maps, each once.
    mapfile -t COMPREPLY < <(compgen -W "$(_sdmap_map_names "$((i + 1))")" -- "$cur")
  elif [ "$command" = open ]; then
    # The name of one map.
    for ((j = i + 1; j < COMP_CWORD; j++)); do
      case "${COMP_WORDS[j]}" in
        --config) return ;;
        -*) ;;
        *) return ;;
      esac
    done
    mapfile -t COMPREPLY < <(compgen -W "$(_sdmap_map_names "$((i + 1))")" -- "$cur")
  elif [ "$command" = help ]; then
    # The command to explain, once.
    if [ "$((i + 1))" -eq "$COMP_CWORD" ]; then
      mapfile -t COMPREPLY < <(compgen -W "$_SDMAP_COMMANDS" -- "$cur")
    fi
  elif [ "$command" = diagram ]; then
    # The kind of diagram, once; then the entry, which is not completed.
    for ((j = i + 1; j < COMP_CWORD; j++)); do
      case "${COMP_WORDS[j]}" in
        --map | --config | --depth | --view) j=$((j + 1)) ;;
        -*) ;;
        *) return ;;
      esac
    done
    mapfile -t COMPREPLY < <(compgen -W "sequence structure" -- "$cur")
  elif [ "$command" = query ]; then
    # The subcommand, once; then its argument, which is not completed.
    for ((j = i + 1; j < COMP_CWORD; j++)); do
      case "${COMP_WORDS[j]}" in
        --map | --config | --format | --view | --limit | --type | --technology | --direction | --depth | --color) j=$((j + 1)) ;;
        -*) ;;
        *) return ;;
      esac
    done
    mapfile -t COMPREPLY < <(compgen -W "find show links entries chain impact path views similar family" -- "$cur")
  elif [ "$command" = server ]; then
    # The subcommand, once.
    for ((j = i + 1; j < COMP_CWORD; j++)); do
      case "${COMP_WORDS[j]}" in
        --config | --idle-timeout | --max-memory) j=$((j + 1)) ;;
        -*) ;;
        *) return ;;
      esac
    done
    mapfile -t COMPREPLY < <(compgen -W "start stop restart status" -- "$cur")
  elif [ "$command" = diagnose ]; then
    # What to diagnose, once.
    for ((j = i + 1; j < COMP_CWORD; j++)); do
      case "${COMP_WORDS[j]}" in
        --config | --output | --seed | --steps | --slowdown | --browser) j=$((j + 1)) ;;
        -*) ;;
        *) return ;;
      esac
    done
    mapfile -t COMPREPLY < <(compgen -W "map" -- "$cur")
  fi
}

complete -F _sdmap_complete sdmap
