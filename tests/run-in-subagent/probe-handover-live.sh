#!/usr/bin/env bash
# probe-handover-live.sh: does a skill started with /subtask reach a subagent
# that dispatches reviewers? Real Claude Code sessions, one per case.
#
# `/subtask <skill>` starts a worker fork, which is told not to dispatch
# subagents. test-handover.sh checks the skills' text; this checks what Claude
# Code and the model do with it, which can change with a Claude Code version.
#
# Usage:
#   tests/run-in-subagent/probe-handover-live.sh [--plugin DIR] [--model NAME] [CASE...]
#
#   --plugin  the stavxyz plugin to load (default: this checkout; pass an
#             installed copy to check what is deployed)
#   --model   the sessions' model (default: your own default)
#   CASE      reviewers  a stand-in for a polish round: two subagents and a
#                        75-second background command, whose results must reach
#                        the main conversation
#             land-pr, polish-pr, validate
#                        that skill hands over instead of stopping. Each gets
#                        a target that does not exist, so it has nothing to
#                        change once it is running
#             (default: all four)
#
# It costs model usage, about two minutes, and writes nothing to a repository.
# Run it from a trusted folder, after changing the handover text and after a
# Claude Code update. It starts background sessions named handover-probe-CASE,
# and stops and removes them when it ends, however it ends. Their conversations
# stay on disk: `claude --resume` lists them.
#
# Exit: 0 every case passed, 1 one did not, 3 usage or a session that would not start.

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
plugin=$(cd "$HERE/../.." && pwd)
model=()
cases=()
usage() { awk '/^# Usage:/{on=1} on && !/^#/{exit} on' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
while [ $# -gt 0 ]; do
  case "$1" in
    --plugin) [ $# -ge 2 ] || { usage >&2; exit 3; }; plugin=$2; shift 2 ;;
    --model) [ $# -ge 2 ] || { usage >&2; exit 3; }; model=(--model "$2"); shift 2 ;;
    -h|--help) usage; exit 0 ;;
    reviewers|land-pr|polish-pr|validate) cases+=("$1"); shift ;;
    *) usage >&2; exit 3 ;;
  esac
done
[ ${#cases[@]} -gt 0 ] || cases=(reviewers land-pr polish-pr validate)

directive() {
  case "$1" in
    reviewers) echo 'Invoke the stavxyz:run-in-subagent skill with these arguments, then stop: handover-probe:dispatch-and-wait' ;;
    land-pr) echo '/stavxyz:land-pr 999999999 --repo stavxyz/skills' ;;
    polish-pr) echo '/stavxyz:polish-pr 999999999 --repo stavxyz/skills --no-land' ;;
    validate) echo '/stavxyz:validate /nonexistent/handover-probe.md' ;;
  esac
}

ids=()
reader=
# shellcheck disable=SC2329  # the traps below invoke it
clean_up() {
  trap - EXIT INT TERM
  [ -z "$reader" ] || kill "$reader" 2>/dev/null
  local id said
  # Only the sessions this run started, and never with a flag that discards work.
  for id in ${ids[@]+"${ids[@]}"}; do
    claude stop "$id" >/dev/null 2>&1
    said=$(claude rm "$id" 2>&1) || printf 'session %s was not removed: %s\n' "$id" "$said" >&2
  done
}
trap clean_up EXIT
trap 'clean_up; exit 130' INT
trap 'clean_up; exit 143' TERM

for c in "${cases[@]}"; do
  out=$(claude --bg --name "handover-probe-$c" ${model[@]+"${model[@]}"} --plugin-dir "$plugin" \
    --plugin-dir "$HERE/probe-plugin" "/subtask $(directive "$c")" 2>&1)
  id=$(printf '%s\n' "$out" | sed -nE 's/^backgrounded · ([0-9a-f]+) .*/\1/p')
  if [ -z "$id" ]; then
    printf 'could not start the %s session: %s\n' "$c" "$out" >&2
    exit 3
  fi
  ids+=("$id")
done

args=()
for i in "${!cases[@]}"; do args+=("${cases[$i]}=${ids[$i]}"); done
# In the background, because bash runs a trap only between commands and `wait`
# is the one it interrupts.
python3 "$HERE/read-handover.py" --plugin "$plugin" "${args[@]}" &
reader=$!
wait "$reader"
status=$?
reader=
exit "$status"
