#!/usr/bin/env bash
# test-catch-up-check.sh: tests skills/catch-up/catch-up-check.py.
#
# Usage: tests/catch-up/test-catch-up-check.sh
# Exit 0 if every case passes. It works on transcripts and repositories it
# writes itself under the system temp folder, reaches no network, and starts
# no session. Scratch directories are left there.

set -uo pipefail
# Under a git hook these would point this test's git commands at the caller's repository.
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
unset CLAUDE_CODE_SESSION_ID CLAUDE_CONFIG_DIR   # the session running this test has its own
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/skills/catch-up/catch-up-check.py"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then fail=$((fail + 1)); echo "FAIL: $1 (a line matches [$3])"; else pass=$((pass + 1)); fi; }
verdict() { tail -n 1 <<<"$1"; }
S="$(mktemp -d "${TMPDIR:-/tmp}/catch-up-check-test.XXXXXX")" && S="$(cd "$S" && pwd -P)"
g() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
entry() { printf '{"type":"%s","timestamp":"%s","message":{"content":"x"}}\n' "$1" "$2"; }
NOW=2026-12-28T07:10:00Z
gap() { python3 "$C" gap --now "$NOW" "$@"; }

# --- gap: a session that came back after three weeks
t="$S/weeks.jsonl"
{ entry user 2026-12-06T20:00:00.000Z; entry assistant 2026-12-06T20:30:10.123Z; entry assistant 2026-12-06T21:14:00.000Z
  entry user 2026-12-28T07:05:00.000Z; entry assistant 2026-12-28T07:06:30.000Z; } > "$t"
o="$(gap --transcript "$t")"; is "three weeks away: exit" "$?" 1
is "three weeks away: verdict" "$(verdict "$o")" "VERDICT: away 21 days 9 hours 51 minutes, at or over the 24 hour threshold"
has "three weeks away: the time it was last active" "$o" "^last active	2026-12-06T21:14:00Z$"
has "three weeks away: the time it came back, and how long ago" "$o" "^resumed	2026-12-28T07:05:00Z	5 minutes ago$"
has "three weeks away: now" "$o" "^now	2026-12-28T07:10:00Z$"
has "three weeks away: the length by itself" "$o" "^away	21 days 9 hours 51 minutes$"
has "the transcript clue counts what it read, and gives the first and last time" "$o" "^clue	transcript	$t	5 entries with a time, 0 without; first 2026-12-06T20:00:00Z, last 2026-12-28T07:06:30Z; file modified [0-9T:-]+Z$"

# --- gap: the order of the lines in the file does not matter
{ entry user 2026-12-28T07:05:00.000Z; entry assistant 2026-12-06T21:14:00.000Z; entry assistant 2026-12-28T07:06:30.000Z
  entry user 2026-12-06T20:00:00.000Z; entry assistant 2026-12-06T20:30:10.123Z; } > "$S/shuffled.jsonl"
o="$(gap --transcript "$S/shuffled.jsonl")"
is "entries out of order in the file: the same answer" "$(verdict "$o")" "VERDICT: away 21 days 9 hours 51 minutes, at or over the 24 hour threshold"

# --- gap: under the threshold
{ entry user 2026-12-28T06:00:00Z; entry assistant 2026-12-28T06:25:00Z; entry user 2026-12-28T07:05:00Z; } > "$S/short.jsonl"
o="$(gap --transcript "$S/short.jsonl")"; is "forty minutes away: exit" "$?" 0
is "forty minutes away: verdict" "$(verdict "$o")" "VERDICT: away 40 minutes, under the 24 hour threshold"
o="$(gap --transcript "$S/short.jsonl" --threshold 0.5)"; is "forty minutes away, half an hour allowed: exit" "$?" 1
is "forty minutes away, half an hour allowed: verdict" "$(verdict "$o")" "VERDICT: away 40 minutes, at or over the 0.5 hour threshold"
{ entry user 2026-12-27T07:05:00Z; entry user 2026-12-28T07:05:00Z; } > "$S/exact.jsonl"
o="$(gap --transcript "$S/exact.jsonl")"; is "exactly the threshold counts as away: exit" "$?" 1
is "exactly the threshold: one unit, in the singular" "$(verdict "$o")" "VERDICT: away 1 day, at or over the 24 hour threshold"
{ entry user 2026-12-27T07:05:01Z; entry user 2026-12-28T07:05:00Z; } > "$S/almost.jsonl"
o="$(gap --transcript "$S/almost.jsonl")"; is "one second under the threshold: exit" "$?" 0
is "one second under the threshold: verdict" "$(verdict "$o")" "VERDICT: away 23 hours 59 minutes, under the 24 hour threshold"

