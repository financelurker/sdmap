# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Bash completion for the sdm command. sdm.sh sources it; if you installed
# the escript instead of using the container image, source this file alone,
# for example by linking it into ~/.bashrc.d:
#
#   ln -s /path/to/software-documentation-map/cli/shell/sdm-completion.sh ~/.bashrc.d/
#
# Completes the commands, their options, and files after --config.

# The commands of sdm; a test checks that they match the CLI.
_SDM_COMMANDS="acquire build run version help"

# The options of the commands that read a configuration.
_SDM_OPTIONS="--config --verbose"

_sdm_complete() {
  local cur="${COMP_WORDS[COMP_CWORD]}" prev="" command="" i
  if [ "$COMP_CWORD" -gt 0 ]; then prev="${COMP_WORDS[COMP_CWORD - 1]}"; fi
  COMPREPLY=()

  # The command is the first word after sdm that is not an option or the
  # value of --config.
  for ((i = 1; i < COMP_CWORD; i++)); do
    case "${COMP_WORDS[i]}" in
      --config) i=$((i + 1)) ;;
      -*) ;;
      *) command="${COMP_WORDS[i]}"; break ;;
    esac
  done

  if [ "$prev" = --config ]; then
    # Configuration files, and folders to descend into.
    compopt -o filenames 2>/dev/null
    mapfile -t COMPREPLY < <(compgen -f -X '!*.json' -- "$cur"; compgen -d -- "$cur")
  elif [[ "$cur" == -* ]]; then
    case "$command" in
      acquire | build | run | "") mapfile -t COMPREPLY < <(compgen -W "$_SDM_OPTIONS" -- "$cur") ;;
    esac
  elif [ -z "$command" ]; then
    mapfile -t COMPREPLY < <(compgen -W "$_SDM_COMMANDS" -- "$cur")
  fi
}

complete -F _sdm_complete sdm
