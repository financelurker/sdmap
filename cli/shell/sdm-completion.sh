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

_sdm_complete() {
  local cur="${COMP_WORDS[COMP_CWORD]}" prev="" command="" i j
  if [ "$COMP_CWORD" -gt 0 ]; then prev="${COMP_WORDS[COMP_CWORD - 1]}"; fi
  COMPREPLY=()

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
