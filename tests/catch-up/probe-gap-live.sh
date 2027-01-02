#!/usr/bin/env bash
# probe-gap-live.sh: does `catch-up-check.py gap` measure a real pause in a
# real session's transcript, and does a resumed session still write to the
# file it started?
#
# The transcript's entry format is Claude Code's own and can change on any
# release. test-catch-up-check.sh only knows the format as it was when it was
# written. This starts a real session, resumes it after a pause, and checks
# what `gap` reads from the file Claude Code wrote.
#
# Usage:
#   tests/catch-up/probe-gap-live.sh [--pause SECONDS] [--model NAME] [--script PATH]
#
#   --pause   seconds between the two runs (default 45, at least 20: it has to
#             be longer than the wait for a one-word answer)
#   --model   the session's model (default: your own default)
#   --script  the catch-up-check.py to probe (default: this checkout's; pass an
#             installed plugin's copy to check what is deployed)
#
# It costs two one-word model calls and takes about a minute more than the
# pause. It works in a scratch folder under the system temp folder and changes
# no repository. The two-message conversation stays on disk, in a project
# folder of its own under Claude Code's projects folder: the probe prints the
# path and removes nothing. Run it after a Claude Code update, and after
# changing how `gap` reads a transcript.
#
# Exit: 0 every check passed, 1 one did not, 3 usage, or a session that did
# not start or printed no id.

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$HERE/../../skills/catch-up/catch-up-check.py"
pause=45
model=()
usage() { awk '/^# Usage:/{on=1} on && !/^#/{exit} on' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
while [ $# -gt 0 ]; do
  case "$1" in
    --pause) [ $# -ge 2 ] || { usage >&2; exit 3; }; pause=$2; shift 2 ;;
    --model) [ $# -ge 2 ] || { usage >&2; exit 3; }; model=(--model "$2"); shift 2 ;;
    --script) [ $# -ge 2 ] || { usage >&2; exit 3; }; script=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 3 ;;
  esac
done
[[ "$pause" =~ ^[0-9]+$ ]] && [ "$pause" -ge 20 ] || { echo "--pause takes a whole number of seconds, 20 or more" >&2; exit 3; }
[ -f "$script" ] || { echo "no script at $script" >&2; exit 3; }
command -v claude >/dev/null || { echo "claude is not on PATH" >&2; exit 3; }

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "ok: $1"; }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (want [$3], got [$2])"; fi; }
session_id() { python3 -c 'import json, sys; print(json.load(sys.stdin).get("session_id", ""))' 2>/dev/null; }
field() { awk -F'\t' -v name="$1" '$1 == name { print $2; exit }'; }   # the second column of the line that starts with name
epoch() { python3 -c 'import sys, datetime; print(int(datetime.datetime.strptime(sys.argv[1], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc).timestamp()))' "$1"; }

work=$(mktemp -d "${TMPDIR:-/tmp}/gap-probe.XXXXXX") && work=$(cd "$work" && pwd -P)
projects="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
echo "claude: $(claude --version 2>/dev/null | head -n 1)"
echo "scratch folder: $work"

# The session this probe starts has an id of its own. The one that may be running the probe is not it.
unset CLAUDE_CODE_SESSION_ID

first=$(cd "$work" && claude -p "Reply with the one word: one" --output-format json ${model[@]+"${model[@]}"} 2>"$work/first.err")
id=$(session_id <<<"$first")
before=$(date -u +%s)
[ -n "$id" ] || { echo "the first run printed no session id; its output and errors are in $work" >&2; printf '%s\n' "$first" > "$work/first.out"; exit 3; }
echo "session: $id"
# shellcheck disable=SC2012  # the names are ids and a folder Claude Code made
transcripts() { ls "$projects"/*/"$id".jsonl 2>/dev/null; }
check "the first run wrote one transcript named after its id" "$(transcripts | wc -l | tr -d ' ')" 1
transcript=$(transcripts | head -n 1)
[ -n "$transcript" ] || { echo "no transcript under $projects: nothing to probe" >&2; exit 1; }
echo "transcript: $transcript"
lines_before=$(wc -l < "$transcript" | tr -d ' ')

sleep "$pause"

after=$(date -u +%s)
second=$(cd "$work" && claude -p --resume "$id" "Reply with the one word: two" --output-format json ${model[@]+"${model[@]}"} 2>"$work/second.err")
check "the resumed run kept the session id" "$(session_id <<<"$second")" "$id"
check "the resumed run wrote to the same file, and to no second one" "$(transcripts | wc -l | tr -d ' ')" 1
# shellcheck disable=SC2012
check "the session's project folder holds one transcript" "$(ls "$(dirname "$transcript")"/*.jsonl 2>/dev/null | wc -l | tr -d ' ')" 1
lines_after=$(wc -l < "$transcript" | tr -d ' ')
if [ "$lines_after" -gt "$lines_before" ]; then ok "the file grew ($lines_before to $lines_after lines)"; else no "the file did not grow ($lines_before to $lines_after lines)"; fi

out=$(python3 "$script" gap --transcript "$transcript"); code=$?
printf '%s\n' "$out" | sed 's/^/    /'
check "gap, with the pause far under the threshold: exit" "$code" 0
if grep -q "	0 entries with a time" <<<"$out"; then no "gap read no entry time: the transcript's format has changed"; else ok "gap read entry times from the transcript"; fi
last=$(field "last active" <<<"$out"); resumed=$(field "resumed" <<<"$out")
if [ -n "$last" ] && [ -n "$resumed" ]; then
  last=$(epoch "$last"); resumed=$(epoch "$resumed")
  # The transcript's times are whole seconds here, and its clock is this machine's: a second of slack each way.
  if [ "$last" -le $((before + 1)) ]; then ok "the pause starts no later than the first run ended"; else no "the pause starts $((last - before)) s after the first run ended"; fi
  if [ "$resumed" -ge $((after - 1)) ]; then ok "the pause ends no earlier than the second run started"; else no "the pause ends $((after - resumed)) s before the second run started"; fi
  if [ $((resumed - last)) -ge "$pause" ]; then ok "the pause is at least the $pause s slept ($((resumed - last)) s)"; else no "the pause is $((resumed - last)) s, under the $pause s slept"; fi
else
  no "gap printed no last active line, or no resumed line"
fi
python3 "$script" gap --transcript "$transcript" --threshold "$(python3 -c 'import sys; print(int(sys.argv[1]) / 3600)' "$pause")" >/dev/null
check "gap, with the threshold at the seconds slept: exit" "$?" 1
out=$(CLAUDE_CODE_SESSION_ID="$id" python3 "$script" gap)
if grep -qF "clue	transcript	$transcript	" <<<"$out"; then ok "gap finds the transcript from the session id alone"; else no "gap did not find $transcript from the session id alone"; fi

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
