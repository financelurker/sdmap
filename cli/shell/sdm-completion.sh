# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Bash completion for the sdm command. sdm.sh sources it; if you run
# the release instead of the container image, source this file alone,
# for example by linking it into ~/.bashrc.d:
#
#   ln -s /path/to/software-documentation-map/cli/shell/sdm-completion.sh ~/.bashrc.d/
#
# Completes the commands, their options, and files after --config; after
# diagram, the kind of diagram (sequence, structure) and its options; after query, its
# subcommands, its options and the values of --format and --direction; the
# names of the views after --view (see _sdm_views); after diagnose,
# what to diagnose (map) and its options, and executables after --browser. After
# update, the command of the shell function in sdm.sh, it completes --verbose
# until the first argument for the image build. After help, the command to
# explain. Every command but update offers --help.
#
# The element of query show, links, chain, impact, similar and family, both
# of query path, and the entry of diagram sequence and structure are
# completed from the map: the names and keys that start with the word,
# ignoring case (sdm query complete). The project's map server answers at
# once; the client for it (_sdm_served) is here, so that sdm.sh and a Tab
# need no start of sdm. Without the server, the installed sdm answers, which
# takes a while; with sdm.sh, which would start a container for each Tab,
# there is no completion of elements. Either way a hint says once per shell
# to start the server.

# The commands of sdm; a test checks that they match the CLI.
_SDM_COMMANDS="acquire build run clean query diagram map-server diagnose update version help"

# The options of acquire.
_SDM_OPTIONS="--config --verbose --help"

# The options of build and run.
_SDM_BUILD_OPTIONS="--config --verbose --no-cache --help"

# The options of clean.
_SDM_CLEAN_OPTIONS="--config --help"

# The options of diagram sequence and structure.
_SDM_DIAGRAM_OPTIONS="--config --verbose --no-cache --depth --view --structures --similar --help"

# The options of query (each subcommand takes a part of them).
_SDM_QUERY_OPTIONS="--config --format --view --limit --type --technology --exported --direction --depth --color --help"

# The options of diagnose map.
_SDM_MAP_SERVER_OPTIONS="--config --idle-timeout --max-memory --help"

_SDM_DIAGNOSE_OPTIONS="--config --output --seed --steps --slowdown --browser --help"