# --- gap: a session that has not written anything since
{ entry user 2026-12-25T07:00:00Z; entry assistant 2026-12-25T07:10:00Z; } > "$S/open.jsonl"
o="$(gap --transcript "$S/open.jsonl")"; is "nothing written for three days: exit" "$?" 1
is "nothing written for three days: verdict" "$(verdict "$o")" "VERDICT: away 3 days, at or over the 24 hour threshold"
hasnt "a pause that has not ended has no resumed line" "$o" "^resumed"
entry user 2026-12-28T07:09:30Z > "$S/one.jsonl"
o="$(gap --transcript "$S/one.jsonl")"; is "one entry, half a minute ago: exit" "$?" 0
is "one entry, half a minute ago: seconds" "$(verdict "$o")" "VERDICT: away 30 seconds, under the 24 hour threshold"

# --- gap: more than one long pause
{ entry user 2026-11-01T00:00:00Z; entry user 2026-11-20T00:00:00Z; entry user 2026-11-20T01:00:00Z
  entry user 2026-11-23T01:00:00Z; entry user 2026-11-23T02:00:00Z; entry user 2026-12-28T07:00:00Z; } > "$S/two.jsonl"
{ entry user 2026-11-01T00:00:00Z; entry user 2026-11-20T00:00:00Z; entry user 2026-11-20T01:00:00Z
  entry user 2026-11-23T01:00:00Z; entry user 2026-11-23T02:00:00Z; entry user 2026-11-23T03:00:00Z; } > "$S/older.jsonl"
o="$(gap --transcript "$S/older.jsonl" --now 2026-11-23T03:30:00Z)"
is "the most recent long pause is the one reported, not the longest" "$(verdict "$o")" "VERDICT: away 3 days, at or over the 24 hour threshold"
has "an earlier long pause is listed with its two ends" "$o" "^pause	19 days	2026-11-01T00:00:00Z	2026-11-20T00:00:00Z	earlier"
has "the reported pause's own start" "$o" "^last active	2026-11-20T01:00:00Z$"
has "how long ago the reported pause ended" "$o" "^resumed	2026-11-23T01:00:00Z	2 hours 30 minutes ago$"
o="$(gap --transcript "$S/two.jsonl")"
is "three long pauses: the last" "$(verdict "$o")" "VERDICT: away 35 days 5 hours, at or over the 24 hour threshold"
is "three long pauses: two earlier ones listed" "$(grep -c '^pause	' <<<"$o")" 2
o="$(gap --transcript "$S/older.jsonl" --now 2026-11-23T03:30:00Z --after 2026-11-23T01:00:00Z)"; is "every long pause ended by --after: exit" "$?" 0
is "every long pause ended by --after: the longest recent one" "$(verdict "$o")" "VERDICT: away 1 hour, under the 24 hour threshold"
hasnt "a pause that ended at --after is not listed" "$o" "^pause"
o="$(gap --transcript "$S/older.jsonl" --now 2026-11-23T03:30:00Z --after 2026-11-20)"
is "--after as a date is midnight UTC: the pause that ended then is left out" "$(grep -c '^pause	' <<<"$o")" 0
is "--after as a date: the later pause is still reported" "$(verdict "$o")" "VERDICT: away 3 days, at or over the 24 hour threshold"
: > "$S/many.jsonl"; for d in 01 03 05 07 09 11 13 15; do entry user "2026-10-${d}T00:00:00Z" >> "$S/many.jsonl"; done
o="$(gap --transcript "$S/many.jsonl" --now 2026-10-15T00:10:00Z)"
is "seven long pauses: five earlier ones listed" "$(grep -c '^pause	2 days' <<<"$o")" 5
has "seven long pauses: the rest are counted" "$o" "^pause	1 more earlier pause"
hasnt "seven long pauses: the oldest is the one not listed" "$o" "^pause	2 days	2026-10-01"

# --- gap: what counts as an entry's time
{ entry user 2026-12-06T21:14:00Z
  printf '{"type":"user","timestamp":"2026-12-28T07:05:00Z","message":{"content":"merged at 2026-12-15T12:00:00Z","timestamp":"2026-12-16T12:00:00Z"},"toolUseResult":{"timestamp":"2026-12-17T12:00:00Z"}}\n'
  printf '{"type":"mode","value":"2026-12-18T12:00:00Z"}\n'
  printf 'not json 2026-12-19T12:00:00Z\n'
  printf '["2026-12-20T12:00:00Z"]\n'
  printf '{"type":"user","timestamp":"2026-12-21T12:00:00"}\n'
  printf '{"type":"user","timestamp":1766318400}\n'
  printf '{"type":"user","timestamp":"2026-13-45T12:00:00Z"}\n'
  printf '\n'; } > "$S/inside.jsonl"
