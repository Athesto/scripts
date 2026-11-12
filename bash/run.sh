#!/usr/bin/env bash
set -euo pipefail # ExitOnError | UnsetError | PipelineFail

#------------------------------------------------------------------------------
# METADATA AND HELP
#------------------------------------------------------------------------------

PROGRAM=$(basename "$0")
DEFAULT_ARG='--help'

HELP=$(cat <<EOF
Usage: ./${PROGRAM} [command [args...]]
       ./${PROGRAM} --help

Build, run, and clean a Python zipapp.

Commands:
  start [args...]  Run output/app.pyz and pass it any arguments
  build            Package app/ as output/app.pyz
  clean            Remove the output/ directory

Options:
  --help           Show this help and exit

Examples:
  ./${PROGRAM}
  ./${PROGRAM} build
  ./${PROGRAM} start
  ./${PROGRAM} clean
EOF
)
[[ "${1:-$DEFAULT_ARG}" == "--help" ]] && printf '%s\n' "$HELP" && exit 0

#------------------------------------------------------------------------------
# FUNCTIONS
#------------------------------------------------------------------------------

_privateFunction () {
    printf '%s\n' 'Internal function. Call it from another function.'
}

build() {
    mkdir -p output
    python3 -m zipapp app -o output/app.pyz
}

start() {
    python3 output/app.pyz "$@"
}

clean() {
    rm -rf -- output
}

#------------------------------------------------------------------------------
# ENTRYPOINT
#------------------------------------------------------------------------------

command="${1:-$DEFAULT_ARG}"
if [[ "$command" == _* ]] || ! declare -F -- "$command" >/dev/null; then
    printf 'Unknown command: %s\n' "$command" >&2
    exit 1
fi

TIMEFORMAT="Task completed in %3lR"
time "$command" "${@:2}"
