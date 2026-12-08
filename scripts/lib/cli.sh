# ATLAS — shared prelude of the bin/atlas-* commands. Source it after setting ATLAS_TOOL.
# shellcheck shell=bash
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# Every command appends its actions to one log, so a demonstration leaves a trace behind.
mkdir -p "$ATLAS_ROOT/build/logs"
export ATLAS_LOG="${ATLAS_LOG:-$ATLAS_ROOT/build/logs/atlas.log}"
# shellcheck disable=SC2034  # used by the bin/atlas-* commands
S="$ATLAS_ROOT/scripts"

# Print the header comment of the calling command (lines after the shebang, until the first
# non-comment line) as its help text.
usage() { sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit "${1:-0}"; }
case "${1:-}" in -h|--help) usage 0 ;; esac

# Run one step, logging it; fail loudly with its exit code if it fails.
step() { # description command...
  local desc=$1; shift
  log "▶ $desc"
  "$@" || { local rc=$?; fail "step failed (exit $rc): $desc" "$rc"; }
}

# Ask before something destructive. --yes (ASSUME_YES=1) skips the question; without a
# terminal and without --yes, the answer is no.
confirm() {
  [[ "${ASSUME_YES:-0}" == 1 ]] && return 0
  [[ -t 0 ]] || { log "not confirmed (no terminal; pass --yes to proceed)"; return 1; }
  local a; read -r -p "$1 [y/N] " a; [[ "$a" == [yY] || "$a" == [yY][eE][sS] ]]
}