o="$(gap --transcript "$S/inside.jsonl")"
is "a time inside a message, a result, another field, or a line that is not an entry splits no pause" "$(verdict "$o")" "VERDICT: away 21 days 9 hours 51 minutes, at or over the 24 hour threshold"
has "lines without a time of their own, and lines that are not JSON, are counted" "$o" "^clue	transcript	.*	2 entries with a time, 5 without, 1 lines that are not JSON; "
{ entry user 2026-12-06T23:14:00+02:00; entry user "2026-12-06 20:14:00 -0100"; entry user 2026-12-06T21:14Z; entry user 2026-12-28T07:05:00.5Z; } > "$S/zones.jsonl"
o="$(gap --transcript "$S/zones.jsonl")"
is "times with an offset, without seconds, and with a space are read as UTC" "$(verdict "$o")" "VERDICT: away 21 days 9 hours 51 minutes, at or over the 24 hour threshold"
has "times with an offset: all four read" "$o" "	4 entries with a time, 0 without; first 2026-12-06T21:14:00Z, "
{ entry user 2026-12-06T21:14:00Z; entry user 2026-12-28T07:05:00Z; entry user 2026-12-29T00:00:00Z; } > "$S/future.jsonl"
o="$(gap --transcript "$S/future.jsonl")"
is "an entry later than now is left out" "$(verdict "$o")" "VERDICT: away 21 days 9 hours 51 minutes, at or over the 24 hour threshold"
has "an entry later than now is counted" "$o" "2 entries with a time, 0 without, 1 later than now and left out; "

# --- gap: a transcript that gives no time
printf '{"type":"user","at":"2026-12-06T21:14:00Z"}\n{"type":"assistant","at":"2026-12-28T07:05:00Z"}\n' > "$S/changed.jsonl"
o="$(gap --transcript "$S/changed.jsonl" 2>/dev/null)"; is "no entry carries a time, and no other clue: exit" "$?" 3
has "no entry carries a time: said, with the file's own time" "$o" "^clue	transcript	.*	0 entries with a time, 2 without; no entry carries a time this script can read.*; file modified "
has "no entry carries a time, and no other clue: verdict" "$(verdict "$o")" "^VERDICT: error \(no clue gave a time"
echo "a plan" > "$S/notes.md"; TZ=UTC touch -t 202612062100.00 "$S/notes.md"
echo "a ledger" > "$S/ledger.md"; TZ=UTC touch -t 202612270000.00 "$S/ledger.md"
o="$(gap --transcript "$S/changed.jsonl" --notes "$S/ledger.md" --notes "$S/notes.md")"; is "no transcript time, two notes files: exit" "$?" 1
is "no transcript time: the earliest of the other clues, up to now" "$(verdict "$o")" "VERDICT: away 21 days 10 hours 10 minutes, at or over the 24 hour threshold"
has "no transcript time: says which clue it took and why" "$o" "^note	no transcript time, so the earliest of the other clues is taken \(notes $S/notes.md: modified\)"
has "each notes file is a clue with its time" "$o" "^clue	notes	$S/ledger.md	modified 2026-12-27T00:00:00Z$"
hasnt "a pause measured from another clue has no resumed line" "$o" "^resumed"
o="$(gap --transcript "$S/changed.jsonl" --notes "$S/ledger.md")"; is "no transcript time, notes changed a day ago: exit" "$?" 1
o="$(gap --transcript "$S/changed.jsonl" --notes "$S/ledger.md" --threshold 48)"; is "no transcript time, notes changed inside the threshold: exit" "$?" 0
: > "$S/empty.jsonl"
o="$(gap --transcript "$S/empty.jsonl" --notes "$S/notes.md" --now 2026-12-01T00:00:00Z 2>/dev/null)"; is "the only clue is later than now: exit" "$?" 3