# The names of the views of the map, for --view: from views.txt, which sdm
# build and run put into the cache, so that a Tab needs no start of sdm. The
# configuration is the one after --config on the command line, else
# ./sdm.json; its cache is sdm/cache next to it. Without that file (no build
# yet, or another "cache" in the configuration), sdm query views gives them.
# Only lines that are view names count.
_sdm_views() {
  local config=sdm.json k names
  for ((k = 1; k < COMP_CWORD; k++)); do
    if [ "${COMP_WORDS[k]}" = --config ]; then config="${COMP_WORDS[k + 1]}"; fi
  done
  config="${config/#\~/$HOME}"
  local file
  file="$(dirname -- "$config")/sdm/cache/views.txt"
  if [ -f "$file" ]; then
    names="$(head -c 65536 -- "$file")"
  else
    names="$(sdm query views --config "$config" </dev/null 2>/dev/null | cut -f1)"
  fi
  printf '%s\n' "$names" | grep -E '^[a-z][a-z0-9_-]{0,63}$'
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

# The options that take a value, of any command.
_SDM_VALUE_OPTIONS=" --config --depth --output --seed --steps --slowdown --browser --format --view --limit --type --technology --direction --color --idle-timeout --max-memory "

# Splits $1, the command line up to the cursor, into words as the shell
# would: _SDM_WORDS gets them without quotes and escapes, _SDM_RAW as
# typed, the last being the word to complete (maybe empty). _SDM_QUOTE is
# the quote that the word to complete opened and did not close, if any.
_sdm_split() {
  local line="$1" k c raw="" val="" in_word=""
  _SDM_WORDS=()
  _SDM_RAW=()
  _SDM_QUOTE=""
  for ((k = 0; k < ${#line}; k++)); do
    c="${line:k:1}"
    if [ "$_SDM_QUOTE" = "'" ]; then
      raw+="$c"
      if [ "$c" = "'" ]; then _SDM_QUOTE=""; else val+="$c"; fi
    elif [ "$_SDM_QUOTE" = '"' ]; then
      raw+="$c"
      if [ "$c" = '"' ]; then
        _SDM_QUOTE=""
      elif [ "$c" = '\' ] && [[ "${line:k+1:1}" == [\$\`\"\\] ]]; then
        k=$((k + 1))
        raw+="${line:k:1}"
        val+="${line:k:1}"
      else
        val+="$c"
      fi
    elif [ "$c" = "'" ] || [ "$c" = '"' ]; then
      _SDM_QUOTE="$c"
      raw+="$c"
      in_word=1
    elif [ "$c" = '\' ]; then
      k=$((k + 1))
      raw+="$c${line:k:1}"
      val+="${line:k:1}"
      in_word=1
    elif [[ "$c" == [[:space:]] ]]; then
      if [ -n "$in_word" ]; then
        _SDM_WORDS+=("$val")
        _SDM_RAW+=("$raw")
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
  _SDM_WORDS+=("$val")
  _SDM_RAW+=("$raw")
}

# Says once per shell, on the terminal, how completing elements gets fast,
# then writes the prompt and the line again below it.
_sdm_hint() {
  [ -n "${_SDM_HINTED:-}" ] && return
  _SDM_HINTED=1
  printf '\n%s\n%s%s' "$1" "${PS1@P}" "${COMP_LINE:-}" >&2
}

# The elements that start with $1, for the element of query and diagram,
# in COMPREPLY. $2 is the value of --config, $3 that of --view, if any. The
# project's map server answers at once (sdm query complete); without one,
# the installed sdm answers from the cache, which takes a while. The sdm
# of sdm.sh, which would start a container each time, does not.
_sdm_references() {
  local word="$1" config="$2" view="$3" dir out="" code=125 last common
  local -a args=(query complete "$word") lines=()
  if [ -n "$view" ]; then args+=(--view "$view"); fi
  if [ -z "$config" ]; then
    dir="$PWD"
    while [ "$dir" != / ] && [ ! -f "$dir/sdm.json" ]; do dir="$(dirname "$dir")"; done
    if [ -f "$dir/sdm.json" ]; then
      out="$(_sdm_served "$dir" "${args[@]}" 2>/dev/null)"
      code=$?
    fi
  fi
  if [ "$code" = 125 ]; then
    if [ "$(type -t sdm)" != file ]; then
      _sdm_hint "sdm: elements are completed only while the map server runs: sdm map-server start"
      return
    fi
    if [ -n "$config" ]; then
      args+=(--config "${config/#\~/$HOME}")
    else
      _sdm_hint "sdm: without the map server, completing elements is slow: sdm map-server start"
    fi
    out="$(command sdm "${args[@]}" </dev/null 2>/dev/null)"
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
  _sdm_insertable "${lines[@]}"
}

# Puts the references into COMPREPLY in the form that replaces the word
# being completed: quoted like it (escaped, if it opened no quote), and
# without what comes before the shell's own start of the word (after a
# colon, for example, which ends a word for the completion).
_sdm_insertable() {
  local typed="${_SDM_RAW[${#_SDM_RAW[@]} - 1]}" cur="${COMP_WORDS[COMP_CWORD]}" ref form drop
  drop=$((${#typed} - ${#cur}))
  if [ "$drop" -lt 0 ]; then drop=0; fi
  COMPREPLY=()
  for ref in "$@"; do
    [ -n "$ref" ] || continue
    case "$_SDM_QUOTE" in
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
_sdm_complete_element() {
  if [ -n "${COMP_LINE+set}" ]; then
    _sdm_split "${COMP_LINE:0:COMP_POINT}"
  else
    _SDM_WORDS=("${COMP_WORDS[@]:0:COMP_CWORD+1}")
    _SDM_RAW=("${_SDM_WORDS[@]}")
    _SDM_QUOTE=""
  fi
  local n=${#_SDM_WORDS[@]} k word config="" view=""
  local -a positional=()
  for ((k = 1; k < n - 1; k++)); do
    word="${_SDM_WORDS[k]}"
    if [[ "$_SDM_VALUE_OPTIONS" == *" $word "* ]]; then
      case "$word" in
        --config) config="${_SDM_WORDS[k + 1]}" ;;
        --view) view="${_SDM_WORDS[k + 1]}" ;;
      esac
      k=$((k + 1))
    elif [[ "$word" != -* ]]; then
      positional+=("$word")
    fi
  done
  # The word to complete is the value of an option, or an option.
  if [ "$k" -ge "$n" ] || [[ "${_SDM_WORDS[n - 1]}" == -* ]]; then return 1; fi
  case "${positional[0]:-} ${positional[1]:-}" in
    "query show" | "query links" | "query chain" | "query impact" | "query similar" | \
      "query family" | "diagram sequence" | "diagram structure")
      [ "${#positional[@]}" -eq 2 ] || return 1
      ;;
    "query path") [ "${#positional[@]}" -le 3 ] || return 1 ;;
    *) return 1 ;;
  esac
  _sdm_references "${_SDM_WORDS[n - 1]}" "$config" "$view"
}

_sdm_complete() {
  local cur="${COMP_WORDS[COMP_CWORD]}" prev="" command="" i j
  if [ "$COMP_CWORD" -gt 0 ]; then prev="${COMP_WORDS[COMP_CWORD - 1]}"; fi
  COMPREPLY=()

  # The element of a query or diagram, from the map.
  if _sdm_complete_element; then return; fi

  # The command is the first word after sdm that is not an option or the
  # value of --config.
  for ((i = 1; i < COMP_CWORD; i++)); do
    case "${COMP_WORDS[i]}" in
      --config | --depth | --output | --seed | --steps | --slowdown | --browser | --format | --view | --limit | --type | --technology | --direction | --color | --idle-timeout | --max-memory) i=$((i + 1)) ;;
      -*) ;;
      *) command="${COMP_WORDS[i]}"; break ;;
    esac
  done

  if [ "$prev" = --config ]; then
    # Configuration files, and folders to descend into.
    compopt -o filenames 2>/dev/null
    mapfile -t COMPREPLY < <(compgen -f -X '!*.json' -- "$cur"; compgen -d -- "$cur")
  elif [ "$prev" = --browser ]; then
    compopt -o filenames 2>/dev/null
    mapfile -t COMPREPLY < <(compgen -f -- "$cur")
  elif [ "$prev" = --format ]; then
    mapfile -t COMPREPLY < <(compgen -W "text json" -- "$cur")
  elif [ "$prev" = --view ]; then
    mapfile -t COMPREPLY < <(compgen -W "$(_sdm_views)" -- "$cur")
  elif [ "$prev" = --direction ]; then
    mapfile -t COMPREPLY < <(compgen -W "in out both" -- "$cur")
  elif [ "$prev" = --color ]; then
    mapfile -t COMPREPLY < <(compgen -W "auto always never" -- "$cur")
  elif [[ "$prev" == --idle-timeout || "$prev" == --max-memory || "$prev" == --output || "$prev" == --seed || "$prev" == --steps || "$prev" == --slowdown || "$prev" == --limit || "$prev" == --type || "$prev" == --technology ]]; then
    return
  elif [[ "$cur" == -* ]]; then
    case "$command" in
      acquire | "") mapfile -t COMPREPLY < <(compgen -W "$_SDM_OPTIONS" -- "$cur") ;;
      build | run) mapfile -t COMPREPLY < <(compgen -W "$_SDM_BUILD_OPTIONS" -- "$cur") ;;
      clean) mapfile -t COMPREPLY < <(compgen -W "$_SDM_CLEAN_OPTIONS" -- "$cur") ;;
      query) mapfile -t COMPREPLY < <(compgen -W "$_SDM_QUERY_OPTIONS" -- "$cur") ;;
      diagram) mapfile -t COMPREPLY < <(compgen -W "$_SDM_DIAGRAM_OPTIONS" -- "$cur") ;;
      map-server) mapfile -t COMPREPLY < <(compgen -W "$_SDM_MAP_SERVER_OPTIONS" -- "$cur") ;;
      diagnose) mapfile -t COMPREPLY < <(compgen -W "$_SDM_DIAGNOSE_OPTIONS" -- "$cur") ;;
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
    mapfile -t COMPREPLY < <(compgen -W "$_SDM_COMMANDS" -- "$cur")
  elif [ "$command" = help ]; then
    # The command to explain, once.
    if [ "$((i + 1))" -eq "$COMP_CWORD" ]; then
      mapfile -t COMPREPLY < <(compgen -W "$_SDM_COMMANDS" -- "$cur")
    fi
  elif [ "$command" = diagram ]; then
    # The kind of diagram, once; then the entry, which is not completed.
    for ((j = i + 1; j < COMP_CWORD; j++)); do
      case "${COMP_WORDS[j]}" in
        --config | --depth | --view) j=$((j + 1)) ;;
        -*) ;;
        *) return ;;
      esac
    done
    mapfile -t COMPREPLY < <(compgen -W "sequence structure" -- "$cur")
  elif [ "$command" = query ]; then
    # The subcommand, once; then its argument, which is not completed.
    for ((j = i + 1; j < COMP_CWORD; j++)); do
      case "${COMP_WORDS[j]}" in
        --config | --format | --view | --limit | --type | --technology | --direction | --depth | --color) j=$((j + 1)) ;;
        -*) ;;
        *) return ;;
      esac
    done
    mapfile -t COMPREPLY < <(compgen -W "find show links entries chain impact path views similar family" -- "$cur")
  elif [ "$command" = map-server ]; then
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

complete -F _sdm_complete sdm
