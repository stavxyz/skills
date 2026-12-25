#!/usr/bin/env bash
# probe-handover-live.sh: does a skill started with /subtask hand its run over
# to a subagent, and can such a subagent dispatch reviewers? Real Claude Code
# sessions, one per case. Only the `reviewers` case, a stand-in skill, checks
# the dispatching; the three skill cases check the handover.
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
#                        that skill hands over before it runs gh, one of its
#                        own scripts, or a git command that is not read-only,
#                        with every field of the handover filled in. Each gets a target that does not exist, so
#                        it has nothing to change once it is running
#             (default: all four; a case may be named once)
#
# It costs model usage, about two minutes, and writes nothing to a repository.
# Run it from a trusted folder, after changing the handover text and after a
# Claude Code update. It starts background sessions named handover-probe-CASE,
# and stops and removes them when it ends, whether it finishes, fails, or is
# stopped by HUP, INT, or TERM. The one exception is a session whose start was
# itself cut short, by a signal that killed `claude --bg` or by a start
# line this script cannot read: it has no id to remove, so the script names the
# session and says how to find it. Their conversations stay on disk:
# `claude --resume` lists them.
#
# Exit: 0 every case passed, 1 one did not, 3 usage or a session that would not
# start, 129, 130, or 143 stopped by HUP, INT, or TERM (the sessions whose ids
# it has are removed first). A signal that arrives after the reader has
# finished, while the sessions are being removed, does not change the status.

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
    reviewers|land-pr|polish-pr|validate)
      # The reader keys its results by case, so a second one would start a
      # session that nothing reads.
      case " ${cases[*]-} " in *" $1 "*) echo "case $1 was named twice" >&2; exit 3 ;; esac
      cases+=("$1"); shift ;;
    *) usage >&2; exit 3 ;;
  esac
done
[ ${#cases[@]} -gt 0 ] || cases=(reviewers land-pr polish-pr validate)
# Checked before any session starts: a wrong path would cost four sessions and
# four minutes to report.
[ -f "$plugin/.claude-plugin/plugin.json" ] || { echo "no plugin at $plugin (.claude-plugin/plugin.json is missing)" >&2; exit 3; }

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
  # A second signal must not end the loop below with sessions still running.
  trap '' HUP INT TERM
  trap - EXIT
  [ -z "$reader" ] || kill "$reader" 2>/dev/null
  local id said
  # Only the sessions this run started, and never with a flag that discards work.
  for id in ${ids[@]+"${ids[@]}"}; do
    claude stop "$id" >/dev/null 2>&1
    said=$(claude rm "$id" 2>&1) || printf 'session %s was not removed: %s\n' "$id" "$said" >&2
  done
}
trap clean_up EXIT
# While sessions are starting a signal is only noted: bash runs a trap as soon
# as `claude --bg` returns, which is before its id is in `ids`, and a session
# that clean_up does not know about would be left running.
stopped=
trap 'stopped=129' HUP
trap 'stopped=130' INT
trap 'stopped=143' TERM
may_be_running() {
  printf 'a session named handover-probe-%s may be running, and this script does not have its id: look for it with claude agents --json, and remove it with claude stop and claude rm\n' "$1" >&2
}

for c in "${cases[@]}"; do
  out=$(claude --bg --name "handover-probe-$c" ${model[@]+"${model[@]}"} --plugin-dir "$plugin" \
    --plugin-dir "$HERE/probe-plugin" "/subtask $(directive "$c")" 2>&1)
  started=$?
  id=$(printf '%s\n' "$out" | sed -nE 's/^backgrounded · ([0-9a-f]+) .*/\1/p')
  if [ -z "$id" ]; then
    printf 'could not start the %s session: %s\n' "$c" "$out" >&2
    # Exit 0 without the line this script reads means Claude Code's wording
    # changed, and the session is probably there. A Ctrl-C at a terminal goes
    # to `claude --bg` as well, which may have made the session before it died,
    # and so may a `claude --bg` that some other signal killed (a status above 128).
    if [ "$started" -eq 0 ] || [ "$started" -gt 128 ] || [ -n "$stopped" ]; then may_be_running "$c"; fi
    exit "${stopped:-3}"
  fi
  ids+=("$id")
  [ -z "$stopped" ] || exit "$stopped"
done
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
# One that arrived after the loop's last look and before the three lines above.
[ -z "$stopped" ] || exit "$stopped"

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