# --- gap: which transcript is this session's
mkdir -p "$S/config/projects/-a-project" "$S/config/projects/-another" "$S/home/.claude/projects/-p"
cp "$t" "$S/config/projects/-a-project/0123-abcd.jsonl"; cp "$S/short.jsonl" "$S/config/projects/-a-project/9999-ffff.jsonl"
o="$(CLAUDE_CODE_SESSION_ID=0123-abcd CLAUDE_CONFIG_DIR="$S/config" gap)"; is "this session's own transcript is found by its id: exit" "$?" 1
has "this session's own transcript is the one read" "$o" "^clue	transcript	$S/config/projects/-a-project/0123-abcd.jsonl	5 entries"
cp "$S/short.jsonl" "$S/home/.claude/projects/-p/0123-abcd.jsonl"
o="$(CLAUDE_CODE_SESSION_ID=0123-abcd HOME="$S/home" gap)"; is "without CLAUDE_CONFIG_DIR it looks under ~/.claude: exit" "$?" 0
has "without CLAUDE_CONFIG_DIR it looks under ~/.claude" "$o" "^clue	transcript	$S/home/.claude/projects/-p/0123-abcd.jsonl	"
o="$(CLAUDE_CONFIG_DIR="$S/config" gap --notes "$S/notes.md")"
has "no session id: the transcript is not read, and it says why" "$o" "^clue	transcript	not read: CLAUDE_CODE_SESSION_ID is not set; pass --transcript$"
is "no session id: the other clues still answer" "$(verdict "$o")" "VERDICT: away 21 days 10 hours 10 minutes, at or over the 24 hour threshold"
o="$(CLAUDE_CODE_SESSION_ID=0123-abcd CLAUDE_CONFIG_DIR="$S/config" gap --transcript "$S/short.jsonl")"
has "a transcript that is named wins over the session's own" "$o" "^clue	transcript	$S/short.jsonl	"
cp "$t" "$S/config/projects/-another/0123-abcd.jsonl"
o="$(CLAUDE_CODE_SESSION_ID=0123-abcd CLAUDE_CONFIG_DIR="$S/config" gap 2>/dev/null)"; is "two files with this session's id: exit" "$?" 3
has "two files with this session's id: neither is picked" "$o" "^clue	transcript	not read: 2 files are named 0123-abcd.jsonl under $S/config/projects; pass --transcript$"
o="$(CLAUDE_CODE_SESSION_ID=nobody CLAUDE_CONFIG_DIR="$S/config" gap 2>/dev/null)"
has "no file with this session's id: said" "$o" "^clue	transcript	not read: 0 files are named nobody.jsonl"
o="$(CLAUDE_CODE_SESSION_ID='*' CLAUDE_CONFIG_DIR="$S/config" gap 2>/dev/null)"
has "a session id is a name, not a pattern" "$o" "^clue	transcript	not read: 0 files are named \*.jsonl"
o="$(CLAUDE_CODE_SESSION_ID=../-a-project/9999-ffff CLAUDE_CONFIG_DIR="$S/config" gap 2>/dev/null)"
has "a session id with a slash names no file" "$o" "^clue	transcript	not read: CLAUDE_CODE_SESSION_ID is not a file name"

# --- gap: a branch as a clue
git init -q --bare "$S/remote.git"; git init -q "$S/repo"; git -C "$S/repo" symbolic-ref HEAD refs/heads/main
echo a > "$S/repo/a.txt"; g -C "$S/repo" add -A; GIT_COMMITTER_DATE=2026-12-01T10:00:00Z g -C "$S/repo" commit -q -m one
git -C "$S/repo" remote add origin "$S/remote.git"
GIT_COMMITTER_DATE=2026-12-01T10:00:00Z g -C "$S/repo" checkout -q -b topic/work
echo b >> "$S/repo/a.txt"; GIT_COMMITTER_DATE=2026-12-06T22:50:00+02:00 g -C "$S/repo" commit -q -am two
GIT_COMMITTER_DATE=2026-12-06T21:00:00Z g -C "$S/repo" push -q origin topic/work
o="$(gap --transcript "$t" --repo "$S/repo" --branch topic/work)"
has "a branch gives its newest commit, its last move here, and its last push from here" "$o" "^clue	branch	$S/repo	topic/work	newest commit 2026-12-06T20:50:00Z; last moved here 2026-12-06T20:50:00Z; last pushed from here 2026-12-06T21:00:00Z$"
hasnt "a branch that did not move during the pause draws no note" "$o" "^note"
is "the transcript still decides when a branch is given" "$(verdict "$o")" "VERDICT: away 21 days 9 hours 51 minutes, at or over the 24 hour threshold"
o="$(gap --repo "$S/repo" --branch topic/work)"
is "no transcript: the branch's earliest time is taken" "$(verdict "$o")" "VERDICT: away 21 days 10 hours 20 minutes, at or over the 24 hour threshold"
has "no transcript: says it took the branch's commit" "$o" "^note	no transcript time, so the earliest of the other clues is taken \(branch topic/work in $S/repo: newest commit\)"
echo c >> "$S/repo/a.txt"; GIT_COMMITTER_DATE=2026-12-15T09:00:00Z g -C "$S/repo" commit -q -am "someone else, during the pause"
o="$(gap --transcript "$t" --repo "$S/repo" --branch topic/work --notes "$S/ledger.md" --notes "$S/notes.md")"
has "a branch that moved during the pause draws a note" "$o" "^note	branch topic/work in $S/repo: last moved here 2026-12-15T09:00:00Z, during the pause"
has "a notes file changed during the pause draws a note" "$o" "^note	notes $S/ledger.md: modified 2026-12-27T00:00:00Z, during the pause"
hasnt "a notes file changed before the pause draws none" "$o" "^note	notes $S/notes.md"
hasnt "a push made before the pause draws none" "$o" "^note	.*last pushed"
is "a branch that moved during the pause does not change the answer" "$(verdict "$o")" "VERDICT: away 21 days 9 hours 51 minutes, at or over the 24 hour threshold"
git clone -q "$S/remote.git" "$S/clone" 2>/dev/null; git -C "$S/clone" checkout -q -b topic/work origin/topic/work 2>/dev/null
o="$(gap --transcript "$t" --repo "$S/clone" --branch topic/work --repo "$S/repo" --branch main --branch topic/work)"
has "a pushed branch in a checkout that never pushed it has no push time" "$o" "^clue	branch	$S/clone	topic/work	newest commit 2026-12-06T20:50:00Z; last moved here [0-9T:-]+Z$"
has "one --repo may be followed by several branches" "$o" "^clue	branch	$S/repo	main	newest commit 2026-12-01T10:00:00Z"
is "several repositories and branches: one clue line each" "$(grep -c '^clue	branch	' <<<"$o")" 3

# --- gap: what it refuses
refuses() { local label="$1" want="$2" o; shift 2; o="$(gap "$@" 2>/dev/null)"; is "$label: exit" "$?" 3; has "$label: verdict" "$(verdict "$o")" "^VERDICT: error \($want"; }
refuses "a transcript that is not there" "cannot read $S/nope.jsonl: No such file" --transcript "$S/nope.jsonl"
refuses "a notes file that is not there" "cannot read $S/nope.md: No such file" --transcript "$t" --notes "$S/nope.md"
refuses "a branch that is not there" "cannot read branch nope in $S/repo: " --transcript "$t" --repo "$S/repo" --branch nope
refuses "a folder that is not a repository" "cannot read branch main in $S: " --transcript "$t" --repo "$S" --branch main
refuses "a tag where a branch is wanted" "cannot read branch v1 in $S/repo: " --repo "$S/repo" --branch v1
refuses "--branch before any --repo" "usage: --branch comes after" --transcript "$t" --branch main
refuses "--repo with no --branch" "usage: --repo $S/repo has no --branch" --transcript "$t" --repo "$S/repo"
refuses "a second --repo before the first one's --branch" "usage: --repo $S/repo has no --branch" --repo "$S/repo" --repo "$S/clone" --branch main
refuses "an argument it does not know" "usage: unknown argument --since" --transcript "$t" --since 2026-12-01
refuses "a flag with no value" "usage: --notes needs a value" --transcript "$t" --notes
refuses "two transcripts" "usage: one --transcript" --transcript "$t" --transcript "$S/short.jsonl"
refuses "a threshold of zero" "usage: --threshold takes a number of hours above zero, not 0" --transcript "$t" --threshold 0
refuses "a threshold that is not a number" "usage: --threshold takes a number of hours above zero, not soon" --transcript "$t" --threshold soon
refuses "a threshold that is not a finite number" "usage: --threshold takes a number of hours above zero, not nan" --transcript "$t" --threshold nan
refuses "--after without a zone" "usage: --after takes a time with a zone" --transcript "$t" --after 2026-12-06T21:14:00
refuses "--after that is not before now" "usage: --after is not before now" --transcript "$t" --after 2026-12-28T07:10:00Z
o="$(python3 "$C" gap --transcript "$t" --now yesterday 2>/dev/null)"; is "--now that is not a time: exit" "$?" 3
o="$(python3 "$C" 2>&1)"; is "no subcommand: exit" "$?" 3; has "no subcommand: the usage text" "$o" "catch-up-check.py gap "
is "no subcommand: verdict" "$(verdict "$o")" "VERDICT: error (usage)"
o="$(python3 "$C" nope 2>/dev/null)"; is "an unknown subcommand: exit" "$?" 3

# --- gap: the real clock
entry user "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$S/live.jsonl"
o="$(python3 "$C" gap --transcript "$S/live.jsonl")"; is "without --now it measures to the real time: exit" "$?" 0
has "without --now it measures to the real time" "$(verdict "$o")" "^VERDICT: away [0-9]+ seconds?, under the 24 hour threshold$"

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
