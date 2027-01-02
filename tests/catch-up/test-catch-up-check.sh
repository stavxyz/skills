#!/usr/bin/env bash
# test-catch-up-check.sh: tests skills/catch-up/catch-up-check.py.
#
# Usage: tests/catch-up/test-catch-up-check.sh
# Exit 0 if every case passes. It works on transcripts and repositories it
# writes itself under the system temp folder, reaches no network (the remote
# it fetches from is a folder beside them, and gh is a stub on PATH that
# prints canned answers), and starts no session. A run in which every case
# passes removes its scratch directory. A run with a failing case leaves it
# there, since a FAIL line can name a path in it. With CATCH_UP_TEST_KEEP=1
# set, a passing run leaves it there too, to be looked at, and prints its
# path before the count.

set -uo pipefail
# Under a git hook these would point this test's git commands at the caller's repository.
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
unset CLAUDE_CODE_SESSION_ID CLAUDE_CONFIG_DIR   # the session running this test has its own
# The settings of whoever runs this would decide some answers: push.default, for one, changes what git says of a push.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/skills/catch-up/catch-up-check.py"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then fail=$((fail + 1)); echo "FAIL: $1 (a line matches [$3])"; else pass=$((pass + 1)); fi; }
verdict() { tail -n 1 <<<"$1"; }
S="$(mktemp -d "${TMPDIR:-/tmp}/catch-up-check-test.XXXXXX")" && S="$(cd "$S" && pwd -P)" || exit 3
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
has "three weeks away: with no earlier pause, the time to ask from is when it was last active" "$o" "^check from	2026-12-06T21:14:00Z	the time it was last active$"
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
is "seven long pauses: the oldest is listed, and first, since its start is the time every other question is asked from" "$(grep '^pause' <<<"$o" | head -1 | cut -f2,3)" "2 days	2026-10-01T00:00:00Z"
is "seven long pauses: the count of the rest comes right after the oldest" "$(grep '^pause' <<<"$o" | sed -n 2p)" "pause	1 more earlier pause(s) of at least the threshold, after that one, are not listed"
hasnt "seven long pauses: the one not listed is the second oldest" "$o" "^pause	2 days	2026-10-03"
has "seven long pauses: the time to ask from is the start of the oldest, listed or not" "$o" "^check from	2026-10-01T00:00:00Z	the start of the oldest pause of at least the threshold$"
is "seven long pauses: the four most recent earlier ones follow, oldest first" "$(grep '^pause	2 days' <<<"$o" | cut -f3 | cut -c6-10 | tr '\n' ' ')" "10-01 10-05 10-07 10-09 10-11 "
# The work is older than the transcript: the stretch from an older clue to the transcript's first entry is a pause too.
echo "an old plan" > "$S/old-notes.md"; TZ=UTC touch -t 202612062100.00 "$S/old-notes.md"
{ entry user 2026-12-28T06:00:00Z; entry assistant 2026-12-28T06:25:00Z; entry user 2026-12-28T07:05:00Z; } > "$S/late.jsonl"
o="$(gap --transcript "$S/late.jsonl" --notes "$S/old-notes.md")"; is "notes older than the transcript's first entry: exit" "$?" 1
has "notes older than the transcript: a note says that stretch counts, and which clues to leave out" "$o" "^note	notes $S/old-notes.md: modified 2026-12-06T21:00:00Z is 21 days 9 hours before the transcript's first entry: the work is older than this transcript, so that stretch counts as a pause \(a branch or notes file that this session's own work is not on, such as a long-lived main, says nothing of it: leave that one out\)$"
has "notes older than the transcript: last active is the older clue's time" "$o" "^last active	2026-12-06T21:00:00Z$"
has "notes older than the transcript: the time to ask from is that time" "$o" "^check from	2026-12-06T21:00:00Z	the time it was last active$"
is "notes older than the transcript: that stretch is the answer" "$(verdict "$o")" "VERDICT: away 21 days 9 hours, at or over the 24 hour threshold"
o="$(gap --transcript "$S/late.jsonl" --notes "$S/old-notes.md" --after 2026-12-10T00:00:00Z)"; is "--after a time inside that stretch: it still counts" "$?" 1
o="$(gap --transcript "$S/late.jsonl" --notes "$S/old-notes.md" --after 2026-12-28T06:00:00Z)"; is "--after the transcript's first entry: exit" "$?" 0
is "--after the transcript's first entry: the stretch is left out of the answer" "$(verdict "$o")" "VERDICT: away 40 minutes, under the 24 hour threshold"
hasnt "--after the transcript's first entry: no note says the stretch counts" "$o" "counts as a pause"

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
is "the only clue is later than now: verdict" "$(verdict "$o")" "VERDICT: error (no clue gave a time: pass --transcript, a --repo with a --branch, or --notes)"
o="$(gap --transcript "$t" --notes "$S/notes.md" --now 2026-12-01T00:00:00Z 2>/dev/null)"
has "a transcript whose every entry is later than now gives no time, and the clue says why" "$o" "^clue	transcript	$t	0 entries with a time, 0 without, 5 later than now and left out; every entry with a time is later than now, so the transcript gives none; file modified "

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
refuses "a flag with an empty value" "usage: --notes needs a value" --transcript "$t" --notes ""
refuses "a revision where a branch is wanted" "cannot read branch topic/work\^ in $S/repo: that is not a branch name" --repo "$S/repo" --branch 'topic/work^'
refuses "two transcripts" "usage: one --transcript" --transcript "$t" --transcript "$S/short.jsonl"
refuses "a threshold of zero" "usage: --threshold takes a number of hours above zero, not 0" --transcript "$t" --threshold 0
refuses "a threshold that is not a number" "usage: --threshold takes a number of hours above zero, not soon" --transcript "$t" --threshold soon
refuses "a threshold that is not a finite number" "usage: --threshold takes a number of hours above zero, not nan" --transcript "$t" --threshold nan
refuses "--after without a zone" "usage: --after takes a time with a zone" --transcript "$t" --after 2026-12-06T21:14:00
refuses "--after that is not before now" "usage: --after is not before now" --transcript "$t" --after 2026-12-28T07:10:00Z
o="$(python3 "$C" gap --transcript "$t" --now yesterday 2>/dev/null)"; is "--now that is not a time: exit" "$?" 3
is "--now that is not a time: verdict" "$(verdict "$o")" "VERDICT: error (usage: --now takes a time with a zone, like 2026-12-06T21:14:00Z, or a date, not yesterday)"
o="$(python3 "$C" 2>&1)"; is "no subcommand: exit" "$?" 3; has "no subcommand: the usage text" "$o" "catch-up-check.py gap "
is "no subcommand: verdict" "$(verdict "$o")" "VERDICT: error (usage)"
o="$(python3 "$C" nope 2>/dev/null)"; is "an unknown subcommand: exit" "$?" 3
is "an unknown subcommand: verdict" "$(verdict "$o")" "VERDICT: error (usage)"

# --- gap: the real clock
entry user "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$S/live.jsonl"
o="$(python3 "$C" gap --transcript "$S/live.jsonl")"; is "without --now it measures to the real time: exit" "$?" 0
has "without --now it measures to the real time" "$(verdict "$o")" "^VERDICT: away [0-9]+ seconds?, under the 24 hour threshold$"

# --- base and rules: a remote, this session's checkout of it, and someone else's
mkdir "$S/b"; R="$S/b/remote.git"; W="$S/b/work"; O="$S/b/other"
commit() { # commit DIR DATE MESSAGE: everything in DIR, dated DATE, by WHO
  git -C "$1" add -A && GIT_AUTHOR_DATE="$2" GIT_COMMITTER_DATE="$2" git -c user.name="${WHO:-t}" -c user.email=t@example.invalid -c commit.gpgsign=false -C "$1" commit -q -m "$3"; }
git init -q --bare "$R"; git -C "$R" symbolic-ref HEAD refs/heads/main
git init -q "$O"; git -C "$O" symbolic-ref HEAD refs/heads/main; git -C "$O" remote add origin "$R"
mkdir -p "$O/src" "$O/.github/workflows" "$O/docs"
printf 'one\n' > "$O/src/app.py"; printf 'two\n' > "$O/src/util.py"; printf 'odd\n' > "$O/src/"$'odd\tname \303\251.py'
for n in 1 2 3 4 5 6 7; do printf 'f\n' > "$O/src/f$n.py"; done
printf 'rules\n' > "$O/CLAUDE.md"; printf 'ci\n' > "$O/.github/workflows/ci.yml"; printf 'd\n' > "$O/docs/CLAUDE.md"
commit "$O" 2026-12-01T10:00:00Z "start"; g -C "$O" push -q origin main
g -C "$O" push -q origin main:refs/heads/release main:refs/heads/stable
git clone -q "$R" "$W"; START="$(git -C "$W" rev-parse origin/main)"
git -C "$W" checkout -q -b topic; printf 'one, mine\n' > "$W/src/app.py"; printf 'new\n' > "$W/src/mine.py"; printf 'odd, mine\n' > "$W/src/"$'odd\tname \303\251.py'
for n in 1 2 3 4 5 6 7; do printf 'f, mine\n' > "$W/src/f$n.py"; done
commit "$W" 2026-12-02T10:00:00Z "my work"
base() { python3 "$C" base "$W" origin/main topic "$@"; }
rules() { python3 "$C" rules "$W" origin/main "$@"; }

# The user's settings that make a fetch drop things: the script's fetch must obey neither.
git -C "$W" config fetch.prune true; git -C "$W" config fetch.pruneTags true; git -C "$W" tag mine-local
git -C "$W" config remote.origin.prune true; git -C "$W" config remote.origin.pruneTags true; git -C "$W" config remote.origin.tagOpt --tags

o="$(base)"; is "base, nothing moved: exit" "$?" 0
is "base, nothing moved: verdict" "$(verdict "$o")" "VERDICT: nothing reached origin/main since then, no commit that topic lacks touches its files, and no copy of it on a remote is ahead"
has "base says which remote it fetched, and which of its branches" "$o" "^fetched	origin	main$"
has "base prints the commit the base is at" "$o" "^base	origin/main	$START$"
has "base prints where the branch left the base" "$o" "^fork	$START	where topic left origin/main$"
has "with no --since it starts where the branch left the base" "$o" "^since	$START	where topic left origin/main$"
has "a branch level with the base is behind by nothing" "$o" "^behind	0	commit\(s\) on origin/main that topic lacks$"
has "and ahead by its own commits" "$o" "^ahead	1	commit\(s\) on topic that origin/main lacks$"
has "the files the branch changes are counted" "$o" "^files	10	file\(s\) topic changes$"
has "a branch that was never pushed has no copy" "$o" "^note	topic has no copy on a remote: origin has no branch of that name, and this checkout knows of none elsewhere$"
o="$(rules --since "$START")"; is "rules, nothing moved: exit" "$?" 0
is "rules, nothing moved: verdict" "$(verdict "$o")" "VERDICT: the repository's instructions on origin/main are as they were"
hasnt "rules, nothing moved: no file to read again" "$o" "^(reread|removed|rule|note)	"

# Someone else lands a pull request that changes two of the branch's files, a direct commit that changes seven, and new rules.
# They also push a tag and a branch nobody here asked about.
git -C "$O" checkout -q -b fix; printf 'one, theirs\n' > "$O/src/app.py"; printf 'odd, theirs\n' > "$O/src/"$'odd\tname \303\251.py'; printf 'r\n' > "$O/docs/readme.md"
WHO="Someone Else" commit "$O" 2026-12-09T10:00:00Z "fix the app"
git -C "$O" checkout -q main
GIT_AUTHOR_DATE=2026-12-10T10:00:00Z GIT_COMMITTER_DATE=2026-12-10T10:00:00Z git -c user.name="Someone Else" -c user.email=t@example.invalid -c commit.gpgsign=false -C "$O" merge -q --no-ff -m "Merge pull request #7" fix
MERGE="$(git -C "$O" rev-parse HEAD)"
for n in 1 2 3 4 5 6 7; do printf 'f, theirs\n' > "$O/src/f$n.py"; done; printf 'two, theirs\n' > "$O/src/util.py"
WHO="Someone Else" commit "$O" 2026-12-12T10:00:00Z "tidy"; MID="$(git -C "$O" rev-parse HEAD)"
printf 'rules, changed\n' > "$O/CLAUDE.md"; printf 'ci, changed\n' > "$O/.github/workflows/ci.yml"; printf 'u\n' > "$O/docs/unrelated.md"
WHO="Someone Else" commit "$O" 2026-12-14T10:00:00Z "new rules"; TIP="$(git -C "$O" rev-parse HEAD)"
git -C "$O" tag v2; g -C "$O" push -q origin main v2 main:refs/heads/unasked
is "before the command runs, this checkout has not seen the push" "$(git -C "$W" rev-parse origin/main)" "$START"
# This run's fetch is the first move of origin/main that this checkout records, and the test dates it 2026-12-15.
o="$(GIT_COMMITTER_DATE=2026-12-15T00:00:00Z base)"; is "base, the base moved: exit" "$?" 1
is "base, the base moved: verdict" "$(verdict "$o")" "VERDICT: 4 commit(s) reached origin/main since then; 2 commit(s) that topic lacks touch files it changes"
has "its fetch brought the base up to date" "$o" "^base	origin/main	$TIP$"
has "behind counts every commit the branch lacks" "$o" "^behind	4	commit"
has "moved counts them, and how many are on the first-parent line" "$o" "^moved	4	commit\(s\) reached origin/main since then, 3 of them on its first-parent line$"
has "a merge is listed with what it brought in: date, author, subject, and the shared files, with a tab in a name made printable" "$o" "^touch	${MERGE:0:12}	2026-12-10T10:00:00Z	Someone Else	Merge pull request #7	src/app.py, src/odd\?name é.py$"
has "a commit that changes more than five shared files names five and counts the rest" "$o" "^touch	${MID:0:12}	2026-12-12T10:00:00Z	Someone Else	tidy	src/f1.py, src/f2.py, src/f3.py, src/f4.py, src/f5.py, and 2 more$"
is "a commit that changes none of the branch's files is not listed, and the newest is first" "$(grep '^touch' <<<"$o" | cut -f2 | tr '\n' ' ')" "${MID:0:12} ${MERGE:0:12} "
touches="$(grep '^touch' <<<"$o")"
is "the fetch brought no tag and dropped none, whatever the user's settings" "$(git -C "$W" tag | tr '\n' ' ')" "mine-local "
git -C "$W" rev-parse --verify --quiet refs/remotes/origin/unasked >/dev/null; is "the fetch brought no branch that was not asked about" "$?" 1
is "the fetch wrote no FETCH_HEAD" "$(find "$W/.git" -maxdepth 1 -name FETCH_HEAD | wc -l | tr -d ' ')" 0

# The user's git settings, and a subfolder given as the repository, change nothing.
git -C "$W" config diff.relative true; git -C "$W" config diff.renames copies; git -C "$W" config color.ui always
git -C "$W" config log.showSignature true; git -C "$W" config diff.ignoreSubmodules all; git -C "$W" config log.date relative
o="$(python3 "$C" base "$W/src" origin/main topic)"; is "base from a subfolder, under odd settings: exit" "$?" 1
is "base from a subfolder, under odd settings: the same commits and files" "$(grep '^touch' <<<"$o")" "$touches"
has "base from a subfolder, under odd settings: the same count of files" "$o" "^files	10	"
o="$(python3 "$C" rules "$W/src" origin/main --since "$START")"; is "rules from a subfolder, under odd settings: exit" "$?" 1
has "rules from a subfolder, under odd settings: names are from the top" "$o" "^reread	CLAUDE.md$"
for k in diff.relative diff.renames color.ui log.showSignature diff.ignoreSubmodules log.date; do git -C "$W" config --unset "$k"; done

# Files changed and not committed are the branch's files too, when the checkout has the branch out.
printf 'two, mine and loose\n' > "$W/src/util.py"; printf 'r, mine and new\n' > "$W/docs/readme.md"
o="$(base)"; has "uncommitted files are counted with the branch's" "$o" "^files	12	file\(s\) topic changes, 2 of them not committed$"
has "a commit on the base that changes a file edited and not committed is listed" "$o" "^touch	${MID:0:12}	.*	src/f1.py, src/f2.py, src/f3.py, src/f4.py, src/f5.py, and 3 more$"
has "a commit on the base that adds a file this checkout also holds, untracked, is listed" "$o" "^touch	${MERGE:0:12}	.*	docs/readme.md, src/app.py, src/odd\?name é.py$"
git -C "$W" checkout -q -- src/util.py; rm "$W/docs/readme.md"
git -C "$W" checkout -q --detach; o="$(base)"
has "with another thing checked out, a note says uncommitted files are not counted" "$o" "^note	$W does not have topic checked out, so files changed and not committed are not counted$"
git -C "$W" checkout -q topic

# --since as a commit
o="$(base --since "$TIP")"; is "since the base's own tip, with commits the branch lacks that touch its files: exit" "$?" 1
is "since the base's own tip: nothing reached it, and what was there before is still in the way" "$(verdict "$o")" "VERDICT: 2 commit(s) that topic lacks touch files it changes"
has "since a commit: the since line says so" "$o" "^since	$TIP	the commit given$"
has "since the base's own tip: nothing moved" "$o" "^moved	0	"
is "the touch lines do not depend on --since" "$(grep '^touch' <<<"$o")" "$touches"
o="$(base --since "$MID")"; is "since an earlier commit: exit" "$?" 1
is "since an earlier commit: only what came after it is counted as moved" "$(verdict "$o")" "VERDICT: 1 commit(s) reached origin/main since then; 2 commit(s) that topic lacks touch files it changes"
# --since as a time: what this checkout's copy of the base held then, by its record of fetches, whatever dates the commits carry
o="$(base --since 2026-12-16T00:00:00Z)"; is "since a time after the fetch that brought the commits: exit" "$?" 1
has "since a time after that fetch: the base as this checkout had it by then" "$o" "^since	$TIP	what this checkout's copy of origin/main held at 2026-12-16T00:00:00Z, by its record of fetches$"
is "since a time after that fetch: nothing reached the base" "$(verdict "$o")" "VERDICT: 2 commit(s) that topic lacks touch files it changes"
o="$(base --since 2026-12-15T00:00:00Z)"; has "a fetch made at the time given had happened by then" "$o" "^since	$TIP	"
o="$(base --since 2026-12-14T23:59:59Z)"; has "a second earlier is before the record begins: base starts at the fork and says why" "$o" "^since	$START	where topic left origin/main: this checkout has no record of what origin/main held at 2026-12-14T23:59:59Z$"
is "since a time before that fetch: every commit it brought counts, also the ones dated earlier" "$(verdict "$o")" "VERDICT: 4 commit(s) reached origin/main since then; 2 commit(s) that topic lacks touch files it changes"
o="$(base --since 2026-12-15T01:59:59+02:00)"; has "a time in another zone is the same moment" "$o" "^since	$START	"
o="$(base --since 2026-11-01)"; has "a date alone is midnight UTC" "$o" "^since	$START	where topic left origin/main: this checkout has no record of what origin/main held at 2026-11-01T00:00:00Z$"
for bad in "--since nonsense" "--since" "--since $TIP --since $TIP" "--since 2999-01-01" "--fetch-timeout 0" "--fetch-timeout soon" "--frob 1"; do
  # shellcheck disable=SC2086  # the words of one case are separate arguments
  o="$(base $bad 2>/dev/null)"; is "base $bad: exit" "$?" 3; has "base $bad: a usage error" "$(verdict "$o")" "^VERDICT: error \(usage: "
done
o="$(base --since 2999-01-01 2>/dev/null)"; is "base, a time later than now: said" "$(verdict "$o")" "VERDICT: error (usage: --since 2999-01-01T00:00:00Z is later than now)"
o="$(python3 "$C" base "$W" origin/main 2>/dev/null)"; is "base with no branch named: exit" "$?" 3
is "base with no branch named: a usage error" "$(verdict "$o")" "VERDICT: error (usage: base REPO BASE BRANCH [--since COMMIT-or-TIME] [--fetch-timeout SECONDS])"
o="$(python3 "$C" base "$W" origin/main nope 2>/dev/null)"; is "base with a branch that does not exist: exit" "$?" 3; has "base with a branch that does not exist: says so" "$(verdict "$o")" "has no local branch nope"
o="$(python3 "$C" base "$W" origin/main 'topic^' 2>/dev/null)"; is "base with a revision where a branch is wanted: exit" "$?" 3; is "base with a revision where a branch is wanted: says so" "$(verdict "$o")" "VERDICT: error (usage: topic^ is not a branch name)"
o="$(python3 "$C" base "$W" 'origin/main^' topic 2>/dev/null)"; is "base with a revision where the base is wanted: exit" "$?" 3; is "base with a revision where the base is wanted: says so" "$(verdict "$o")" "VERDICT: error (usage: main^ is not a branch name)"
o="$(python3 "$C" base "" origin/main topic 2>/dev/null)"; is "base with an empty repository: exit" "$?" 3; is "base with an empty repository: says so, and reads no other folder" "$o" "VERDICT: error (usage: REPO is empty)"
o="$(python3 "$C" rules "" origin/main --since "$START" 2>/dev/null)"; is "rules with an empty repository: says so" "$o" "VERDICT: error (usage: REPO is empty)"
o="$(python3 "$C" base "$S/not-a-repo" origin/main topic 2>/dev/null)"; is "base on a folder that is no repository: exit" "$?" 3; has "base on a folder that is no repository: says so" "$(verdict "$o")" "^VERDICT: error \(cannot read .*not-a-repo as a git repository"
o="$(python3 "$C" base "$W" main topic 2>/dev/null)"; is "a base that is not a remote's branch: exit" "$?" 3; has "a base that is not a remote's branch: says so" "$(verdict "$o")" "main is on no remote of this repository"
o="$(python3 "$C" base "$W" origin/never topic 2>/dev/null)"; is "a base the remote never had: exit" "$?" 3; has "a base the remote never had: says so" "$(verdict "$o")" "^VERDICT: error \(origin has no branch never\)$"
git -C "$W" branch alone "$(g -C "$W" commit-tree -m alone "$(git -C "$W" mktree </dev/null)")"
o="$(python3 "$C" base "$W" origin/main alone 2>/dev/null)"; is "a branch that shares no history with the base: exit" "$?" 3; has "a branch that shares no history with the base: says so" "$(verdict "$o")" "alone and origin/main share no history"

# rules: what changed, since a commit and since a time
o="$(rules --since "$START")"; is "rules, new rules landed: exit" "$?" 1
is "rules, new rules landed: verdict" "$(verdict "$o")" "VERDICT: 2 file(s) of the repository's instructions differ on origin/main"
has "the commit that changed them, with its date, author, subject, and the files" "$o" "^rule	${TIP:0:12}	2026-12-14T10:00:00Z	Someone Else	new rules	.github/workflows/ci.yml, CLAUDE.md$"
is "each file to read again, and no other file of that commit" "$(grep -E '^(reread|removed)' <<<"$o" | tr '\n\t' ' :')" "reread:.github/workflows/ci.yml reread:CLAUDE.md "
o="$(rules --since "$TIP")"; is "rules since the tip: exit" "$?" 0
o="$(rules --since 2026-12-13T00:00:00Z 2>/dev/null)"; is "rules since a time before the record of fetches begins: it cannot tell" "$?" 3
has "rules since a time before the record begins: it asks for a commit" "$(verdict "$o")" "^VERDICT: error \(this checkout has no record of what origin/main held at 2026-12-13T00:00:00Z: give --since a commit, "
o="$(rules --since 2026-12-15T00:00:00Z)"; is "rules since a time after this checkout fetched the change: exit" "$?" 0
o="$(rules --since 2999-01-01 2>/dev/null)"; is "rules, a time later than now: exit" "$?" 3
is "rules, a time later than now: said" "$(verdict "$o")" "VERDICT: error (usage: --since 2999-01-01T00:00:00Z is later than now)"
o="$(rules 2>/dev/null)"; is "rules with no --since: exit" "$?" 3; has "rules with no --since: a usage error" "$(verdict "$o")" "^VERDICT: error \(usage: rules "
printf 'a\n' > "$O/docs/AGENTS.md"; mkdir -p "$O/deep/er" "$O/.claude" "$O/.githooks"; printf 'c\n' > "$O/deep/er/CONTRIBUTING.md"; printf '{}\n' > "$O/.claude/settings.json"
printf 'not one\n' > "$O/src/CLAUDE.md.txt"; printf 'nor this\n' > "$O/src/MYCLAUDE.md"; git -C "$O" rm -q docs/CLAUDE.md
printf 'how to release\n' > "$O/RELEASING.md"; printf 'a hook\n' > "$O/.githooks/pre-push"
WHO="Someone Else" commit "$O" 2026-12-16T10:00:00Z "more rules"; g -C "$O" push -q origin main; MORE="$(git -C "$O" rev-parse HEAD)"
o="$(rules --since "$TIP")"; is "rules, files added and one removed: exit" "$?" 1
is "rules: files of those names at any depth, everything under .claude and .github, and the removed one" "$(grep -E '^(reread|removed)' <<<"$o" | tr '\n\t' ' :')" "reread:.claude/settings.json reread:deep/er/CONTRIBUTING.md reread:docs/AGENTS.md removed:docs/CLAUDE.md "
o="$(rules --since "$TIP" RELEASING.md ./.githooks/ src/nothing.md)"
is "rules: a file and a folder the caller names are compared too" "$(grep -E '^(reread|removed)' <<<"$o" | tr '\n\t' ' :')" "reread:.claude/settings.json reread:.githooks/pre-push reread:RELEASING.md reread:deep/er/CONTRIBUTING.md reread:docs/AGENTS.md removed:docs/CLAUDE.md "
is "rules, with paths named: verdict" "$(verdict "$o")" "VERDICT: 6 file(s) of the repository's instructions differ on origin/main"
printf 'rules, changed again\n' > "$O/CLAUDE.md"; WHO="Someone Else" commit "$O" 2026-12-17T10:00:00Z "try a rule"
printf 'rules, changed\n' > "$O/CLAUDE.md"; WHO="Someone Else" commit "$O" 2026-12-18T10:00:00Z "take it back"; g -C "$O" push -q origin main
o="$(rules --since "$MORE")"; is "rules changed and changed back: exit" "$?" 0
has "rules changed and changed back: the commits are listed" "$o" "^rule	[0-9a-f]{12}	2026-12-17T10:00:00Z	Someone Else	try a rule	CLAUDE.md$"
has "rules changed and changed back: a note says so" "$o" "^note	2 commit\(s\) changed the repository's instructions and left them as they were$"
is "rules changed and changed back: verdict" "$(verdict "$o")" "VERDICT: the repository's instructions on origin/main are as they were"
NOWTIP="$(git -C "$O" rev-parse HEAD)"

# A second branch, level with the base, whose copy on the remote someone else pushes to
git -C "$W" checkout -q -b quiet "$NOWTIP"; printf 'q\n' > "$W/src/quiet.py"; commit "$W" 2026-12-18T12:00:00Z "quiet work"
baseq() { python3 "$C" base "$W" origin/main quiet "$@"; }
o="$(baseq)"; is "a branch level with the base and never pushed: exit" "$?" 0
g -C "$W" push -q origin quiet
o="$(baseq)"; is "the branch's copy on the remote is level: exit" "$?" 0
has "the branch's copy is fetched by name with the base" "$o" "^fetched	origin	main, quiet$"
has "the branch's copy on the remote is level: the line says so" "$o" "^pushed	origin/quiet	0	commit\(s\) there that quiet lacks$"
hasnt "a branch with a copy gets no note that it has none" "$o" "has no copy"
git -C "$O" fetch -q origin; git -C "$O" checkout -q -b quiet origin/quiet; printf 'theirs\n' > "$O/src/quiet.py"
WHO="Someone Else" commit "$O" 2026-12-19T10:00:00Z "a push to your branch"; g -C "$O" push -q origin quiet; git -C "$O" checkout -q main
o="$(baseq)"; is "someone pushed to the branch: exit" "$?" 1
is "someone pushed to the branch: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/quiet that quiet lacks"
has "someone pushed to the branch: the newest commit there" "$o" "^pushed	origin/quiet	1	commit\(s\) there that quiet lacks	newest	[0-9a-f]{12}	2026-12-19T10:00:00Z	Someone Else	a push to your branch$"
o="$(baseq --since "$START")"; is "the base moved and someone pushed: verdict names both" "$(verdict "$o")" "VERDICT: 7 commit(s) reached origin/main since then; 1 commit(s) on origin/quiet that quiet lacks"
# A branch of the same name that someone else pushed, and that this checkout has never seen, is a copy too.
g -C "$O" push -q origin "$TIP:refs/heads/topic"
o="$(base)"; has "a branch of this name on the base's remote, unknown here, is fetched and compared" "$o" "^pushed	origin/topic	4	commit\(s\) there that topic lacks	newest	${TIP:0:12}	"
g -C "$O" push -q origin :topic
o="$(base)"; has "once this checkout knows that copy, its deletion is said" "$o" "^note	origin/topic is gone from its remote: the branch was deleted there, as a merged pull request's often is$"
git -C "$W" update-ref -d refs/remotes/origin/topic
# An upstream of another name is a copy too, and the base is never one.
g -C "$W" push -q origin quiet:refs/heads/elsewhere; git -C "$W" branch -q --set-upstream-to=origin/elsewhere quiet
o="$(baseq)"; has "the branch's upstream is a copy, whatever its name" "$o" "^pushed	origin/elsewhere	0	"
git -C "$W" branch -q --set-upstream-to=origin/main quiet
o="$(baseq)"; hasnt "a branch that tracks the base does not have the base as its copy" "$o" "^pushed	origin/main"
git -C "$W" branch -q --set-upstream-to=origin/elsewhere quiet
# The copies are deleted on the remote. This checkout's own record of them is left alone, so every later run says so.
g -C "$O" push -q origin :quiet :elsewhere
o="$(baseq)"; is "the branch's copies were deleted on the remote: exit" "$?" 1
is "the branch's copies were deleted on the remote: verdict" "$(verdict "$o")" "VERDICT: origin/elsewhere is gone from its remote; origin/quiet is gone from its remote"
has "the branch's copies were deleted on the remote: a note each" "$o" "^note	origin/quiet is gone from its remote: the branch was deleted there, as a merged pull request's often is$"
hasnt "a copy that is gone is not compared from this checkout's old record of it" "$o" "^pushed"
has "the fetch says what it could bring" "$o" "^fetched	origin	main$"
git -C "$W" rev-parse --verify --quiet refs/remotes/origin/quiet >/dev/null; is "the fetch dropped no record of a deleted branch, whatever the user's settings" "$?" 0
o="$(baseq)"; is "a later run says so again" "$(verdict "$o")" "VERDICT: origin/elsewhere is gone from its remote; origin/quiet is gone from its remote"
git -C "$W" branch -q --unset-upstream quiet; git -C "$W" checkout -q topic

# The base itself is deleted on the remote, for each subcommand.
g -C "$O" push -q origin :release :stable
o="$(python3 "$C" base "$W" origin/release topic)"; is "base, the base was deleted on the remote: exit" "$?" 1
is "base, the base was deleted on the remote: verdict" "$(verdict "$o")" "VERDICT: origin/release is gone from its remote"
has "base, the base was deleted on the remote: a note" "$o" "^note	origin/release is gone from its remote: the branch was deleted or renamed there$"
o="$(python3 "$C" base "$W" origin/release topic)"; is "base, the base was deleted on the remote: a later run says so again" "$?" 1
o="$(python3 "$C" rules "$W" origin/stable --since "$START")"; is "rules, the base was deleted on the remote: exit" "$?" 1
is "rules, the base was deleted on the remote: verdict" "$(verdict "$o")" "VERDICT: origin/stable is gone from its remote"

# More commits touch the branch's files than are shown.
for n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22; do printf '%s\n' "$n" > "$O/src/f1.py"; WHO="Someone Else" commit "$O" "2026-12-20T10:00:$((n + 10))Z" "edit $n"; done
g -C "$O" push -q origin main
o="$(base)"; is "24 commits touch the branch's files: 20 are listed, and a line counts the rest" "$(grep -cE '^touch	[0-9a-f]{12}	' <<<"$o") $(grep -c '^touch	4 older commit(s) that touch its files are not listed$' <<<"$o")" "20 1"
has "the newest is listed first" "$(grep -m1 '^touch' <<<"$o")" "	edit 22	src/f1.py$"
has "the verdict counts all of them" "$(verdict "$o")" "; 24 commit\(s\) that topic lacks touch files it changes$"
EDITS="$(git -C "$O" rev-parse HEAD)"

# The base is rewritten: it no longer holds what this checkout had of it, nor the commit the session knew.
git -C "$O" reset -q --hard "$MID"; printf 'another history\n' > "$O/docs/other.md"; WHO="Someone Else" commit "$O" 2026-12-21T10:00:00Z "rewritten"; g -C "$O" push -q --force origin main
o="$(base --since "$NOWTIP")"; is "the base was rewritten: exit" "$?" 1
has "the base was rewritten: a note names what this checkout had of it" "$o" "^note	origin/main was rewritten: this checkout had it at ${EDITS:0:12}, which it no longer holds$"
has "the base was rewritten: a note names the commit that is gone from it" "$o" "^note	${NOWTIP:0:12} is not on origin/main: origin/main was rewritten since, or that commit was never on it$"
is "the base was rewritten: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) reached origin/main since then; 2 commit(s) that topic lacks touch files it changes; origin/main was rewritten; origin/main does not hold the commit it is counted from"
o="$(rules --since "$NOWTIP")"; is "rules after a rewrite compares the two trees: exit" "$?" 1
has "rules after a rewrite: the note" "$o" "^note	${NOWTIP:0:12} is not on origin/main"
has "rules after a rewrite: what differs between them" "$o" "^removed	docs/AGENTS.md$"
# The run whose fetch finds the rewrite says so with no --since too; so does a later one that asks by time.
git -C "$O" reset -q --hard "$MERGE"; printf 'a third history\n' > "$O/docs/third.md"; WHO="Someone Else" commit "$O" 2026-12-22T10:00:00Z "rewritten again"; g -C "$O" push -q --force origin main
o="$(GIT_COMMITTER_DATE=2026-12-23T00:00:00Z base)"; has "a rewrite found with no --since: the verdict says so" "$(verdict "$o")" "; origin/main was rewritten$"
o="$(base --since 2026-12-22T23:00:00Z)"; has "a later run that asks by time starts from what the checkout held then, which the base no longer holds" "$(verdict "$o")" "; origin/main does not hold the commit it is counted from$"
hasnt "a later run's fetch found nothing rewritten" "$o" "^note	origin/main was rewritten"

# --- base and rules: what a checkout's own record of its fetches can and cannot say
mkdir "$S/c"; R2="$S/c/remote.git"; O2="$S/c/other"
git init -q --bare "$R2"; git -C "$R2" symbolic-ref HEAD refs/heads/main
git init -q "$O2"; git -C "$O2" symbolic-ref HEAD refs/heads/main; git -C "$O2" remote add origin "$R2"
mkdir -p "$O2/src"; printf 'one\n' > "$O2/src/app.py"; printf 'rules\n' > "$O2/CLAUDE.md"
commit "$O2" 2026-12-01T10:00:00Z "start"; g -C "$O2" push -q origin main main:refs/heads/develop
mine() { git clone -q "$R2" "$1"; git -C "$1" checkout -q -b topic; printf 'one, mine\n' > "$1/src/app.py"; commit "$1" 2026-12-02T10:00:00Z "my work"; }
# A checkout that never fetched has no record at all.
mine "$S/c/never"
o="$(python3 "$C" base "$S/c/never" origin/main topic --since 2026-12-06T21:14:00Z)"; is "a checkout with no record of fetches, asked by time: exit" "$?" 0
has "a checkout with no record of fetches, asked by time: base starts at the fork and says why" "$o" "^since	[0-9a-f]{40}	where topic left origin/main: this checkout has no record of what origin/main held at 2026-12-06T21:14:00Z$"
o="$(python3 "$C" rules "$S/c/never" origin/main --since 2026-12-06T21:14:00Z 2>/dev/null)"; is "a checkout with no record of fetches, asked by time: rules cannot tell" "$?" 3
has "rules with no record: asks for a commit" "$(verdict "$o")" "^VERDICT: error \(this checkout has no record of what origin/main held at 2026-12-06T21:14:00Z: give --since a commit, the one the work left the base at, which .base. prints as .fork.\)$"
# The case this is for: a commit dated before the session went away, and pushed while it was away. This checkout
# fetched once before it went away, so its record says what it held then. Another one was only ever cloned.
mine "$S/c/away"; mine "$S/c/late"
printf 'e\n' > "$O2/src/early.py"; WHO="Someone Else" commit "$O2" 2026-12-03T10:00:00Z "early"; g -C "$O2" push -q origin main
GIT_COMMITTER_DATE=2026-12-04T00:00:00Z git -C "$S/c/away" fetch -q origin; WAS="$(git -C "$S/c/away" rev-parse origin/main)"
printf 'one, theirs\n' > "$O2/src/app.py"; printf 'rules, changed\n' > "$O2/CLAUDE.md"; WHO="Someone Else" commit "$O2" 2026-12-05T10:00:00Z "made before the gap, pushed during it"; g -C "$O2" push -q origin main
o="$(GIT_COMMITTER_DATE=2026-12-20T00:00:00Z python3 "$C" base "$S/c/away" origin/main topic --since 2026-12-06T21:14:00Z)"; is "a commit dated before the time and fetched after it: exit" "$?" 1
has "a commit dated before the time and fetched after it: the count starts at what the checkout held" "$o" "^since	$WAS	what this checkout's copy of origin/main held at 2026-12-06T21:14:00Z, by its record of fetches$"
is "a commit dated before the time and fetched after it: it counts, and it touches the branch's file" "$(verdict "$o")" "VERDICT: 1 commit(s) reached origin/main since then; 1 commit(s) that topic lacks touch files it changes"
o="$(python3 "$C" rules "$S/c/away" origin/main --since 2026-12-06T21:14:00Z)"; is "rules, a rule dated before the time and fetched after it: exit" "$?" 1
has "rules, a rule dated before the time and fetched after it: read it again" "$o" "^reread	CLAUDE.md$"
# A record that begins after the time cannot answer. What the copy held before its first entry may be far newer
# than the time, when older entries have expired or the clone was made later.
o="$(GIT_COMMITTER_DATE=2026-12-20T00:00:00Z python3 "$C" base "$S/c/late" origin/main topic --since 2026-12-06T21:14:00Z)"; is "a record that begins after the time: exit" "$?" 1
has "a record that begins after the time: base starts at the fork and says why" "$o" "^since	[0-9a-f]{40}	where topic left origin/main: this checkout has no record of what origin/main held at 2026-12-06T21:14:00Z$"
is "a record that begins after the time: base counts everything since the fork" "$(verdict "$o")" "VERDICT: 2 commit(s) reached origin/main since then; 1 commit(s) that topic lacks touch files it changes"
o="$(python3 "$C" rules "$S/c/late" origin/main --since 2026-12-06T21:14:00Z 2>/dev/null)"; is "a record that begins after the time: rules cannot tell, and never says the rules are as they were" "$?" 3
has "a record that begins after the time: rules asks for a commit" "$(verdict "$o")" "^VERDICT: error \(this checkout has no record of what origin/main held at 2026-12-06T21:14:00Z: give --since a commit, "
# A rule that landed after the branch forked and before the session was last active: the fork is what the checkout's files are as old as.
o="$(python3 "$C" rules "$S/c/away" origin/main --since 2026-12-21T00:00:00Z)"; is "rules since a time after the fetch: as they were, by that record" "$?" 0
FORK="$(python3 "$C" base "$S/c/away" origin/main topic | sed -n 's/^fork	\([0-9a-f]*\)	.*/\1/p')"
o="$(python3 "$C" rules "$S/c/away" origin/main --since "$FORK")"; is "rules since the fork that base prints: the rule the checkout's own files lack" "$?" 1
# A checkout that follows one branch only: its usual fetch leaves the base stale, and this one does not.
mine "$S/c/narrow"; git -C "$S/c/narrow" remote set-branches origin develop; HAD="$(git -C "$S/c/narrow" rev-parse origin/main)"
printf 'more\n' > "$O2/src/more.py"; WHO="Someone Else" commit "$O2" 2026-12-08T10:00:00Z "later"; g -C "$O2" push -q origin main; LATER="$(git -C "$O2" rev-parse HEAD)"
git -C "$S/c/narrow" fetch -q origin; is "a checkout that follows another branch: its own fetch leaves the base where it was" "$(git -C "$S/c/narrow" rev-parse origin/main)" "$HAD"
o="$(python3 "$C" base "$S/c/narrow" origin/main topic)"; has "a checkout that follows another branch: base fetches the base by name" "$o" "^base	origin/main	$LATER$"
git -C "$S/c/narrow" update-ref refs/remotes/origin/main "$HAD"
o="$(python3 "$C" rules "$S/c/narrow" origin/main --since "$WAS")"; has "a checkout that follows another branch: rules fetches the base by name" "$o" "^base	origin/main	$LATER$"
has "a checkout that follows another branch: rules reads the change" "$o" "^reread	CLAUDE.md$"
# A shallow checkout says that its counts stop where its history does.
git clone -q --depth 1 "file://$R2" "$S/c/shallow"; git -C "$S/c/shallow" checkout -q -b topic
o="$(python3 "$C" base "$S/c/shallow" origin/main topic)"; has "a shallow checkout: a note says its counts stop early" "$o" "^note	this checkout is shallow: counts and lists stop where its history does$"
o="$(python3 "$C" rules "$S/c/shallow" origin/main --since "$(git -C "$S/c/shallow" rev-parse origin/main)")"; has "a shallow checkout: rules says so too" "$o" "^note	this checkout is shallow: counts and lists stop where its history does$"
# A time so early that git would read its seconds as a count of moves is not asked of the record at all.
o="$(python3 "$C" base "$S/c/away" origin/main topic --since 1970-01-01T00:00:01Z)"; has "a time in 1970: base starts at the fork, and not at the move before last" "$o" "^since	$FORK	where topic left origin/main: this checkout has no record of what origin/main held at 1970-01-01T00:00:01Z$"

# A fetch that fails, or never ends, is "could not tell"
git clone -q "$R" "$S/cut"; git -C "$S/cut" checkout -q -b topic; git -C "$S/cut" remote set-url origin "$S/nowhere.git"
o="$(python3 "$C" base "$S/cut" origin/main topic 2>/dev/null)"; is "base, the fetch fails: exit" "$?" 3
has "base, the fetch fails: it says the copy may be stale" "$(verdict "$o")" "^VERDICT: error \(git fetch origin failed, so what this checkout knows of origin may be stale: "
o="$(python3 "$C" rules "$S/cut" origin/main --since "$START" 2>/dev/null)"; is "rules, the fetch fails: exit" "$?" 3
has "rules, the fetch fails: it says the copy may be stale" "$(verdict "$o")" "^VERDICT: error \(git fetch origin failed, so what this checkout knows of origin may be stale: "
REAL="$(command -v git)"; mkdir -p "$S/slow" "$S/slower"
printf '#!/bin/sh\ncase " $* " in *" fetch "*) exec sleep 30 ;; esac\nexec "%s" "$@"\n' "$REAL" > "$S/slow/git"
printf '#!/bin/sh\ncase " $* " in *" fetch "*) sleep 30 & echo $! > "%s"; wait ;; esac\nexec "%s" "$@"\n' "$S/slower/helper" "$REAL" > "$S/slower/git"
chmod +x "$S/slow/git" "$S/slower/git"
o="$(PATH="$S/slow:$PATH" python3 "$C" base "$W" origin/main topic --fetch-timeout 1 2>/dev/null)"; is "base, the fetch never ends: exit" "$?" 3
has "base, the fetch never ends: it says so" "$(verdict "$o")" "^VERDICT: error \(git fetch origin did not finish in 1 seconds, so what this checkout knows of origin may be stale "
o="$(PATH="$S/slower:$PATH" python3 "$C" rules "$W" origin/main --since "$MID" --fetch-timeout 1 2>/dev/null)"; is "rules, the fetch never ends and its helper keeps the pipe open: exit" "$?" 3
has "rules, the fetch never ends and its helper keeps the pipe open: it says so" "$(verdict "$o")" "did not finish in 1 seconds"
kill -0 "$(cat "$S/slower/helper")" 2>/dev/null; is "a fetch that is stopped takes the helper it started with it" "$?" 1
# A helper that left the fetch's process group outlives it and keeps the pipe open: the wait ends all the same.
mkdir -p "$S/apart"
printf '#!/bin/sh\ncase " $* " in *" fetch "*) python3 -c "import os, time; os.setsid(); time.sleep(90)" & echo $! > "%s"; sleep 90 ;; esac\nexec "%s" "$@"\n' "$S/apart/helper" "$REAL" > "$S/apart/git"
chmod +x "$S/apart/git"; began="$(date +%s)"
o="$(PATH="$S/apart:$PATH" python3 "$C" base "$W" origin/main topic --fetch-timeout 1 2>/dev/null)"; rc=$?; took=$(( $(date +%s) - began ))
is "base, a fetch whose helper left its process group: exit" "$rc" 3
has "base, a fetch whose helper left its process group: it says so" "$(verdict "$o")" "did not finish in 1 seconds"
is "base, a fetch whose helper left its process group: the wait ends long before the helper does (it took $took seconds)" "$([[ "$took" -lt 60 ]] && echo ended || echo waited)" ended
kill "$(cat "$S/apart/helper")" 2>/dev/null

# --- base and rules: a name the fetch moves, a PATH that names nothing, what the fetch may write, and an upstream with no copy here
mkdir "$S/d"; R3="$S/d/remote.git"; O3="$S/d/other"
git init -q --bare "$R3"; git -C "$R3" symbolic-ref HEAD refs/heads/main
git init -q "$O3"; git -C "$O3" symbolic-ref HEAD refs/heads/main; git -C "$O3" remote add origin "$R3"
mkdir -p "$O3/src"; printf 'one\n' > "$O3/src/app.py"; printf 'rules\n' > "$O3/CLAUDE.md"
commit "$O3" 2026-12-01T10:00:00Z "start"; g -C "$O3" push -q origin main
mine3() { git clone -q "$R3" "$1"; git -C "$1" checkout -q -b topic; printf 'one, mine\n' > "$1/src/app.py"; commit "$1" 2026-12-02T10:00:00Z "my work"; }
mine3 "$S/d/name"; mine3 "$S/d/id"; mine3 "$S/d/twice"; HAD3="$(git -C "$S/d/name" rev-parse origin/main)"
git -C "$S/d/twice" checkout -q -b second origin/main; printf 'two\n' > "$S/d/twice/second.txt"; commit "$S/d/twice" 2026-12-02T11:00:00Z "a second piece"; git -C "$S/d/twice" checkout -q topic
printf 'one, theirs\n' > "$O3/src/app.py"; printf 'rules, changed\n' > "$O3/CLAUDE.md"; WHO="Someone Else" commit "$O3" 2026-12-05T10:00:00Z "during the gap"
g -C "$O3" push -q origin main; NEW3="$(git -C "$O3" rev-parse HEAD)"
# --since by the name of a remote's branch is refused. Every fetch moves that name, this command's own included, so
# on the second run in a checkout it would name what the first run brought, and that run would say nothing moved.
for name in origin/main origin 'origin/main~0' refs/remotes/origin/main; do
  o="$(python3 "$C" rules "$S/d/name" origin/main --since "$name" 2>/dev/null)"; is "rules since $name, a remote's branch: exit" "$?" 3
  is "rules since $name, a remote's branch: a usage error that says why" "$(verdict "$o")" "VERDICT: error (usage: --since $name names a remote's branch, which every fetch moves, this command's own included: after one run it is what that run brought, and nothing has moved since that. Give the commit's id, or a time)"
done
git -C "$S/d/twice" branch -q --set-upstream-to=origin/main second
o="$(python3 "$C" base "$S/d/twice" origin/main topic --since 'second@{upstream}' 2>/dev/null)"; is "base since a branch's upstream, which is a remote's branch: exit" "$?" 3
has "base since a branch's upstream: a usage error" "$(verdict "$o")" "^VERDICT: error \(usage: --since second@\{upstream\} names a remote's branch"
git -C "$S/d/twice" branch -q --unset-upstream second
is "a --since that is refused fetches nothing" "$(git -C "$S/d/name" rev-parse origin/main) $(git -C "$S/d/twice" rev-parse origin/main)" "$HAD3 $HAD3"
# Two pieces of work in one checkout, and rules after them: each run counts from the id, whatever the runs before it fetched.
o="$(python3 "$C" base "$S/d/twice" origin/main topic --since "$HAD3")"; is "base since an id, the first run in a checkout: exit" "$?" 1
is "base since an id, the first run in a checkout: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) reached origin/main since then; 1 commit(s) that topic lacks touch files it changes"
o="$(python3 "$C" base "$S/d/twice" origin/main second --since "$HAD3")"; is "base since an id, a second run for another branch of the checkout: exit" "$?" 1
has "base since an id, a second run: it counts what the first run's fetch brought" "$o" "^moved	1	"
o="$(python3 "$C" rules "$S/d/twice" origin/main --since "$HAD3")"; is "rules since an id, after two runs of base: exit" "$?" 1
has "rules since an id, after two runs of base: the changed rule is to be read again" "$o" "^reread	CLAUDE.md$"
o="$(python3 "$C" base "$S/d/twice" origin/main second --since origin/main 2>/dev/null)"; is "base since the name, on a later run in the checkout: refused, and never nothing moved" "$?" 3
o="$(python3 "$C" base "$S/d/twice" origin/main second --since HEAD)"; has "base since a name no fetch moves: the commit it names, and the name" "$o" "^since	[0-9a-f]{40}	the commit given: HEAD$"
# A commit's id that this checkout does not have yet is the same commit once the fetch has brought it.
is "before the command runs, this checkout does not have the commit" "$(git -C "$S/d/id" cat-file -e "$NEW3" 2>/dev/null && echo has || echo lacks)" lacks
o="$(python3 "$C" rules "$S/d/id" origin/main --since "$NEW3")"; is "rules since an id that the fetch brings: exit" "$?" 0
has "rules since an id that the fetch brings: it is the commit given" "$o" "^since	$NEW3	the commit given$"
o="$(python3 "$C" rules "$S/d/id" origin/main --since deadbeefdeadbeef 2>/dev/null)"; is "rules since an id that no fetch brings: exit" "$?" 3
has "rules since an id that no fetch brings: a usage error" "$(verdict "$o")" "^VERDICT: error \(usage: --since takes a commit of this repository, or a time with a zone, or a date, and deadbeefdeadbeef is none of them\)$"
o="$(python3 "$C" base "$S/d/id" origin/main topic --since "${NEW3:0:12}")"; has "base since a short id: the commit given" "$o" "^since	$NEW3	the commit given$"
# A PATH given to rules is a file or folder of the repository. One that is in neither commit is said, and is never "as they were".
o="$(python3 "$C" rules "$S/d/name" origin/main --since "$HAD3" "$S/d/name/src")"; has "rules: a full path inside the checkout is taken from its top" "$o" "^reread	src/app.py$"
o="$(python3 "$C" rules "$S/d/name" origin/main --since "$HAD3" .)"
is "rules: the top of the repository as a PATH is all of it" "$(grep -E '^(reread|removed)' <<<"$o" | tr '\n\t' ' :')" "reread:CLAUDE.md reread:src/app.py "
o="$(python3 "$C" rules "$S/d/name" origin/main --since "$HAD3" Src/app.py)"; is "rules, a PATH in the wrong case and a rule that changed: exit" "$?" 1
has "rules, a PATH in the wrong case: a note says it is in neither commit, and what that can mean" "$o" "^note	Src/app.py is in neither commit, so nothing could be compared for it: it is written wrong \(a PATH is named from the top of the repository, in its own case\), or the base never held it \(a file the branch itself adds, or one that is not committed\)$"
for wrong in Src/app.py 'src/*.py' src/app.py:1 nowhere; do
  o="$(python3 "$C" rules "$S/d/name" origin/main --since "$NEW3" "$wrong" 2>/dev/null)"; is "rules, nothing differs and the PATH $wrong is in neither commit: exit" "$?" 3
  is "rules, nothing differs and the PATH $wrong is in neither commit: it could not tell" "$(verdict "$o")" "VERDICT: error (no instruction file that was read differs on origin/main, and 1 path(s) given are in neither commit: $wrong)"
done
for bad in "" "$S" "$S/d/name/../id/src" ../id; do
  o="$(python3 "$C" rules "$S/d/name" origin/main --since "$NEW3" "$bad" 2>/dev/null)"; is "rules, the PATH [$bad] is not one of this repository's: exit" "$?" 3
  has "rules, the PATH [$bad] is not one of this repository's: a usage error" "$(verdict "$o")" "^VERDICT: error \(usage: a PATH is a file or folder of this repository"
done
o="$(python3 "$C" rules "$S/d/name" origin/main --since "$NEW3" src/app.py ./src/ src/.)"; is "rules, a PATH that both commits hold and that did not change: exit" "$?" 0
o="$(python3 "$C" base "$S/d/name" origin/main main)"; hasnt "a branch that has the base's own name gets no note that it has no copy" "$o" "has no copy"
# The fetch writes this checkout's copies of the branches it names and nothing else, whatever the remote is set to fetch.
mine3 "$S/d/extra"; git -C "$S/d/extra" config --add remote.origin.fetch '+refs/heads/*:refs/backup/*'
o="$(python3 "$C" base "$S/d/extra" origin/main topic)"; is "a remote set to fetch into other refs as well: exit" "$?" 0
is "a remote set to fetch into other refs as well: the script's fetch writes none of them" "$(git -C "$S/d/extra" for-each-ref refs/backup | wc -l | tr -d ' ')" 0
g -C "$O3" push -q origin main:refs/heads/mirrored; git clone -q --mirror "$R3" "$S/d/mirror.git"
MINE3="$(g -C "$S/d/mirror.git" commit-tree -p mirrored -m "my local work" 'mirrored^{tree}')"; git -C "$S/d/mirror.git" update-ref refs/heads/mirrored "$MINE3"
o="$(python3 "$C" base "$S/d/mirror.git" origin/main mirrored 2>&1)"
is "a mirror, whose remote is set to fetch onto its local branches: the branch keeps its own commit" "$(git -C "$S/d/mirror.git" rev-parse mirrored)" "$MINE3"
has "a mirror: the remote's copy of the branch is compared all the same" "$o" "^pushed	origin/mirrored	0	commit\(s\) there that mirrored lacks$"
# An upstream that this checkout keeps no copy of: one of another name in a single-branch clone, and a pull request's ref at an
# address, which is how gh pr checkout sets up a fork's pull request.
git clone -q --single-branch "$R3" "$S/d/single"; git -C "$S/d/single" checkout -q -b solo; printf 'm\n' > "$S/d/single/m"; commit "$S/d/single" 2026-12-06T10:00:00Z "mine"
g -C "$S/d/single" push -q -u origin solo:theirs
is "a single-branch clone: git names no upstream for the branch" "$(git -C "$S/d/single" for-each-ref --format='%(upstream)' refs/heads/solo)" ""
solo() { python3 "$C" base "$S/d/single" origin/main solo; }
o="$(solo)"; is "an upstream with no copy here, level with the branch: exit" "$?" 0
has "an upstream with no copy here is fetched and compared" "$o" "^pushed	origin refs/heads/theirs	0	commit\(s\) there that solo lacks$"
hasnt "a branch with such an upstream gets no note that it has no copy" "$o" "has no copy"
git -C "$O3" fetch -q origin; git -C "$O3" checkout -q -b theirs origin/theirs; printf 'x\n' > "$O3/m"
WHO="Someone Else" commit "$O3" 2026-12-07T10:00:00Z "a push to your branch"; g -C "$O3" push -q origin theirs; git -C "$O3" checkout -q main
o="$(solo)"; is "someone pushed to an upstream with no copy here: exit" "$?" 1
has "someone pushed to an upstream with no copy here: the newest commit there" "$o" "^pushed	origin refs/heads/theirs	1	commit\(s\) there that solo lacks	newest	[0-9a-f]{12}	2026-12-07T10:00:00Z	Someone Else	a push to your branch$"
is "someone pushed to an upstream with no copy here: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on solo's upstream that solo lacks"
is "the ref the upstream was fetched into is gone again, and no branch of the remote's was added" "$(git -C "$S/d/single" for-each-ref refs/catch-up-check refs/remotes/origin/theirs | wc -l | tr -d ' ')" 0
g -C "$O3" push -q origin theirs:refs/pull/3/head
git -C "$S/d/single" config branch.solo.remote "$R3"; git -C "$S/d/single" config branch.solo.merge refs/pull/3/head
o="$(solo)"; is "a pull request's ref at an address: exit" "$?" 1
has "a pull request's ref at an address: fetched and compared" "$o" "^pushed	refs/pull/3/head at the address solo has as its remote	1	commit\(s\) there that solo lacks	newest	"
is "a pull request's ref at an address: the address, which may hold a password, is not printed" "$(grep -cF "$R3" <<<"$o")" 0
git -C "$S/d/single" config branch.solo.merge refs/pull/4/head
o="$(solo)"; is "an upstream that is gone from its remote: exit" "$?" 1
has "an upstream that is gone from its remote: a note" "$o" "^note	solo's upstream, refs/pull/4/head at the address solo has as its remote, is gone from its remote$"
is "an upstream that is gone from its remote: verdict" "$(verdict "$o")" "VERDICT: solo's upstream is gone from its remote"
git -C "$S/d/single" config branch.solo.merge solo
o="$(solo 2>/dev/null)"; is "an upstream setting that is no ref's full name: exit" "$?" 3
is "an upstream setting that is no ref's full name: says so" "$(verdict "$o")" "VERDICT: error (nothing was found to have moved, and solo's upstream, solo at the address solo has as its remote, could not be read (the upstream this checkout has set for the branch, solo, is not a ref's full name))"
git -C "$S/d/single" config branch.solo.remote origin; git -C "$S/d/single" config branch.solo.merge refs/heads/solo; g -C "$S/d/single" push -q origin solo
o="$(solo)"; is "an upstream of the branch's own name on the base's remote is fetched by name, and compared once" "$(grep '^pushed' <<<"$o" | cut -f1,2,3 | tr '\t\n' ' |')" "pushed origin/solo 0|"
# A branch pushed to another address than its remote is fetched from: absent where the fetch looks, it is looked for
# where the push went, and it is gone only when both places lack it.
git init -q --bare "$S/d/pushed.git"; mine3 "$S/d/two"; git -C "$S/d/two" config remote.origin.pushurl "$S/d/pushed.git"; g -C "$S/d/two" push -q origin topic
git -C "$S/d/two" rev-parse --verify --quiet refs/remotes/origin/topic >/dev/null; is "after a push to another address, this checkout records the branch as the remote's" "$?" 0
two() { python3 "$C" base "$S/d/two" origin/main topic; }
o="$(two)"; is "a copy that is where this checkout pushes and not where it fetches, level with the branch: exit" "$?" 0
has "a copy that is where this checkout pushes: it is read there" "$o" "^pushed	origin/topic at the address this checkout pushes to	0	commit\(s\) there that topic lacks$"
hasnt "a copy that is where this checkout pushes: nothing calls it deleted" "$o" "deleted"
is "a copy that is where this checkout pushes: the address, which may hold a password, is not printed" "$(grep -cF "$S/d/pushed.git" <<<"$o")" 0
git clone -q "$S/d/pushed.git" "$S/d/pusher" 2>/dev/null; git -C "$S/d/pusher" checkout -q topic; printf 'p\n' > "$S/d/pusher/p.txt"
WHO="Someone Else" commit "$S/d/pusher" 2026-12-09T10:00:00Z "a push to where you push"; g -C "$S/d/pusher" push -q origin topic
o="$(two)"; is "someone pushed to the address this checkout pushes to: exit" "$?" 1
is "someone pushed to the address this checkout pushes to: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/topic at the address this checkout pushes to that topic lacks"
is "the ref the copy was fetched into is gone again" "$(git -C "$S/d/two" for-each-ref refs/catch-up-check | wc -l | tr -d ' ')" 0
g -C "$S/d/pusher" push -q origin :topic
o="$(two)"; is "a copy that neither address has: exit" "$?" 1
is "a copy that neither address has: it is gone" "$(verdict "$o")" "VERDICT: origin/topic is gone from its remote"
git -C "$S/d/two" config remote.origin.pushurl "$S/d/no-such.git"
o="$(two 2>/dev/null)"; is "a copy missing where this checkout fetches, and an address it pushes to that cannot be read: it cannot tell" "$?" 3
has "an address it pushes to that cannot be read: a note says so" "$o" "^note	origin/topic is not at the address this checkout fetches from, and origin/topic at the address this checkout pushes to could not be read \(git fetch of refs/heads/topic from that address failed, "
hasnt "an address it pushes to that cannot be read: nothing calls it deleted" "$o" "deleted|is gone"
is "an address it pushes to that cannot be read: the address is not printed" "$(grep -cF "$S/d/no-such.git" <<<"$o")" 0
has "an address it pushes to that cannot be read: verdict" "$(verdict "$o")" "^VERDICT: error \(nothing was found to have moved, and origin/topic is not at the address this checkout fetches from, and origin/topic at the address this checkout pushes to could not be read "
# A copy of the branch on another remote: one this checkout knows, and one it has no record of and is set to push to.
git init -q --bare "$S/d/fork.git"; mine3 "$S/d/tri"; git -C "$S/d/tri" remote add fork "$S/d/fork.git"; g -C "$S/d/tri" push -q fork topic
git clone -q "$S/d/fork.git" "$S/d/forker" 2>/dev/null; git -C "$S/d/forker" checkout -q topic; printf 'f\n' > "$S/d/forker/f.txt"
WHO="Someone Else" commit "$S/d/forker" 2026-12-09T10:00:00Z "a push to the fork"; g -C "$S/d/forker" push -q origin topic
tri() { python3 "$C" base "$S/d/tri" origin/main topic; }
o="$(tri)"; is "someone pushed to the branch's copy on another remote: exit" "$?" 1
has "a copy on another remote that this checkout knows is fetched and compared" "$o" "^pushed	fork/topic	1	commit\(s\) there that topic lacks	newest	[0-9a-f]{12}	2026-12-09T10:00:00Z	Someone Else	a push to the fork$"
has "each remote is fetched for its own branches" "$o" "^fetched	fork	topic$"
git -C "$S/d/tri" update-ref -d refs/remotes/fork/topic
o="$(tri)"; hasnt "with no record of the copy and no push setting, the other remote is not asked" "$o" "^(fetched|pushed)	fork"
git -C "$S/d/tri" config branch.topic.pushRemote fork
is "with push.default not set, git names no place a push of the branch goes to" "$(git -C "$S/d/tri" for-each-ref --format='%(push)' refs/heads/topic)" ""
o="$(tri)"; has "a copy where the branch is set to be pushed is fetched and compared, with no record of it here" "$o" "^pushed	fork/topic	1	commit\(s\) there that topic lacks	newest	"
git -C "$S/d/tri" update-ref -d refs/remotes/fork/topic; git -C "$S/d/tri" config push.default current
is "with push.default current, git names the place itself" "$(git -C "$S/d/tri" for-each-ref --format='%(push)' refs/heads/topic)" "refs/remotes/fork/topic"
o="$(tri)"; has "the same when push.default is current" "$o" "^pushed	fork/topic	1	commit\(s\) there that topic lacks	newest	"
git -C "$S/d/tri" config --unset push.default
git -C "$S/d/tri" update-ref -d refs/remotes/fork/topic; git -C "$S/d/tri" config --unset branch.topic.pushRemote; git -C "$S/d/tri" config remote.pushDefault fork
o="$(tri)"; is "someone pushed to the remote every push goes to by default: exit" "$?" 1
has "a copy on the remote every push goes to by default is fetched and compared, with no record of it here" "$o" "^pushed	fork/topic	1	commit\(s\) there that topic lacks	newest	"
git -C "$S/d/tri" update-ref -d refs/remotes/fork/topic; git -C "$S/d/tri" config push.default nothing; git -C "$S/d/tri" remote set-branches fork main
o="$(tri)"; has "the same when push.default is nothing and the remote is set to fetch another branch only" "$o" "^pushed	fork/topic	1	commit\(s\) there that topic lacks	newest	"
git -C "$S/d/tri" update-ref -d refs/remotes/fork/topic; git -C "$S/d/tri" config --unset push.default; git -C "$S/d/tri" config --unset remote.pushDefault
git -C "$S/d/tri" config branch.topic.pushRemote "$S/d/fork.git"
o="$(tri)"; is "someone pushed to an address the branch is set to be pushed to: exit" "$?" 1
has "a copy at an address the branch is set to be pushed to is fetched and compared" "$o" "^pushed	refs/heads/topic at the address topic is set to be pushed to	1	commit\(s\) there that topic lacks	newest	"
is "a copy at an address the branch is set to be pushed to: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on the address topic is set to be pushed to that topic lacks"
is "a copy at an address: the address, which may hold a password, is not printed" "$(grep -cF "$S/d/fork.git" <<<"$o")" 0
is "a copy at an address: it is fetched into no ref that stays" "$(git -C "$S/d/tri" for-each-ref refs/catch-up-check refs/remotes/fork/topic | wc -l | tr -d ' ')" 0
git -C "$S/d/tri" config branch.topic.pushRemote "$S/d/no-such.git"
o="$(tri 2>/dev/null)"; is "an address the branch is set to be pushed to that cannot be read, and nothing else moved: it cannot tell" "$?" 3
has "an address the branch is set to be pushed to that cannot be read: a note" "$o" "^note	refs/heads/topic at the address topic is set to be pushed to could not be read \(git fetch of refs/heads/topic from that address failed, "
is "an address the branch is set to be pushed to that cannot be read: the address is not printed" "$(grep -cF "$S/d/no-such.git" <<<"$o")" 0
git -C "$S/d/tri" config --unset branch.topic.pushRemote
# A file in a new folder, not committed, that a commit on the base also adds
mkdir "$S/d/extra/fresh" "$O3/fresh"; printf 'mine\n' > "$S/d/extra/fresh/n.txt"; printf 'theirs\n' > "$O3/fresh/n.txt"
WHO="Someone Else" commit "$O3" 2026-12-08T10:00:00Z "adds the same new file"; g -C "$O3" push -q origin main
o="$(python3 "$C" base "$S/d/extra" origin/main topic)"
has "a file in a new folder that is not committed is counted by its own name, and the commit that adds it too is listed" "$o" "^touch	[0-9a-f]{12}	2026-12-08T10:00:00Z	Someone Else	adds the same new file	fresh/n.txt$"
# The base is rewritten, and it is the fetch of rules that finds that.
git -C "$O3" reset -q --hard "$HAD3"; printf 'again\n' > "$O3/CLAUDE.md"; WHO="Someone Else" commit "$O3" 2026-12-10T10:00:00Z "rewritten"; g -C "$O3" push -q --force origin main
o="$(python3 "$C" rules "$S/d/id" origin/main --since "$NEW3")"; is "rules, the base was rewritten: exit" "$?" 1
has "rules, the base was rewritten: a note says what this checkout had of it" "$o" "^note	origin/main was rewritten: this checkout had it at ${NEW3:0:12}, which it no longer holds$"
o="$(python3 "$C" 2>&1)"; has "the usage text names base" "$o" "catch-up-check.py base REPO BASE BRANCH"; has "the usage text names rules" "$o" "catch-up-check.py rules REPO BASE --since"
has "the usage text names pr" "$o" "catch-up-check.py pr OWNER/REPO NUMBER --since TIME"; has "the usage text names related" "$o" "catch-up-check.py related OWNER/REPO NUMBER --since TIME \[PATH\.\.\.\]"
o="$(tr -s ' \n' ' ' <<<"$o")"
has "the usage text lists the place a push goes to among what base fetches" "$o" "a branch named like BRANCH on the remote git would push it to \(branch\.BRANCH\.pushRemote, or else remote\.pushDefault, or else BRANCH's own remote, or else the one remote there is, or else origin, whatever push\.default is\), each branch that a push setting of that remote \(remote\.NAME\.push\) sends it to under another name"
has "the usage text says which forms of a push setting are read, and what one that cannot be read gives" "$o" "A push setting is read when it names BRANCH by its full name, by heads/BRANCH, or by its short name, by HEAD or @ when REPO has BRANCH checked out, or by a pattern with one \*\. A place it gives as heads/NAME is asked for as the branch NAME and as the branch heads/NAME: git pushes to the first when the remote holds it, and to the second when not\. One that names what to push of BRANCH in another way \(topic~1\) cannot be read: it is a .note., and exit 3 only when nothing else was found \(one for another branch is passed over\)"
has "the usage text says that an address a push goes to is read as it is written" "$o" "An address that a push goes to is read as it is written, and not as a url\.<base>\.insteadOf setting rewrites a fetch from it"
has "the usage text says that each address a remote is pushed to is read" "$o" "the copy at each address it is pushed to is read as well, since a push of someone else's lands there, and a copy is gone only when no address has it"
has "the usage text says that what a link leads to is compared" "$o" "A link among them is compared as the link it is, and what it leads to is compared as well, when a commit holds that"
has "the usage text says that where a link leads is worked out in the commits, and from nothing in the checkout" "$o" "Where a link leads is worked out in each of the two commits, through any folder on the way that is itself a link, and from nothing in the checkout: the script reads commits\."
has "the usage text says that a folder on a link's way that is a link is compared too" "$o" "Such a folder is compared as the link it is too: when BASE points it somewhere else, the file at the end reads differently though no file changed\."
has "the usage text says that a submodule left again by .. is stepped over" "$o" "A submodule on the way that a .\.\.. further on leaves again is stepped over, as the checkout steps over it: what the way holds between the two is taken as it is written, since nothing of the submodule is here to follow\."
has "the usage text says that a name only a checkout has is not followed, and what a link that goes on past one gets" "$o" "A name only a checkout has \(a folder, a file, or a link that is not committed, or a name the commit holds in another case\) is not followed: what stands there is not in git\. A link whose way goes on past such a name, with a .\.\.. somewhere after it, is a .note. that where it leads cannot be told from the commits and that it is not compared, and exit 3 when no file differs and no link leads elsewhere: it may lead to a file that changed\."
has "the usage text says that a PATH in neither commit is exit 3 only when no file differs and no link leads elsewhere" "$o" "A PATH that is in neither commit is a .note., and exit 3 when no file differs and no link leads elsewhere: a name written wrong would otherwise read as \"nothing changed\"\."
has "the usage text says which links get a note, and which of them are not compared" "$o" "A .note. names each link followed, and each link it passes through; each one that leads into a submodule, of which the commit it is at is compared and no file in it; and each one that in neither commit leads to a place that can be compared, because it points outside the repository, where nothing is on BASE to compare, leads to nothing the commit holds, or passes through more than 40 links\. Those are not compared, and the .note. says so\."
has "the usage text says that a link that leads elsewhere on the base gets a note of both places" "$o" "Where a link leads to another place on BASE than at the starting point, a .note. says both \(.on BASE, CLAUDE\.md leads to v2/rules\.md; at the starting point it leads to v1/rules\.md.\), so that the rules are read where BASE has them\."
has "the usage text says how a way that ends in a submodule, or outside the repository, is told from another, and that each link that leads elsewhere gets such a note" "$o" "A way that ends in a submodule is told from another by what it holds after the submodule, as it is written \(.leads into the submodule sub, to v2/rules\.md there.\), and one that leaves the repository by the way from the repository's top as it is written, or by the full path a link holds \(.leads outside the repository, to \.\./two/rules\.md.\): nothing of either place is in this repository to follow further\. Each link that leads elsewhere gets such a note, however many there are\."
has "the usage text says that rules exits 1 for a link that leads elsewhere though no compared file differs" "$o" "Exit 0 when they are as they were, 1 when a file differs, and 1 as well when a link among them leads elsewhere on BASE though no file that was compared differs \(as when BASE puts a file where a folder on its way stood\)\."
has "the usage text says that a remote's branch is refused as the starting point, and why" "$o" "A remote's branch \(origin/main\) is refused as the starting point: every fetch moves that name"

# --- rules: a PATH that is a link, one under a linked folder, a submodule, one the base removed, and one that only this checkout holds
mkdir "$S/l"; LR="$S/l/remote.git"; LO="$S/l/other"; LW="$S/l/work"
git init -q --bare "$LR"; git -C "$LR" symbolic-ref HEAD refs/heads/main
git init -q "$LO"; git -C "$LO" symbolic-ref HEAD refs/heads/main; git -C "$LO" remote add origin "$LR"
mkdir "$LO/docs" "$LO/shared"; printf 'v1\n' > "$LO/docs/v1.md"; printf 'v2\n' > "$LO/docs/v2.md"; printf 'old\n' > "$LO/docs/OLD.md"
ln -s docs/v1.md "$LO/RULES.md"; ln -s docs "$LO/linked"
git -C "$LO" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,shared
commit "$LO" 2026-12-01T10:00:00Z "start"; g -C "$LO" push -q origin main; L1="$(git -C "$LO" rev-parse HEAD)"
is "the remote holds a submodule, a link to a file, and a link to a folder" "$(git -C "$LO" ls-tree HEAD shared RULES.md linked | cut -c1-6 | tr '\n' ' ')" "120000 120000 160000 "
git clone -q "$LR" "$LW"; git -C "$LW" checkout -q -b topic; printf 'run\n' > "$LW/docs/RUNBOOK.md"; commit "$LW" 2026-12-02T10:00:00Z "my work"
printf 'local\n' > "$LW/CLAUDE.local.md"
ln -sfn docs/v2.md "$LO/RULES.md"; git -C "$LO" rm -q docs/OLD.md; WHO="Someone Else" commit "$LO" 2026-12-05T10:00:00Z "the rules moved"
g -C "$LO" push -q origin main; L2="$(git -C "$LO" rev-parse HEAD)"; ln -s "$S/l" "$S/l-link"
lrules() { python3 "$C" rules "$LW" origin/main "$@"; }
o="$(lrules --since "$L1" RULES.md)"; is "rules, a PATH that is a link the base points elsewhere, by its name: exit" "$?" 1
has "rules, a link by its name: the link is to be read again" "$o" "^reread	RULES.md$"
o="$(lrules --since "$L1" "$LW/RULES.md")"; is "rules, the same link by its full path: exit" "$?" 1
has "rules, a link by its full path: the link is compared as the link it is" "$o" "^reread	RULES.md$"
o="$(lrules --since "$L1" "$S/l-link/work/RULES.md")"; is "rules, a full path that reaches the checkout through a linked folder: exit" "$?" 1
has "rules, a full path that reaches the checkout through a linked folder: the part inside the checkout is the name" "$o" "^reread	RULES.md$"
o="$(lrules --since "$L2" "$LW/linked/v1.md" 2>/dev/null)"; is "rules, a full path under a folder that is a link inside the checkout: exit" "$?" 3
is "rules, a link inside the checkout is not followed: the name as written is in neither commit" "$(verdict "$o")" "VERDICT: error (no instruction file that was read differs on origin/main, and 1 path(s) given are in neither commit: linked/v1.md)"
o="$(lrules --since "$L2" shared)"; is "rules, a PATH that is a submodule and did not change: exit" "$?" 0
hasnt "rules, a PATH that is a submodule: both commits hold it" "$o" "in neither commit"
o="$(lrules --since "$L1" docs/OLD.md)"; is "rules, a PATH that the base removed: exit" "$?" 1
has "rules, a PATH that the base removed: it is said" "$o" "^removed	docs/OLD.md$"
hasnt "rules, a PATH that the base removed: the commit counted from holds it, so no note says it is in neither" "$o" "in neither commit"
for own in docs/RUNBOOK.md CLAUDE.local.md; do
  o="$(lrules --since "$L2" "$own" 2>/dev/null)"; is "rules, the PATH $own, which only this checkout holds: exit" "$?" 3
  has "rules, the PATH $own, which only this checkout holds: the note names that cause" "$o" "^note	$own is in neither commit, so nothing could be compared for it: it is written wrong \(a PATH is named from the top of the repository, in its own case\), or the base never held it \(a file the branch itself adds, or one that is not committed\)$"
done

# --- base: an upstream kept under another name, two runs at once, and a source that cannot be read beside a base that moved
mkdir "$S/m" "$S/m/bin"; MR="$S/m/remote.git"; MO="$S/m/other"
git init -q --bare "$MR"; git -C "$MR" symbolic-ref HEAD refs/heads/main
git init -q "$MO"; git -C "$MO" symbolic-ref HEAD refs/heads/main; git -C "$MO" remote add origin "$MR"
printf 'one\n' > "$MO/a.txt"; commit "$MO" 2026-12-01T10:00:00Z "start"; g -C "$MO" push -q origin main
mine4() { git clone -q "$MR" "$1"; git -C "$1" checkout -q -b "${2:-topic}"; printf 'mine\n' > "$1/${3:-m.txt}"; commit "$1" 2026-12-02T10:00:00Z "my work"; }
still() { echo "VERDICT: nothing reached origin/main since then, no commit that $1 lacks touches its files, and no copy of it on a remote is ahead"; }
# A fetch setting keeps the upstream under a name of its own, outside the remote's branches or among them. It is asked
# for on the remote by the name the branch is set to merge, and never as a branch that the remote does not have.
mine4 "$S/m/pull"; mine4 "$S/m/pr"; g -C "$S/m/pull" push -q origin topic:refs/pull/3/head
git -C "$S/m/pull" config --add remote.origin.fetch '+refs/pull/*/head:refs/pull/origin/*'
git -C "$S/m/pr" config --add remote.origin.fetch '+refs/pull/*/head:refs/remotes/origin/pr/*'
for kept in pull pr; do git -C "$S/m/$kept" config branch.topic.remote origin; git -C "$S/m/$kept" config branch.topic.merge refs/pull/3/head; done
is "an upstream kept outside the remote's branches: git names it there" "$(git -C "$S/m/pull" for-each-ref --format='%(upstream)' refs/heads/topic)" "refs/pull/origin/3"
is "an upstream kept among the remote's branches under another name: git names it there" "$(git -C "$S/m/pr" for-each-ref --format='%(upstream)' refs/heads/topic)" "refs/remotes/origin/pr/3"
for kept in pull pr; do
  o="$(python3 "$C" base "$S/m/$kept" origin/main topic)"; is "an upstream kept under another name ($kept), level with the branch: exit" "$?" 0
  has "an upstream kept under another name ($kept): it is fetched by the name it has on the remote" "$o" "^pushed	origin refs/pull/3/head	0	commit\(s\) there that topic lacks$"
  hasnt "an upstream kept under another name ($kept): nothing calls it gone, or says the branch has no copy" "$o" "is gone|has no copy"
done
git -C "$MO" fetch -q origin refs/pull/3/head; git -C "$MO" checkout -q --detach FETCH_HEAD; printf 'x\n' > "$MO/x.txt"
WHO="Someone Else" commit "$MO" 2026-12-07T10:00:00Z "a push to the pull request"; g -C "$MO" push -q origin HEAD:refs/pull/3/head; git -C "$MO" checkout -q main
for kept in pull pr; do
  o="$(python3 "$C" base "$S/m/$kept" origin/main topic)"; is "someone pushed to an upstream kept under another name ($kept): exit" "$?" 1
  is "someone pushed to an upstream kept under another name ($kept): verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on topic's upstream that topic lacks"
done
# A mirror keeps the remote's branches as its own local ones, so the upstream that git names is a local branch.
git -C "$MO" checkout -q -b theirs main; printf 't\n' > "$MO/t.txt"; WHO="Someone Else" commit "$MO" 2026-12-07T11:00:00Z "a push to theirs"
g -C "$MO" push -q origin main:refs/heads/theirs; git clone -q --mirror "$MR" "$S/m/mirror.git"; g -C "$MO" push -q origin theirs; git -C "$MO" checkout -q main
git -C "$S/m/mirror.git" update-ref refs/heads/topic "$(g -C "$S/m/mirror.git" commit-tree -p main -m "my local work" 'main^{tree}')"
git -C "$S/m/mirror.git" config branch.topic.remote origin; git -C "$S/m/mirror.git" config branch.topic.merge refs/heads/theirs
o="$(python3 "$C" base "$S/m/mirror.git" origin/main topic 2>&1)"; is "a mirror whose branch follows one of another name, which someone pushed to: exit" "$?" 1
is "a mirror whose branch follows one of another name: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on topic's upstream that topic lacks"
# Two runs at once in one repository, each for a branch whose upstream has no copy here: neither reads what the other
# fetched. The stand-in for git lets a whole run for the branch one go by between the other run's fetch and its reading.
mine4 "$S/m/both" one; git -C "$S/m/both" branch -q two one; g -C "$S/m/both" push -q origin one:refs/pull/1/head two:refs/pull/2/head
for n in one:1 two:2; do git -C "$S/m/both" config "branch.${n%:*}.remote" origin; git -C "$S/m/both" config "branch.${n%:*}.merge" "refs/pull/${n#*:}/head"; done
git -C "$MO" fetch -q origin refs/pull/2/head; git -C "$MO" checkout -q --detach FETCH_HEAD; printf 'y\n' > "$MO/y.txt"
WHO="Someone Else" commit "$MO" 2026-12-07T12:00:00Z "a push to the second"; g -C "$MO" push -q origin HEAD:refs/pull/2/head; git -C "$MO" checkout -q main
cat > "$S/m/bin/git" <<'SHEOF'
#!/bin/sh
"$REAL_GIT" "$@"; code=$?
case " $* " in *" fetch "*refs/pull/2/head*) PATH="$REAL_PATH" python3 "$CHECK" base "$BESIDE" origin/main one > "$BESIDE.out" 2>&1; echo "exit $?" >> "$BESIDE.out" ;; esac
exit "$code"
SHEOF
chmod +x "$S/m/bin/git"
real_git="$(command -v git)"; real_path="$PATH"
o="$(REAL_GIT="$real_git" REAL_PATH="$real_path" CHECK="$C" BESIDE="$S/m/both" PATH="$S/m/bin:$real_path" python3 "$C" base "$S/m/both" origin/main two)"
is "two runs at once, the one whose upstream someone pushed to: exit" "$?" 1
is "two runs at once: it reads its own upstream, whatever the other fetched in between" "$(verdict "$o")" "VERDICT: 1 commit(s) on two's upstream that two lacks"
is "two runs at once: the other went by in between, and read its own" "$(tail -n 2 "$S/m/both.out" | tr '\n' '|')" "$(still one)|exit 0|"
is "two runs at once: neither leaves a ref of its own" "$(git -C "$S/m/both" for-each-ref refs/catch-up-check | wc -l | tr -d ' ')" 0
# A run that was stopped leaves the ref it fetched into. The next run of base deletes it, and leaves the ref of a run that is still going, and
# every ref there that is not named as a run names its own (a process number, a dash, and eight hex digits): no run of this script made those.
ended="$(bash -c 'echo $$')"
for left in keepme "$ended-0a0a0a0" "$ended-0a0a0a0a" "$$-0b0b0b0b"; do git -C "$S/m/both" update-ref "refs/catch-up-check/$left" one; done
python3 "$C" base "$S/m/both" origin/main one >/dev/null
is "a ref that a stopped run left is deleted, and the ref of a run that is still going and the refs no run made are not" "$(git -C "$S/m/both" for-each-ref --format='%(refname)' refs/catch-up-check | sort | tr '\n' ' ')" "$(printf 'refs/catch-up-check/%s\n' keepme "$ended-0a0a0a0" "$$-0b0b0b0b" | sort | tr '\n' ' ')"
for left in keepme "$ended-0a0a0a0" "$$-0b0b0b0b"; do git -C "$S/m/both" update-ref -d "refs/catch-up-check/$left"; done
# A copy of the branch that cannot be read, and nothing else moved: it cannot tell. Once the base moves, that is what it says.
mine4 "$S/m/gone"; git -C "$S/m/gone" config branch.topic.remote "$S/m/deleted-fork.git"; git -C "$S/m/gone" config branch.topic.merge refs/heads/topic
mine4 "$S/m/far"; git -C "$S/m/far" remote add fork "$S/m/nowhere.git"; git -C "$S/m/far" config branch.topic.pushRemote fork; git -C "$S/m/far" config push.default current
mine4 "$S/m/narrow" topic n.txt; git -C "$S/m/narrow" config branch.topic.remote origin; git -C "$S/m/narrow" config branch.topic.merge refs/heads/main; git -C "$S/m/narrow" remote set-branches origin develop
o="$(python3 "$C" base "$S/m/gone" origin/main topic 2>/dev/null)"; is "an upstream at an address that is gone, and nothing else moved: it cannot tell" "$?" 3
has "an upstream at an address that is gone, and nothing else moved: verdict" "$(verdict "$o")" "^VERDICT: error \(nothing was found to have moved, and topic's upstream, refs/heads/topic at the address topic has as its remote, could not be read \(git fetch of refs/heads/topic from that address failed, "
o="$(python3 "$C" base "$S/m/far" origin/main topic 2>/dev/null)"; is "a remote the branch is set to be pushed to that cannot be reached, and nothing else moved: it cannot tell" "$?" 3
has "a remote the branch is set to be pushed to that cannot be reached, and nothing else moved: verdict" "$(verdict "$o")" "^VERDICT: error \(nothing was found to have moved, and fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork failed, "
printf 'theirs\n' > "$MO/m.txt"; WHO="Someone Else" commit "$MO" 2026-12-08T10:00:00Z "during the gap"; g -C "$MO" push -q origin main; MTIP="$(git -C "$MO" rev-parse HEAD)"
o="$(python3 "$C" base "$S/m/gone" origin/main topic 2>&1)"; is "the base moved, and the upstream is at an address that is gone: exit" "$?" 1
is "the base moved, and the upstream is at an address that is gone: what the base shows is the verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) reached origin/main since then; 1 commit(s) that topic lacks touch files it changes"
has "the base moved, and the upstream is at an address that is gone: a note says what could not be read" "$o" "^note	topic's upstream, refs/heads/topic at the address topic has as its remote, could not be read \(git fetch of refs/heads/topic from that address failed, so what was pushed there could not be read: "
is "the base moved, and the upstream is at an address that is gone: the address, which may hold a password, is not printed" "$(grep -cF "$S/m/deleted-fork.git" <<<"$o")" 0
o="$(python3 "$C" base "$S/m/far" origin/main topic 2>&1)"; is "the base moved, and the remote the branch is set to be pushed to cannot be reached: exit" "$?" 1
is "the base moved, and the remote the branch is set to be pushed to cannot be reached: what the base shows is the verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) reached origin/main since then; 1 commit(s) that topic lacks touch files it changes"
has "the base moved, and the remote the branch is set to be pushed to cannot be reached: a note says what is not compared" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork failed, so what this checkout knows of fork may be stale: "
# A branch that follows the base itself, in a checkout set to fetch another branch only: the base is no copy of the branch.
o="$(python3 "$C" base "$S/m/narrow" origin/main topic --since "$MTIP")"; is "a branch whose upstream is the base, which this checkout keeps no copy of by its settings: exit" "$?" 0
is "a branch whose upstream is the base: the base is not read as someone's push to the branch" "$(verdict "$o")" "$(still topic); topic is 1 commit(s) behind origin/main"
# One repository under two spellings of its address, as with a push over ssh and a fetch over https: a branch deleted there is gone.
mine4 "$S/m/spelled"; g -C "$S/m/spelled" push -q origin topic; g -C "$MO" push -q origin :topic
git -C "$S/m/spelled" config "url.file://$S/m/.pushInsteadOf" "$S/m/"
is "a remote pushed to under another spelling of its address: git gives two addresses" "$(git -C "$S/m/spelled" remote get-url origin) $(git -C "$S/m/spelled" remote get-url --push origin)" "$MR file://$MR"
o="$(python3 "$C" base "$S/m/spelled" origin/main topic)"; is "a branch deleted from a remote that is pushed to under another spelling of its address: exit" "$?" 1
is "a branch deleted from a remote that is pushed to under another spelling of its address: it is gone" "$(verdict "$o")" "VERDICT: origin/topic is gone from its remote"

# --- SKILL.md's commands for a copy of the base, run as it writes them
mkdir "$S/k" "$S/k/scratch"; KR="$S/k/remote.git"; KO="$S/k/other"; KW="$S/k/work"
git init -q --bare "$KR"; git -C "$KR" symbolic-ref HEAD refs/heads/main
git init -q "$KO"; git -C "$KO" symbolic-ref HEAD refs/heads/main; git -C "$KO" remote add origin "$KR"
mkdir "$KO/tests"; printf 'one\n' > "$KO/a.txt"; printf 't1\n' > "$KO/tests/t.sh"; printf 'tests export-ignore\n' > "$KO/.gitattributes"
commit "$KO" 2026-12-01T10:00:00Z "start"; g -C "$KO" push -q origin main
git clone -q "$KR" "$KW"; git -C "$KW" checkout -q -b topic; printf 'mine\n' > "$KW/a.txt"; printf 'new\n' > "$KW/untracked.txt"
git clone -q --depth 1 "file://$KR" "$S/k/shallow"; git -C "$S/k/shallow" checkout -q -b topic
printf 'two\n' > "$KO/a.txt"; printf 't2\n' > "$KO/tests/t.sh"; commit "$KO" 2026-12-09T10:00:00Z "moved"; g -C "$KO" push -q origin main
o="$(python3 "$C" base "$KW" origin/main topic)"; tip="$(awk -F'\t' '$1 == "base" {print $3}' <<<"$o")"
is "base prints the commit its fetch brought the base to" "$tip" "$(git -C "$KO" rev-parse HEAD)"
state() { git -C "$KW" status --porcelain; git -C "$KW" rev-parse HEAD; git -C "$KW" for-each-ref; git -C "$KW" worktree list | wc -l; }
before="$(state)"
recipe="$(awk '/^   ```bash$/ {on = 1; next} /^   ```$/ {on = 0} on' "$ROOT/skills/catch-up/SKILL.md")"
has "SKILL.md gives commands that copy the base into a scratch folder" "$(tr '\n' ' ' <<<"$recipe")" "git init .*<scratch>/base .*fetch .*<repo> <base commit> .*checkout .*--detach FETCH_HEAD"
# shellcheck disable=SC2016  # the names are for the shell that runs the commands
recipe="$(sed -e 's|<repo>|"$KW"|g' -e 's|<scratch>|"$KS"|g' -e 's|<base commit>|"$tip"|g' <<<"$recipe")"
KW="$KW" KS="$S/k/scratch" tip="$tip" bash -c "$recipe" >/dev/null 2>&1; is "SKILL.md's commands for a copy of the base: exit" "$?" 0
is "the copy holds the base's files as they are now, the ones git archive leaves out too" "$(cat "$S/k/scratch/base/a.txt" "$S/k/scratch/base/tests/t.sh" 2>&1 | tr '\n' ' ')" "two t2 "
is "the copy holds that one commit, and none of the history behind it" "$(git -C "$S/k/scratch/base" rev-list --count HEAD)" 1
is "the checkout, its branches, and its worktrees are as they were" "$(state)" "$before"
# In a shallow checkout a local clone does not copy the commit the fetch brought: the commands ask for it by its id.
python3 "$C" base "$S/k/shallow" origin/main topic >/dev/null
KW="$S/k/shallow" KS="$S/k/scratch-shallow" tip="$tip" bash -c "$recipe" >/dev/null 2>&1; is "SKILL.md's commands for a copy of the base, in a shallow checkout: exit" "$?" 0
is "the copy made from a shallow checkout holds the base's files as they are now" "$(cat "$S/k/scratch-shallow/base/a.txt" "$S/k/scratch-shallow/base/tests/t.sh" 2>&1 | tr '\n' ' ')" "two t2 "
mkdir "$S/k/arch"; git -C "$KW" archive origin/main | tar -x -C "$S/k/arch"
is "git archive, which the copy is not made with, leaves out what the repository marks export-ignore" "$([[ -e "$S/k/arch/a.txt" && ! -e "$S/k/arch/tests" ]] && echo yes || echo no)" yes

# --- pr and related: gh is a stub that prints what a file under $GH_CANNED holds for the call, and writes the call down
mkdir -p "$S/gh/bin" "$S/gh/none" "$S/gh/slow" "$S/gh/canned" "$S/gh/null" "$S/gh/loop" "$S/gh/cut" "$S/gh/quiet" "$S/gh/notime" "$S/gh/nullnode" "$S/gh/badsearch" "$S/gh/badfiles" "$S/gh/badmerged"
mkdir -p "$S/gh/somefiles" "$S/gh/somemerged" "$S/gh/pagetwo" "$S/gh/somefilesquiet" "$S/gh/pagetwoquiet"
export GH_CANNED="$S/gh/canned"
cat > "$S/gh/bin/gh" <<'SHEOF'
#!/bin/sh
[ "$1" = api ] || { echo "gh stub: only api is canned" >&2; exit 2; }
shift; path=""; query=""; number=""; cursor=""; paged=""
while [ $# -gt 0 ]; do
  case "$1" in
    --jq) shift ;;
    -f|-F) case "$2" in query=*) query="$2" ;; n=*) number="${2#n=}" ;; c=*) cursor=" ${2#c=}" ;; q=*) printf 'search\t%s\n' "${2#q=}" >> "$GH_CANNED/asked" ;; esac; shift ;;
    --paginate) paged=yes ;;
    -*) ;;
    *) [ -n "$path" ] || path="$1" ;;
  esac
  shift
done
name="$path"
if [ "$path" = graphql ]; then
  case "$query" in *issueOrPullRequest*) name="graphql related $number" ;; *"search("*) name="graphql search$cursor" ;; *) name="graphql unknown" ;; esac
fi
printf 'api\t%s\n' "$name" >> "$GH_CANNED/asked"
[ -z "$paged" ] || printf 'every page of\t%s\n' "$name" >> "$GH_CANNED/asked"
file="$GH_CANNED/$(printf %s "$name" | tr -c 'A-Za-z0-9' '_')"
[ -f "$file.partial" ] && cat "$file.partial"   # what gh had printed of a list when a later page of it failed
[ -f "$file.fails" ] && { cat "$file.fails" >&2; exit 1; }
[ -f "$file" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
cat "$file"
SHEOF
printf '#!/bin/sh\nexec sleep 30\n' > "$S/gh/slow/gh"; chmod +x "$S/gh/bin/gh" "$S/gh/slow/gh"
python3 - "$S/gh" <<'PYEOF'
import json, os, re, sys
home = sys.argv[1]
def put(name, answer, lines=False, fails=False, raw=False, folder="canned", partial=False):
    path = os.path.join(home, folder, re.sub(r"[^A-Za-z0-9]", "_", name) + (".fails" if fails else ".partial" if partial else ""))
    with open(path, "w") as f:
        f.write(answer if fails or raw else "".join(json.dumps(row) + "\n" for row in answer) if lines else json.dumps(answer))
def some(name, rows, then="", folder="canned"):
    """A list of which gh prints the first page, and then fails on the next: THEN is what else it had printed by then."""
    put(name, "".join(json.dumps(row) + "\n" for row in rows) + then, raw=True, partial=True, folder=folder)
    put(name, "gh: Bad Gateway (HTTP 502)\n", fails=True, folder=folder)
A, B = "a" * 40, "b" * 40
KIT = {"login": "kit"}
# 7: an open draft pull request from a fork, with pushes, a busy timeline, and comments on its diff
put("repos/o/r/issues/7", {"title": "Fix the\tthing\nsecond line", "state": "open", "pull_request": {}, "updated_at": "2026-12-20T10:00:00Z"})
put("repos/o/r/pulls/7", {"merged": False, "draft": True, "head": {"sha": A, "ref": "feat/x#1", "repo": {"full_name": "fork/r"}}})
put("repos/fork/r/activity?ref=refs%2Fheads%2Ffeat%2Fx%231&per_page=100", [
    {"activity_type": "force_push", "timestamp": "2026-12-20T10:00:00Z", "actor": {"login": "mallory"}, "before": B, "after": A},
    {"activity_type": "push", "timestamp": "2026-12-11T09:00:00Z", "actor": KIT, "before": "c" * 40, "after": B},
    {"activity_type": "push", "timestamp": "2026-12-10T00:00:00Z", "actor": {"login": "edge"}, "before": "d" * 40, "after": "c" * 40},
    {"activity_type": "push", "timestamp": "2026-12-01T09:00:00Z", "actor": {"login": "me"}, "before": "e" * 40, "after": "d" * 40}])
put("repos/o/r/issues/7/timeline?per_page=100", [
    {"event": "commented", "created_at": "2026-12-05T00:00:00Z", "actor": {"login": "me"}, "body": "before the gap"},
    {"event": "commented", "created_at": "2026-12-05T01:00:00Z", "updated_at": "2026-12-13T05:00:00Z", "actor": {"login": "me"}, "body": "reworded since"},
    {"event": "commented", "created_at": "2026-12-10T00:00:00Z", "actor": {"login": "edge"}, "body": "at the time itself"},
    {"event": "commented", "created_at": "2026-12-12T08:00:00Z", "updated_at": "2026-12-12T08:00:00Z", "actor": KIT, "body": "Stop: we no longer want this.\nSee the thread."},
    {"event": "reviewed", "submitted_at": "2026-12-12T09:00:00Z", "user": {"login": "rev"}, "state": "CHANGES_REQUESTED", "body": ""},
    {"event": "reviewed", "submitted_at": "2026-12-12T09:30:00Z", "user": {"login": "rev"}, "state": "commented", "commit_id": B, "body": "see inline"},
    {"event": "labeled", "created_at": "2026-12-12T10:00:00Z", "actor": KIT, "label": {"name": "blocked"}},
    {"event": "review_requested", "created_at": "2026-12-12T11:00:00Z", "actor": KIT, "requested_reviewer": {"login": "rev2"}},
    {"event": "review_requested", "created_at": "2026-12-12T11:30:00Z", "actor": KIT, "requested_team": {"name": "core"}},
    {"event": "renamed", "created_at": "2026-12-12T12:00:00Z", "actor": KIT, "rename": {"from": "Fix the thing", "to": "Fix the other thing"}},
    {"event": "subscribed", "created_at": "2026-12-12T12:30:00Z", "actor": {"login": "lurker"}},
    {"event": "assigned", "created_at": "2026-12-12T13:00:00Z", "actor": KIT, "assignee": {"login": "dev"}},
    {"event": "committed", "sha": B, "author": {"name": "Ann Other", "date": "2026-12-11T08:59:00Z"}, "committer": {"date": "2026-12-11T08:59:30Z"}, "message": "rework the fix\n\nbody"},
    {"event": "cross-referenced", "created_at": "2026-12-13T00:00:00Z", "actor": {"login": "eve"},
     "source": {"type": "issue", "issue": {"number": 12, "title": "Fix it another way", "state": "open", "pull_request": {}, "repository": {"full_name": "o/r"}}}},
    {"event": "closed", "created_at": "2026-12-14T00:00:00Z", "actor": KIT, "state_reason": "not_planned", "commit_id": None},
    {"event": "something_new", "created_at": "2026-12-15T00:00:00Z", "actor": None},
    {"event": {"odd": 1}, "created_at": "2026-12-15T01:00:00Z"},
    {"event": "pinned"}], lines=True)
put("repos/o/r/pulls/7/comments?per_page=100", [
    {"created_at": "2026-12-03T00:00:00Z", "updated_at": "2026-12-03T00:00:00Z", "user": {"login": "rev"}, "path": "src/a.py", "line": 4, "body": "an old remark"},
    {"created_at": "2026-12-04T00:00:00Z", "updated_at": "2026-12-16T07:00:00Z", "user": {"login": "me"}, "path": "docs/b.md", "line": None, "original_line": 3, "body": "reworded"},
    {"created_at": "2026-12-15T06:00:00Z", "updated_at": "2026-12-15T06:00:00Z", "user": {"login": "rev"}, "path": "src/a.py", "line": 12, "in_reply_to_id": 5,
     "body": "Stop, we decided against this.\nmore"},
    {"user": {"login": "rev"}, "path": "src/a.py", "body": "no time"}], lines=True)
# 8: merged before the gap, its fork deleted, nothing since
put("repos/o/r/issues/8", {"title": "Old work", "state": "closed", "pull_request": {}, "closed_at": "2026-12-02T00:00:00Z", "updated_at": "2026-12-02T00:00:00Z"})
put("repos/o/r/pulls/8", {"merged": True, "merged_at": "2026-12-02T00:00:00Z", "merged_by": {"login": "merger"}, "merge_commit_sha": "e" * 40,
                          "head": {"sha": B, "ref": "old", "repo": None}})
put("repos/o/r/issues/8/timeline?per_page=100", [{"event": "merged", "created_at": "2026-12-02T00:00:00Z", "actor": {"login": "merger"}}], lines=True)
# 9: an issue closed as not planned during the gap
put("repos/o/r/issues/9", {"title": "A bug", "state": "closed", "state_reason": "not_planned", "closed_at": "2026-12-16T00:00:00Z", "closed_by": {"login": "closer"},
                           "updated_at": "2026-12-16T00:00:00Z"})
put("repos/o/r/issues/9/timeline?per_page=100", [{"event": "closed", "created_at": "2026-12-16T00:00:00Z", "actor": {"login": "closer"}, "state_reason": "not_planned"}], lines=True)
# 10: a host with no list of pushes; 11: more pushes than one page, all since; 16: pushes, one of which has no time
for n in (10, 11, 16):
    put(f"repos/o/r/issues/{n}", {"title": "Work", "state": "open", "pull_request": {}, "updated_at": "2026-12-05T00:00:00Z"})
    put(f"repos/o/r/pulls/{n}", {"merged": False, "draft": False, "head": {"sha": A, "ref": f"b{n}", "repo": {"full_name": "o/r"}}})
    put(f"repos/o/r/issues/{n}/timeline?per_page=100", [], lines=True)
for n in (8, 10, 11, 16):
    put(f"repos/o/r/pulls/{n}/comments?per_page=100", [], lines=True)
put("repos/o/r/activity?ref=refs%2Fheads%2Fb10&per_page=100", "gh: Not Found (HTTP 404)\n", fails=True)
put("repos/o/r/activity?ref=refs%2Fheads%2Fb11&per_page=100",
    [{"activity_type": "push", "timestamp": f"2026-12-20T10:{n // 60:02d}:{n % 60:02d}Z", "actor": {"login": "bot"}, "before": B, "after": A} for n in range(100, 0, -1)])
put("repos/o/r/activity?ref=refs%2Fheads%2Fb16&per_page=100", [{"activity_type": "push", "timestamp": "2026-12-20T10:00:00Z"}, {"activity_type": "push"}])
# 14: a timeline that is not JSON; 15: one that holds something that is no entry; 17: nothing listed, and updated since;
# 18: only an entry with no time; 19: an answer that is no object; 21: a name that ASCII cannot print
for n in (14, 15, 18, 21):
    put(f"repos/o/r/issues/{n}", {"title": "Odd", "state": "open", "updated_at": "2026-12-05T00:00:00Z"})
put("repos/o/r/issues/14/timeline?per_page=100", "<html>502</html>\n", raw=True)
put("repos/o/r/issues/15/timeline?per_page=100", [{"event": "commented", "created_at": "2026-12-12T08:00:00Z"}, "not an entry"], lines=True)
put("repos/o/r/issues/17", {"title": "Reworded", "state": "open", "updated_at": "2026-12-20T00:00:00Z"})
put("repos/o/r/issues/17/timeline?per_page=100", [], lines=True)
put("repos/o/r/issues/18/timeline?per_page=100", [{"event": "pinned"}], lines=True)
put("repos/o/r/issues/19", [])
# 38: a timeline that holds only something that is no entry; 44: an issue whose timeline cannot be read
put("repos/o/r/issues/38", {"title": "Odd", "state": "open", "updated_at": "2026-12-05T00:00:00Z"})
put("repos/o/r/issues/38/timeline?per_page=100", ["not an entry"], lines=True)
put("repos/o/r/issues/44", {"title": "Unread", "state": "open", "updated_at": "2026-12-05T00:00:00Z"})
put("repos/o/r/issues/44/timeline?per_page=100", "gh: Bad Gateway (HTTP 502)\n", fails=True)
# 39 and 43: pull requests with a force push since, and then a list that cannot be read: the timeline, and the comments on the diff
for n in (39, 43):
    put(f"repos/o/r/issues/{n}", {"title": "Pushed to", "state": "open", "pull_request": {}, "updated_at": "2026-12-20T10:00:00Z"})
    put(f"repos/o/r/pulls/{n}", {"merged": False, "draft": False, "head": {"sha": A, "ref": f"b{n}", "repo": {"full_name": "o/r"}}})
    put(f"repos/o/r/activity?ref=refs%2Fheads%2Fb{n}&per_page=100",
        [{"activity_type": "force_push", "timestamp": "2026-12-20T10:00:00Z", "actor": {"login": "mallory"}, "before": B, "after": A}])
put("repos/o/r/issues/39/timeline?per_page=100", "gh: Bad Gateway (HTTP 502)\n", fails=True)
put("repos/o/r/pulls/39/comments?per_page=100", [], lines=True)
put("repos/o/r/issues/43/timeline?per_page=100", [], lines=True)
put("repos/o/r/pulls/43/comments?per_page=100", "gh: Bad Gateway (HTTP 502)\n", fails=True)
# 51 and 56: pull requests of which gh prints one page of a list and then fails: the timeline, and the comments on the diff.
# After the rows it prints the answer that says what failed, as an object and as that object's values.
# 58: a pull request whose comments on the diff hold only something that is no entry
# 60: a pull request whose comments on the diff fail after a first page that holds nothing since
for n in (51, 56, 58, 60):
    put(f"repos/o/r/issues/{n}", {"title": "Cut short", "state": "open", "pull_request": {}, "updated_at": "2026-12-05T00:00:00Z"})
    put(f"repos/o/r/pulls/{n}", {"merged": False, "draft": False, "head": {"sha": A, "ref": f"b{n}", "repo": {"full_name": "o/r"}}})
    put(f"repos/o/r/activity?ref=refs%2Fheads%2Fb{n}&per_page=100", [])
some("repos/o/r/issues/51/timeline?per_page=100", [
    {"event": "commented", "created_at": "2026-12-05T00:00:00Z", "actor": {"login": "me"}, "body": "before the gap"},
    {"event": "reviewed", "submitted_at": "2026-12-12T09:00:00Z", "user": {"login": "rev"}, "state": "CHANGES_REQUESTED", "body": "Stop: we decided against this."},
    {"event": "closed", "created_at": "2026-12-14T00:00:00Z", "actor": KIT, "state_reason": None, "commit_id": None}],
    then=json.dumps({"message": "Bad Gateway", "documentation_url": "https://docs.github.com/rest"}) + "\n")
put("repos/o/r/pulls/51/comments?per_page=100", [], lines=True)
put("repos/o/r/issues/56/timeline?per_page=100", [], lines=True)
some("repos/o/r/pulls/56/comments?per_page=100", [
    {"created_at": "2026-12-15T06:00:00Z", "updated_at": "2026-12-15T06:00:00Z", "user": {"login": "rev"}, "path": "src/a.py", "line": 12, "body": "Stop, we decided against this."}],
    then='"Bad Gateway"\n"https://docs.github.com/rest"\n')
put("repos/o/r/issues/58/timeline?per_page=100", [], lines=True)
put("repos/o/r/pulls/58/comments?per_page=100", ["not an entry"], lines=True)
put("repos/o/r/issues/60/timeline?per_page=100", [], lines=True)
some("repos/o/r/pulls/60/comments?per_page=100", [
    {"created_at": "2026-12-05T06:00:00Z", "updated_at": "2026-12-05T06:00:00Z", "user": {"login": "rev"}, "path": "src/a.py", "line": 12, "body": "before the gap"}])
# 57: an issue with an update since and a timeline gh cannot read; 59: one whose timeline's first page holds nothing since
put("repos/o/r/issues/57", {"title": "Updated", "state": "open", "updated_at": "2026-12-20T00:00:00Z"})
put("repos/o/r/issues/57/timeline?per_page=100", "gh: Bad Gateway (HTTP 502)\n", fails=True)
put("repos/o/r/issues/59", {"title": "Quiet so far", "state": "open", "updated_at": "2026-12-05T00:00:00Z"})
some("repos/o/r/issues/59/timeline?per_page=100", [{"event": "commented", "created_at": "2026-12-05T00:00:00Z", "actor": {"login": "me"}, "body": "before the gap"}],
     then="<html>502</html>\n" + json.dumps({"event": "closed", "created_at": "2026-12-14T00:00:00Z", "actor": KIT}) + "\n")
# 36: nothing listed, and no time of its last update
put("repos/o/r/issues/36", {"title": "No time", "state": "open"})
put("repos/o/r/issues/36/timeline?per_page=100", [], lines=True)
put("repos/o/r/issues/21/timeline?per_page=100", [{"event": "commented", "created_at": "2026-12-12T00:00:00Z", "actor": {"login": "Zo\u00eb"}, "body": "hello"}], lines=True)
# related, for the pull request 7: two issues it closes, other pull requests that close them, and merged ones since, on two pages
def other(number, **more):
    return {"number": number, "title": f"Other {number}", "author": {"login": "eve"}, "repository": {"nameWithOwner": "o/r"}, **more}
def files(*paths, total=None, moved=()):
    return {"totalCount": total or len(paths), "nodes": [{"path": path, "changeType": "RENAMED" if path in moved else "MODIFIED"} for path in paths]}
def issue(number, closers, total=None, **more):
    return {"number": number, "title": f"Issue {number}", "state": "OPEN", "stateReason": None, "closedAt": None, "repository": {"nameWithOwner": "o/r"},
            "closedByPullRequestsReferences": closers if closers is None else {"totalCount": total or len(closers), "nodes": closers}, **more}
def asked(thing):
    return {"data": {"repository": {"issueOrPullRequest": thing}}}
def page(nodes, count, cursor=None, more=False):
    return {"data": {"search": {"issueCount": count, "pageInfo": {"hasNextPage": more, "endCursor": cursor}, "nodes": nodes}}}
generated = [f"gen/{n}.txt" for n in range(100)]
seven = asked({"__typename": "PullRequest", "baseRefName": "main", "changedFiles": 4, "closingIssuesReferences": {"totalCount": 3, "nodes": [
    issue(3, [other(7, state="OPEN", createdAt="2026-12-01T00:00:00Z"),
              other(12, state="OPEN", createdAt="2026-12-13T00:00:00Z"),
              other(13, state="MERGED", createdAt="2026-11-01T00:00:00Z", mergedAt="2026-11-02T00:00:00Z", closedAt="2026-11-02T00:00:00Z")], title="The bug"),
    issue(4, [other(12, state="OPEN", createdAt="2026-12-13T00:00:00Z")], total=5, title="The same bug, upstream", state="CLOSED", stateReason="COMPLETED",
          closedAt="2026-12-18T00:00:00Z", repository={"nameWithOwner": "o/other"})]}})
own = [{"filename": "src/a.py"}, {"filename": "docs/b.md"}, {"filename": "odd\tname.txt"}, {"filename": "src/new.py", "previous_filename": "src/old.py"}]
put("graphql related 7", seven)
put("repos/o/r/pulls/7/files?per_page=100", own, lines=True)
put("graphql search", page([
    other(7, mergedAt="2026-12-19T00:00:00Z", files=files("src/a.py", total=3)),
    other(20, mergedAt="2026-12-19T00:00:00Z", files=files("src/a.py", "x.txt")),
    other(21, mergedAt="2026-12-19T00:00:00Z", files=files(*generated, total=150)),
    other(22, mergedAt="2026-12-10T00:00:00Z", files=files("src/a.py")),
    {}], 60, "CUR1", more=True))
put("graphql search CUR1", page([
    other(23, mergedAt="2026-12-21T00:00:00Z", files=files("lib/dep.py", "lib/deeper/x.py")),
    other(24, mergedAt="2026-12-20T00:00:00Z", files=files("docs/b.md", "src/a.py", "lib/dep.py")),
    other(25, mergedAt="2026-12-22T00:00:00Z", files=files("library.txt")),
    other(26, mergedAt="2026-12-22T00:00:00Z", files=files(*generated, total=150)),
    other(27, mergedAt="2026-12-23T00:00:00Z", files=files("src/moved.py", moved=("src/moved.py",))),
    other(28, mergedAt="2026-12-24T00:00:00Z", files=files("src/old.py"))], 60, "CUR2"))
put("repos/o/r/pulls/21/files?per_page=100", [{"filename": f"gen/{n}.txt"} for n in range(149)] + [{"filename": "docs/b.md"}], lines=True)
put("repos/o/r/pulls/26/files?per_page=100", [{"filename": f"gen/{n}.txt"} for n in range(120)], lines=True)
put("repos/o/r/pulls/27/files?per_page=100", [{"filename": "src/moved.py", "previous_filename": "src/a.py"}], lines=True)
# related, for issues: 9 closed before the gap by a pull request, 31 closed during it by nobody, 32 with closing pull requests that were not read
nine = asked({"__typename": "Issue", **issue(9, [other(30, state="MERGED", createdAt="2026-11-01T00:00:00Z", mergedAt="2026-11-02T00:00:00Z", closedAt="2026-11-02T00:00:00Z")],
                                             title="A bug", state="CLOSED", stateReason="COMPLETED", closedAt="2026-11-02T00:00:00Z")})
put("graphql related 9", nine)
put("graphql related 31", asked({"__typename": "Issue", **issue(31, [], state="CLOSED", stateReason="NOT_PLANNED", closedAt="2026-12-16T00:00:00Z")}))
put("graphql related 32", asked({"__typename": "Issue", **issue(32, [], total=25)}))
# 33: a pull request whose issues were not read; 34 and 35: answers that hold no list where one belongs
put("graphql related 33", asked({"__typename": "PullRequest", "closingIssuesReferences": {"totalCount": 60, "nodes": []}}))
put("repos/o/r/pulls/33/files?per_page=100", [], lines=True)
put("graphql related 34", asked({"__typename": "PullRequest", "closingIssuesReferences": None}))
put("graphql related 35", asked({"__typename": "Issue", **issue(35, None)}))
put("repos/o/r/pulls/34/files?per_page=100", [{"filename": "src/a.py"}], lines=True)
put("graphql related 34", asked({"__typename": "PullRequest", "closingIssuesReferences": None}), folder="quiet")
put("repos/o/r/pulls/34/files?per_page=100", [{"filename": "src/a.py"}], lines=True, folder="quiet")
# 60: a pull request that closes two issues: another pull request opened since closes the first, and the second has no list of them
put("graphql related 60", asked({"__typename": "PullRequest", "closingIssuesReferences": {"totalCount": 2, "nodes": [
    issue(61, [other(62, state="OPEN", createdAt="2026-12-13T00:00:00Z")]), issue(63, None)]}}))
put("repos/o/r/pulls/60/files?per_page=100", [], lines=True)
# 64: an issue whose closing pull requests are merged, and closed, with no time of either
put("graphql related 64", asked({"__typename": "Issue", **issue(64, [other(65, state="MERGED", createdAt="2026-11-01T00:00:00Z"),
                                                                       other(66, state="CLOSED", createdAt="2026-11-01T00:00:00Z")])}))
# 68: a pull request into a branch that the repository no longer has, in GitHub's words for that
put("graphql related 68", asked({"__typename": "PullRequest", "baseRefName": "gone-branch", "closingIssuesReferences": {"totalCount": 0, "nodes": []}}), folder="quiet")
put("repos/o/r/pulls/68/files?per_page=100", [], lines=True, folder="quiet")
put("repos/o/r/contents/docs/kept.md?ref=gone-branch", "gh: No commit found for the ref gone-branch (HTTP 404)\n", fails=True, folder="quiet")
# A PATH whose name holds what an address cannot: the answer is canned under the name as it has to be asked for
put("repos/o/r/contents/docs/a%23b%3F%20c.md", {"type": "file"}, folder="quiet")
# 37: a pull request that changes more files than GitHub lists
put("graphql related 37", asked({"__typename": "PullRequest", "baseRefName": "main", "changedFiles": 3100, "closingIssuesReferences": {"totalCount": 0, "nodes": []}}))
put("repos/o/r/pulls/37/files?per_page=100", [{"filename": "src/zzz.py"}, {"filename": "src/yyy.py"}], lines=True)
# A PATH that no pull request read changes is looked up: this one is in the repository, on the pull request's base
put("repos/o/r/contents/nothing/here.py?ref=main", {"type": "file"})
# related, for a number that is neither: GitHub answers with an error and exits clean
put("graphql related 99", {"data": {"repository": {"issueOrPullRequest": None}}, "errors": [{"message": "Could not resolve to an issue or pull request with the number of 99."}]})
# Three more hosts, for the issue 9 and a path: a search with no list in it, one that never ends, and a pull request whose files stop short
for folder in ("null", "loop", "cut", "quiet", "notime", "nullnode"):
    put("graphql related 9", nine, folder=folder)
    put("repos/o/r/contents/lib", [], folder=folder)
# Three more: one where a single unrelated pull request merged, one whose merged pull request has no time, and one whose list holds a null
put("graphql search", page([other(40, mergedAt="2026-12-20T00:00:00Z", files=files("unrelated.txt"))], 1), folder="quiet")
put("repos/o/r/contents/docs/quiet.md", {"type": "file"}, folder="quiet")
put("repos/o/r/contents/broken.md", "gh: Server Error (HTTP 500)\n", fails=True, folder="quiet")
put("graphql search", page([other(41, files=files("lib/dep.py"))], 1), folder="notime")
put("graphql search", page([None, other(42, mergedAt="2026-12-20T00:00:00Z", files=files("unrelated.txt"))], 2), folder="nullnode")
# Three where gh fails a later call: the search, the pull request's own files, and a merged pull request's files
put("graphql related 7", seven, folder="badsearch"); put("repos/o/r/pulls/7/files?per_page=100", own, lines=True, folder="badsearch")
put("graphql search", "gh: Bad Gateway (HTTP 502)\n", fails=True, folder="badsearch")
put("graphql related 7", seven, folder="badfiles"); put("repos/o/r/pulls/7/files?per_page=100", "gh: Bad Gateway (HTTP 502)\n", fails=True, folder="badfiles")
put("graphql related 9", nine, folder="badmerged"); put("repos/o/r/contents/lib", [], folder="badmerged")
put("graphql search", page([other(26, mergedAt="2026-12-22T00:00:00Z", files=files(*generated, total=150))], 1), folder="badmerged")
put("repos/o/r/pulls/26/files?per_page=100", "gh: Bad Gateway (HTTP 502)\n", fails=True, folder="badmerged")
# 45: an issue whose closing pull request carries no time at all; 47: an issue that is closed with no time of its closing
put("graphql related 45", asked({"__typename": "Issue", **issue(45, [other(46, state="OPEN")])}))
put("graphql related 47", asked({"__typename": "Issue", **issue(47, [], state="CLOSED")}))
# Three where gh prints one page of a list and then fails: the pull request's own files, a merged pull request's files, and the search
put("graphql related 67", asked({"__typename": "PullRequest", "baseRefName": "main", "closingIssuesReferences": {"totalCount": 0, "nodes": []}}), folder="somefiles")
some("repos/o/r/pulls/67/files?per_page=100", [{"filename": "src/a.py"}, {"filename": "docs/b.md"}], then="<html>502</html>\n", folder="somefiles")
put("graphql search", page([other(20, mergedAt="2026-12-19T00:00:00Z", files=files("src/a.py", "x.txt"))], 1), folder="somefiles")
put("graphql related 9", nine, folder="somemerged")
put("graphql search", page([other(26, mergedAt="2026-12-22T00:00:00Z", files=files(*generated, total=150))], 1), folder="somemerged")
some("repos/o/r/pulls/26/files?per_page=100", [{"filename": f"gen/{n}.txt"} for n in range(99)] + [{"filename": "lib/found.py"}], folder="somemerged")
put("graphql related 9", nine, folder="pagetwo")
put("graphql search", page([other(23, mergedAt="2026-12-21T00:00:00Z", files=files("lib/dep.py"))], 60, "CUR1", more=True), folder="pagetwo")
put("graphql search CUR1", "gh: Bad Gateway (HTTP 502)\n", fails=True, folder="pagetwo")
# Two of those where the page that was read holds no news: the pull request's own files, and the search
put("graphql related 67", asked({"__typename": "PullRequest", "baseRefName": "main", "closingIssuesReferences": {"totalCount": 0, "nodes": []}}), folder="somefilesquiet")
some("repos/o/r/pulls/67/files?per_page=100", [{"filename": "src/a.py"}, {"filename": "docs/b.md"}], folder="somefilesquiet")
put("graphql search", page([other(40, mergedAt="2026-12-20T00:00:00Z", files=files("unrelated.txt"))], 1), folder="somefilesquiet")
put("graphql related 9", nine, folder="pagetwoquiet"); put("repos/o/r/contents/lib", [], folder="pagetwoquiet")
put("graphql search", page([other(40, mergedAt="2026-12-20T00:00:00Z", files=files("unrelated.txt"))], 60, "CUR1", more=True), folder="pagetwoquiet")
put("graphql search CUR1", "gh: Bad Gateway (HTTP 502)\n", fails=True, folder="pagetwoquiet")
put("graphql search", {"data": {"search": None}}, folder="null")
for name in ("graphql search", "graphql search LOOP"):
    put(name, page([other(40, mergedAt="2026-12-20T00:00:00Z", files=files("unrelated.txt"))], 700, "LOOP", more=True), folder="loop")
put("graphql search", page([other(26, mergedAt="2026-12-22T00:00:00Z", files=files(*generated, total=150))], 1), folder="cut")
put("repos/o/r/pulls/26/files?per_page=100", [{"filename": f"gen/{n}.txt"} for n in range(120)], lines=True, folder="cut")
PYEOF
SINCE=2026-12-10T00:00:00Z
ghc() { PATH="$S/gh/bin:$PATH" python3 "$C" "$@"; }
: > "$GH_CANNED/asked"; o="$(ghc pr o/r 7 --since "$SINCE")"; is "pr, a busy pull request: exit" "$?" 1
is "pr asks for every page of the timeline and of the comments on the diff" "$(grep '^every page of' "$GH_CANNED/asked" | cut -f2 | tr '\n' ' ')" "repos/o/r/issues/7/timeline?per_page=100 repos/o/r/pulls/7/comments?per_page=100 "
has "pr: what it is, with a title that held a tab and a second line" "$o" "^is	pull request	o/r#7	Fix the\?thing$"
has "pr: an open draft" "$o" "^state	open, a draft$"
has "pr: the head, its branch, and the fork it is on" "$o" "^head	a{40}	feat/x#1	fork/r$"
has "pr: the branch's name is escaped in the address asked for" "$(cat "$GH_CANNED/asked")" "^api	repos/fork/r/activity\?ref=refs%2Fheads%2Ffeat%2Fx%231&per_page=100$"
has "pr: a push after the time" "$o" "^push	2026-12-11T09:00:00Z	kit	push	cccccccccccc..bbbbbbbbbbbb$"
has "pr: a force push after the time, with who pushed" "$o" "^push	2026-12-20T10:00:00Z	mallory	force_push	bbbbbbbbbbbb..aaaaaaaaaaaa$"
is "pr: a push before the time, and one at the time itself, are not listed" "$(grep -c '^push' <<<"$o")" 2
hasnt "pr: a comment before the time is not listed" "$o" "before the gap"
hasnt "pr: a comment made at the time itself is not listed" "$o" "at the time itself"
has "pr: a comment, by its first line" "$o" "^event	2026-12-12T08:00:00Z	kit	commented	Stop: we no longer want this\.$"
has "pr: a comment made before the time and edited after it is listed at its edit, as edited" "$o" "^event	2026-12-13T05:00:00Z	me	commented, made 2026-12-05T01:00:00Z and edited since	reworded since$"
has "pr: a review, with its state in words" "$o" "^event	2026-12-12T09:00:00Z	rev	reviewed	changes requested$"
has "pr: a review as GitHub writes one, with the commit it was made on and its first line" "$o" "^event	2026-12-12T09:30:00Z	rev	reviewed	commented; bbbbbbbbbbbb; see inline$"
has "pr: a label" "$o" "^event	2026-12-12T10:00:00Z	kit	labeled	label blocked$"
has "pr: a request for review names who was asked" "$o" "^event	2026-12-12T11:00:00Z	kit	review_requested	rev2$"
has "pr: a request for a team's review names the team" "$o" "^event	2026-12-12T11:30:00Z	kit	review_requested	core$"
has "pr: an assignment names who was assigned" "$o" "^event	2026-12-12T13:00:00Z	kit	assigned	dev$"
has "pr: a rename, old and new" "$o" "^event	2026-12-12T12:00:00Z	kit	renamed	from Fix the thing to Fix the other thing$"
hasnt "pr: who was only notified is left out" "$o" "lurker"
has "pr: a commit, by the date it was made and its author's name" "$o" "^event	2026-12-11T08:59:30Z	Ann Other	committed	bbbbbbbbbbbb; rework the fix$"
has "pr: a mention from another pull request" "$o" "^event	2026-12-13T00:00:00Z	eve	cross-referenced	from o/r#12 \(pull request, open\): Fix it another way$"
has "pr: a close, with its reason" "$o" "^event	2026-12-14T00:00:00Z	kit	closed	not planned$"
has "pr: a kind this script has never heard of is printed all the same" "$o" "^event	2026-12-15T00:00:00Z	someone	something_new	$"
has "pr: an entry whose kind is no word is printed, and is no crash" "$o" "^event	2026-12-15T01:00:00Z	someone	of a kind GitHub did not name	$"
has "pr: the comments on the diff are asked for, which the timeline does not hold" "$(cat "$GH_CANNED/asked")" "^api	repos/o/r/pulls/7/comments\?per_page=100$"
has "pr: a reply in a review thread, with its file and line" "$o" "^event	2026-12-15T06:00:00Z	rev	comment on the diff	src/a\.py:12; Stop, we decided against this\.$"
has "pr: a comment on the diff edited since, at the line it was first made on" "$o" "^event	2026-12-16T07:00:00Z	me	comment on the diff, made 2026-12-04T00:00:00Z and edited since	docs/b\.md:3; reworded$"
hasnt "pr: a comment on the diff from before the time, not edited, is not listed" "$o" "an old remark"
is "pr: pushes, entries, and comments on the diff are one list, oldest first" "$(grep -E '^(push|event)' <<<"$o" | cut -f2)" "$(grep -E '^(push|event)' <<<"$o" | cut -f2 | LC_ALL=C sort)"
has "pr: entries with no time are counted apart" "$o" "^note	2 entry\(ies\) of the timeline or of the comments on the diff carry no time, and are not counted$"
is "pr: verdict" "$(verdict "$o")" "VERDICT: 18 thing(s) happened on o/r#7 since 2026-12-10T00:00:00Z"
hasnt "pr: an update that the list accounts for is not a thing of its own" "$o" "^note	GitHub says"
o="$(ghc pr o/r 7 --since "$SINCE" --head aaaaaaa)"; hasnt "pr --head, the head it knew: no note" "$o" "^note	the head is not"
o="$(ghc pr o/r 7 --head bbbbbbb --since "$SINCE")"; has "pr --head, another head: said" "$o" "^note	the head is not bbbbbbb: someone pushed to the branch, or it was rebased$"
is "pr --head, another head: counted" "$(verdict "$o")" "VERDICT: 19 thing(s) happened on o/r#7 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 7 --since 2026-12-12)"; has "pr: a date alone is midnight UTC" "$(verdict "$o")" "^VERDICT: 16 thing\(s\) happened on o/r#7 since 2026-12-12T00:00:00Z$"
o="$(ghc pr o/r 8 --since "$SINCE")"; is "pr, merged before the time and quiet since: exit" "$?" 0
has "pr: merged, when, by whom, and in which commit" "$o" "^state	merged	2026-12-02T00:00:00Z	by merger	in eeeeeeeeeeee$"
has "pr: a fork that is gone" "$o" "^head	b{40}	old	a repository that is gone$"
has "pr: pushes that cannot be read are a note" "$o" "^note	pushes to old could not be read \(the branch's repository is gone\), so only --head can say whether it moved$"
is "pr, quiet: a merged pull request whose pushes cannot be read is quiet all the same" "$(verdict "$o")" "VERDICT: nothing happened on o/r#8 since 2026-12-10T00:00:00Z"
: > "$GH_CANNED/asked"; o="$(ghc pr o/r 9 --since "$SINCE")"; is "pr, an issue closed since: exit" "$?" 1
has "pr: an issue" "$o" "^is	issue	o/r#9	A bug$"
has "pr: closed, when, by whom, and why" "$o" "^state	closed	2026-12-16T00:00:00Z	by closer	not planned$"
hasnt "pr: an issue is not asked about as a pull request" "$(cat "$GH_CANNED/asked")" "pulls/9|activity"
o="$(ghc pr o/r 10 --since "$SINCE" 2>/dev/null)"; is "pr, an open pull request whose pushes cannot be read, and no --head: exit" "$?" 3
has "pr, pushes that cannot be read: a note with the host's answer" "$o" "^note	pushes to b10 could not be read \(gh api repos/o/r/activity\?ref=refs%2Fheads%2Fb10&per_page=100 failed: gh: Not Found \(HTTP 404\)\), so only --head"
is "pr, pushes that cannot be read and nothing else found: it could not tell, and says what it lacked" "$(verdict "$o")" "VERDICT: error (nothing was found on o/r#10 since 2026-12-10T00:00:00Z, and the pushes to b10 could not be read (gh api repos/o/r/activity?ref=refs%2Fheads%2Fb10&per_page=100 failed: gh: Not Found (HTTP 404)), and no --head was given to compare its head with)"
o="$(ghc pr o/r 10 --since "$SINCE" --head aaaaaaa)"; is "pr, pushes that cannot be read, and the head it knew: exit" "$?" 0
is "pr, pushes that cannot be read, and the head it knew: verdict" "$(verdict "$o")" "VERDICT: nothing happened on o/r#10 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 10 --since "$SINCE" --head bbbbbbb)"; is "pr, pushes that cannot be read, and another head: exit" "$?" 1
is "pr, pushes that cannot be read, and another head: verdict" "$(verdict "$o")" "VERDICT: 1 thing(s) happened on o/r#10 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 11 --since "$SINCE")"; is "pr, a full page of pushes, all since: exit" "$?" 1
has "pr, a full page of pushes, all since: it says there may be more" "$o" "^note	only the newest 100 pushes were read, and all of them are after 2026-12-10T00:00:00Z: there may be earlier ones$"
is "pr, a full page of pushes: each is counted" "$(verdict "$o")" "VERDICT: 100 thing(s) happened on o/r#11 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 404 --since "$SINCE" 2>/dev/null)"; is "pr, a number GitHub does not know: exit" "$?" 3
is "pr, a number GitHub does not know: verdict" "$(verdict "$o")" "VERDICT: error (gh api repos/o/r/issues/404 failed: gh: Not Found (HTTP 404))"
o="$(ghc pr o/r 14 --since "$SINCE" 2>/dev/null)"; is "pr, a timeline that is not JSON: exit" "$?" 3
is "pr, a timeline that is not JSON: said" "$(verdict "$o")" "VERDICT: error (nothing was found on o/r#14 since 2026-12-10T00:00:00Z, and the timeline of o/r#14 could not be read (gh printed something that is not JSON for repos/o/r/issues/14/timeline?per_page=100))"
o="$(ghc pr o/r 15 --since "$SINCE")"; is "pr, a timeline that holds an entry and something that is none: exit" "$?" 1
has "pr, a timeline that holds an entry and something that is none: the entry is printed" "$o" "^event	2026-12-12T08:00:00Z	"
has "pr, a timeline that holds an entry and something that is none: a note counts what was not one" "$o" "^note	1 thing\(s\) in the timeline or in the comments on the diff are not entries, and are not counted$"
o="$(ghc pr o/r 38 --since "$SINCE" 2>/dev/null)"; is "pr, a timeline that holds only something that is no entry: exit" "$?" 3
is "pr, a timeline that holds only something that is no entry: it could not tell" "$(verdict "$o")" "VERDICT: error (nothing was found on o/r#38 since 2026-12-10T00:00:00Z, and 1 thing(s) listed for o/r#38 are not entries)"
# A list that gh cannot read does not withhold what was read before it
o="$(ghc pr o/r 39 --since "$SINCE")"; is "pr, a force push and then a timeline gh cannot read: exit" "$?" 1
has "pr, a force push and then a timeline gh cannot read: the push is printed" "$o" "^push	2026-12-20T10:00:00Z	mallory	force_push	bbbbbbbbbbbb\.\.aaaaaaaaaaaa$"
has "pr, a force push and then a timeline gh cannot read: a note says what was not read" "$o" "^note	the timeline of o/r#39 could not be read \(gh api repos/o/r/issues/39/timeline\?per_page=100 failed: gh: Bad Gateway \(HTTP 502\)\)$"
is "pr, a force push and then a timeline gh cannot read: verdict" "$(verdict "$o")" "VERDICT: 1 thing(s) happened on o/r#39 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 43 --since "$SINCE")"; is "pr, a force push and then comments on the diff gh cannot read: exit" "$?" 1
has "pr, a force push and then comments on the diff gh cannot read: the push is printed" "$o" "^push	2026-12-20T10:00:00Z	mallory	force_push	"
has "pr, a force push and then comments on the diff gh cannot read: a note says what was not read" "$o" "^note	the comments on the diff of o/r#43 could not be read \(gh api repos/o/r/pulls/43/comments\?per_page=100 failed: gh: Bad Gateway \(HTTP 502\)\)$"
o="$(ghc pr o/r 44 --since "$SINCE" 2>/dev/null)"; is "pr, a timeline gh cannot read and nothing else found: exit" "$?" 3
is "pr, a timeline gh cannot read and nothing else found: it could not tell" "$(verdict "$o")" "VERDICT: error (nothing was found on o/r#44 since 2026-12-10T00:00:00Z, and the timeline of o/r#44 could not be read (gh api repos/o/r/issues/44/timeline?per_page=100 failed: gh: Bad Gateway (HTTP 502)))"
# Of a list that fails on a later page, the pages gh had printed are read: a review or a close on the first page is not lost
o="$(ghc pr o/r 51 --since "$SINCE")"; is "pr, a timeline that fails after its first page, which holds a review and a close: exit" "$?" 1
has "pr, a timeline that fails after its first page: the review on that page is printed" "$o" "^event	2026-12-12T09:00:00Z	rev	reviewed	changes requested; Stop: we decided against this\.$"
has "pr, a timeline that fails after its first page: the close on that page is printed" "$o" "^event	2026-12-14T00:00:00Z	kit	closed	"
has "pr, a timeline that fails after its first page: a note says how far it was read" "$o" "^note	the timeline of o/r#51 could not be read past its first 3 entry\(ies\) \(gh api repos/o/r/issues/51/timeline\?per_page=100 failed: gh: Bad Gateway \(HTTP 502\)\)$"
hasnt "pr, a timeline that fails after its first page: the answer that says what failed is no entry of the list" "$o" "are not entries"
is "pr, a timeline that fails after its first page: verdict" "$(verdict "$o")" "VERDICT: 2 thing(s) happened on o/r#51 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 56 --since "$SINCE")"; is "pr, comments on the diff that fail after their first page: exit" "$?" 1
has "pr, comments on the diff that fail after their first page: the comment on that page is printed" "$o" "^event	2026-12-15T06:00:00Z	rev	comment on the diff	src/a.py:12; Stop, we decided against this\.$"
has "pr, comments on the diff that fail after their first page: a note says how far they were read" "$o" "^note	the comments on the diff of o/r#56 could not be read past its first 1 entry\(ies\) \(gh api repos/o/r/pulls/56/comments\?per_page=100 failed: gh: Bad Gateway \(HTTP 502\)\)$"
hasnt "pr, comments on the diff that fail after their first page: the answer that says what failed is no entry of the list" "$o" "are not entries"
o="$(ghc pr o/r 59 --since "$SINCE" 2>/dev/null)"; is "pr, a timeline that fails after a first page with nothing since: it cannot tell" "$?" 3
is "pr, a timeline that fails after a first page with nothing since: verdict, and nothing after the line that is no JSON is read" "$(verdict "$o")" "VERDICT: error (nothing was found on o/r#59 since 2026-12-10T00:00:00Z, and the timeline of o/r#59 could not be read past its first 1 entry(ies) (gh api repos/o/r/issues/59/timeline?per_page=100 failed: gh: Bad Gateway (HTTP 502)))"
o="$(ghc pr o/r 60 --since "$SINCE" 2>/dev/null)"; is "pr, comments on the diff that fail after a first page with nothing since: it cannot tell" "$?" 3
is "pr, comments on the diff that fail after a first page with nothing since: verdict" "$(verdict "$o")" "VERDICT: error (nothing was found on o/r#60 since 2026-12-10T00:00:00Z, and the comments on the diff of o/r#60 could not be read past its first 1 entry(ies) (gh api repos/o/r/pulls/60/comments?per_page=100 failed: gh: Bad Gateway (HTTP 502)))"
o="$(ghc pr o/r 58 --since "$SINCE" 2>/dev/null)"; is "pr, comments on the diff that hold only something that is no entry: exit" "$?" 3
is "pr, comments on the diff that hold only something that is no entry: it could not tell" "$(verdict "$o")" "VERDICT: error (nothing was found on o/r#58 since 2026-12-10T00:00:00Z, and 1 thing(s) listed for o/r#58 are not entries)"
# An update that nothing read accounts for, when a list could not be read: the list is where to look, and not the title alone
o="$(ghc pr o/r 57 --since "$SINCE")"; is "pr, an update since and a timeline gh cannot read: exit" "$?" 1
has "pr, an update since and a timeline gh cannot read: the note sends the reader to what was not read" "$o" "^note	GitHub says o/r#57 was updated 2026-12-20T00:00:00Z, and nothing that could be read since 2026-12-10T00:00:00Z accounts for that: it may be in what could not be read, which the notes above name, so read the comments and reviews themselves, and the title and description$"
hasnt "pr, an update since and a timeline gh cannot read: it does not say that no comment accounts for it" "$o" "no push, event, or comment since"
o="$(ghc pr o/r 16 --since "$SINCE" 2>/dev/null)"; is "pr, a push with no time, and no --head: exit" "$?" 3
has "pr, a push with no time: none of the pushes is trusted, and the note says so" "$o" "^note	pushes to b16 could not be read \(GitHub did not print a list of pushes with their times\), so only --head"
o="$(ghc pr o/r 16 --since "$SINCE" --head aaaaaaa)"; is "pr, a push with no time, and the head it knew: exit" "$?" 0
o="$(ghc pr o/r 17 --since "$SINCE")"; is "pr, nothing listed and an update since: exit" "$?" 1
has "pr, nothing listed and an update since: a note to read the title and description again" "$o" "^note	GitHub says o/r#17 was updated 2026-12-20T00:00:00Z, and no push, event, or comment since 2026-12-10T00:00:00Z accounts for that: read its title and description again$"
is "pr, nothing listed and an update since: verdict" "$(verdict "$o")" "VERDICT: 1 thing(s) happened on o/r#17 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 17 --since 2026-12-20T00:00:00Z)"; is "pr, an update at the time itself: exit" "$?" 0
o="$(ghc pr o/r 18 --since "$SINCE" 2>/dev/null)"; is "pr, only an entry with no time: exit" "$?" 3
is "pr, only an entry with no time: it could not tell" "$(verdict "$o")" "VERDICT: error (nothing was found on o/r#18 since 2026-12-10T00:00:00Z, and 1 entry(ies) of o/r#18 carry no time)"
o="$(ghc pr o/r 36 --since "$SINCE" 2>/dev/null)"; is "pr, nothing listed and no time of its last update: exit" "$?" 3
is "pr, nothing listed and no time of its last update: it could not tell, since an edit to the title would show nowhere else" "$(verdict "$o")" "VERDICT: error (nothing was found on o/r#36 since 2026-12-10T00:00:00Z, and o/r#36 carries no time of its last update)"
o="$(ghc pr o/r 19 --since "$SINCE" 2>/dev/null)"; is "pr, an answer that is no object: exit" "$?" 3
is "pr, an answer that is no object: verdict" "$(verdict "$o")" "VERDICT: error (GitHub did not describe o/r#19)"
o="$(PYTHONIOENCODING=ascii ghc pr o/r 21 --since "$SINCE" 2>&1)"; is "pr, a name the terminal cannot print: exit" "$?" 1
has "pr, a name the terminal cannot print: it is printed escaped" "$o" "^event	2026-12-12T00:00:00Z	Zo\\\\xeb	commented	hello$"
hasnt "pr, a name the terminal cannot print: no traceback" "$o" "Traceback"
o="$(PATH="$S/gh/none" "$(python3 -c 'import sys; print(sys.executable)')" "$C" pr o/r 7 --since "$SINCE" 2>/dev/null)"; is "pr, no gh: exit" "$?" 3; is "pr, no gh: verdict" "$(verdict "$o")" "VERDICT: error (gh is not installed)"
o="$(PATH="$S/gh/slow:$PATH" PYTHONDONTWRITEBYTECODE=1 python3 - "$C" 2>&1 <<'PYEOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("check", sys.argv[1])
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)
check.GH_SECONDS = 1
try:
    check.gh("api", "repos/o/r/issues/1")
except check.Failed as e:
    print(e)
def odd(args):
    raise RuntimeError("an answer of a new shape")
check.COMMANDS["pr"] = odd
print(check.main(["catch-up-check.py", "pr"]))
PYEOF
)"
has "a gh call that does not answer is a failure that names the call" "$o" "^gh api repos/o/r/issues/1 did not answer in 1 seconds$"
has "an error nothing expected is printed with where it was raised" "$o" "^Traceback "
has "an error nothing expected is a verdict that it could not tell" "$o" "^VERDICT: error \(unexpected RuntimeError: an answer of a new shape\)$"
is "an error nothing expected is exit 3, and never the 1 that means something moved" "$(verdict "$o")" 3
: > "$GH_CANNED/asked"
for bad in "o 7 --since $SINCE" "o/r x --since $SINCE" "../.. 7 --since $SINCE" "o/.. 7 --since $SINCE" "./r 7 --since $SINCE" "o/. 7 --since $SINCE" "o/r 7" "o/r 7 --since yesterday" \
    "o/r 7 --since 2999-01-01" "o/r 7 --since $SINCE --head HEAD" "o/r 7 8 --since $SINCE" "o/r 0 --since $SINCE"; do
  # shellcheck disable=SC2086  # the words of one command line
  o="$(ghc pr $bad 2>/dev/null)"; is "pr $bad: exit" "$?" 3
  has "pr $bad: the verdict says it is the usage" "$(verdict "$o")" "^VERDICT: error \(usage: "
done
o="$(ghc pr o/r 7 --since 2999-01-01 2>/dev/null)"; is "pr, a time that has not come: it says so" "$(verdict "$o")" "VERDICT: error (usage: --since 2999-01-01T00:00:00Z is later than now)"
o="$(ghc related o/r 7 --since 2999-01-01 2>/dev/null)"; is "related, a time that has not come: exit" "$?" 3
is "related, a time that has not come: it says so" "$(verdict "$o")" "VERDICT: error (usage: --since 2999-01-01T00:00:00Z is later than now)"
is "a command line that is refused asks GitHub nothing" "$(cat "$GH_CANNED/asked")" ""

: > "$GH_CANNED/asked"; o="$(ghc related o/r 7 --since "$SINCE")"; is "related, a pull request with news around it: exit" "$?" 1
has "related: what it is" "$o" "^is	pull request	o/r#7$"
has "related asks for every page of a pull request's files" "$(cat "$GH_CANNED/asked")" "^every page of	repos/o/r/pulls/7/files\?per_page=100$"
has "related: fewer issues read than GitHub counts is said" "$o" "^note	only 2 of the 3 issues it closes were read$"
has "related: an issue it closes that is still open" "$o" "^closes	o/r#3	open	The bug$"
has "related: an issue in another repository, closed since" "$o" "^closes	o/other#4	closed 2026-12-18T00:00:00Z \(completed\)	The same bug, upstream$"
hasnt "related: the pull request itself is not its own rival" "$o" "^also	o/r#7	"
has "related: another pull request opened since that closes the same issue" "$o" "^also	o/r#12	open since 2026-12-13T00:00:00Z	eve	closes o/r#3	Other 12$"
has "related: one merged before the time is listed and is not news" "$o" "^also	o/r#13	merged 2026-11-02T00:00:00Z	eve	closes o/r#3	Other 13$"
has "related: the same pull request under the second issue it closes" "$o" "^also	o/r#12	open since 2026-12-13T00:00:00Z	eve	closes o/other#4	Other 12$"
has "related: fewer closing pull requests read than GitHub counts is said" "$o" "^note	only 1 of the 5 pull requests that close o/other#4 were read$"
is "related: the search asks for pull requests merged from the time on, once for each page" "$(grep '^search' "$GH_CANNED/asked")" "search	repo:o/r is:pr is:merged merged:>=2026-12-10T00:00:00Z
search	repo:o/r is:pr is:merged merged:>=2026-12-10T00:00:00Z"
is "related: the second page is asked for by the first one's cursor, and no page after the last" "$(grep '^api.graphql search' "$GH_CANNED/asked" | tr '\n' '|')" "api	graphql search|api	graphql search CUR1|"
has "related: a pull request merged since that changes a file this one changes" "$o" "^touches	o/r#20	merged 2026-12-19T00:00:00Z	eve	src/a.py	Other 20$"
hasnt "related: the pull request itself is not listed as touching its own files" "$o" "^touches	o/r#7	"
hasnt "related: one merged at the time itself, not after it, is not listed" "$o" "^touches	o/r#22	"
has "related: a shared file past the first hundred of a merged pull request is found" "$o" "^touches	o/r#21	merged 2026-12-19T00:00:00Z	eve	docs/b.md	Other 21$"
has "related: files that could not all be read, with none in common, is said" "$o" "^note	only 120 of the 150 files of o/r#26 were read, and none of those is one this work changes or relies on$"
has "related: more merged pull requests than were read is said" "$o" "^note	only 10 of the 60 pull requests merged since then were read$"
has "related: one that shares two files" "$o" "^touches	o/r#24	merged 2026-12-20T00:00:00Z	eve	docs/b.md, src/a.py	Other 24$"
has "related: a merged pull request that moved a file this one changes is found under the old name" "$o" "^touches	o/r#27	merged 2026-12-23T00:00:00Z	eve	src/a.py	Other 27$"
has "related: a merged pull request that changes a file this one moved is found under the old name" "$o" "^touches	o/r#28	merged 2026-12-24T00:00:00Z	eve	src/old.py	Other 28$"
is "related: the one that shares more files is first, then the newest" "$(grep '^touches' <<<"$o" | cut -f2 | tr '\n' ' ')" "o/r#24 o/r#28 o/r#27 o/r#20 o/r#21 "
hasnt "related: with no path named, nothing is listed as relied on" "$o" "^relied-on"
is "related: each issue or pull request is news once" "$(verdict "$o")" "VERDICT: 7 issue(s) or pull request(s) around o/r#7 are news since 2026-12-10T00:00:00Z"
o="$(ghc related o/r 7 --since "$SINCE" lib/ library.txt nothing/here.py)"; is "related, with paths the work relies on: exit" "$?" 1
has "related: a merged pull request that changes a file under a named folder" "$o" "^relied-on	o/r#23	merged 2026-12-21T00:00:00Z	eve	lib/deeper/x.py, lib/dep.py	Other 23$"
has "related: a named file matches whole" "$o" "^relied-on	o/r#25	merged 2026-12-22T00:00:00Z	eve	library.txt	Other 25$"
hasnt "related: one that changes the work's own files is listed for those, not as relied on" "$o" "^relied-on	o/r#24	"
is "related: the work's own files come before what it relies on, and more files before fewer" "$(grep -E '^(touches|relied-on)' <<<"$o" | cut -f1,2 | tr '\t\n' ' ,')" "touches o/r#24,touches o/r#28,touches o/r#27,touches o/r#20,touches o/r#21,relied-on o/r#23,relied-on o/r#25,"
is "related, with paths: verdict" "$(verdict "$o")" "VERDICT: 9 issue(s) or pull request(s) around o/r#7 are news since 2026-12-10T00:00:00Z"
has "related, a pull request: a PATH that nothing read changes is looked up on the pull request's base" "$(cat "$GH_CANNED/asked")" "^api	repos/o/r/contents/nothing/here.py\?ref=main$"
hasnt "related: a PATH that the repository holds draws no note" "$o" "^note	nothing/here.py"
hasnt "related: a PATH that a pull request changes is not looked up" "$(cat "$GH_CANNED/asked")" "contents/lib"
: > "$GH_CANNED/asked"; o="$(ghc related o/r 9 --since "$SINCE")"; is "related, an issue with nothing new around it: exit" "$?" 0
has "related, an issue: what it is" "$o" "^is	issue	o/r#9$"
has "related, an issue: its own state, closed before the time" "$o" "^state	closed 2026-11-02T00:00:00Z \(completed\)$"
has "related, an issue: the pull request that closed it" "$o" "^also	o/r#30	merged 2026-11-02T00:00:00Z	eve	closes o/r#9	Other 30$"
is "related, an issue: verdict" "$(verdict "$o")" "VERDICT: nothing around o/r#9 is news since 2026-12-10T00:00:00Z"
hasnt "related, an issue with no path: the search is not run" "$(cat "$GH_CANNED/asked")" "^search"
o="$(ghc related o/r 9 lib/dep.py --since "$SINCE")"; is "related, an issue and a path its fix relies on: exit" "$?" 1
has "related, an issue and a path: the merged pull request that changes it" "$o" "^relied-on	o/r#23	merged 2026-12-21T00:00:00Z	eve	lib/dep.py	Other 23$"
hasnt "related, an issue and a path: a file that only starts with the same letters is not it" "$o" "o/r#25"
o="$(ghc related o/r 9 lib --since "$SINCE")"; has "related: a folder named without its slash is a folder all the same" "$o" "^relied-on	o/r#23	merged 2026-12-21T00:00:00Z	eve	lib/deeper/x.py, lib/dep.py	Other 23$"
hasnt "related: a folder named without its slash is no start of a file's name" "$o" "o/r#25"
o="$(ghc related o/r 9 ./lib/dep.py --since "$SINCE")"; has "related: a path written from here, with a dot and a slash" "$o" "^relied-on	o/r#23	merged 2026-12-21T00:00:00Z	eve	lib/dep.py	Other 23$"
o="$(ghc related o/r 9 lib/. --since "$SINCE")"; has "related: a folder written with a dot at its end" "$o" "^relied-on	o/r#23	merged 2026-12-21T00:00:00Z	eve	lib/deeper/x.py, lib/dep.py	Other 23$"
: > "$GH_CANNED/asked"; o="$(ghc related o/r 9 . --since "$SINCE")"
is "related: the top of the repository as a PATH is all of it, so every pull request merged since is listed" "$(grep '^relied-on' <<<"$o" | cut -f2 | sort | tr '\n' ' ')" "o/r#20 o/r#21 o/r#23 o/r#24 o/r#25 o/r#26 o/r#27 o/r#28 o/r#7 "
hasnt "related: the top of the repository is not looked up" "$(cat "$GH_CANNED/asked")" "contents"
# A PATH that names nothing matches no pull request, which would read as "no news": it is looked up, and said
o="$(ghc related o/r 9 lib/dep.py Lib/dep.py --since "$SINCE")"; is "related, a PATH in the wrong case beside one with news: exit" "$?" 1
has "related, a PATH in the wrong case: a note says the repository holds no such file" "$o" "^note	Lib/dep.py is no file or folder of o/r on its default branch: it is written wrong \(a PATH is named from the top of the repository, in its own case\), or it is gone from there$"
: > "$S/gh/quiet/asked"; o="$(GH_CANNED="$S/gh/quiet" ghc related o/r 9 docs/quiet.md lib --since "$SINCE")"; is "related, PATHs the repository holds and nothing changed: exit" "$?" 0
is "related, PATHs the repository holds and nothing changed: verdict" "$(verdict "$o")" "VERDICT: nothing around o/r#9 is news since 2026-12-10T00:00:00Z"
is "related: each PATH that matched nothing is looked up once, on the default branch for an issue" "$(grep contents "$S/gh/quiet/asked" | tr '\n' '|')" "api	repos/o/r/contents/docs/quiet.md|api	repos/o/r/contents/lib|"
for wrong in Lib/dep.py 'lib/*.py' lib/dep.py:12 nowhere; do
  o="$(GH_CANNED="$S/gh/quiet" ghc related o/r 9 "$wrong" --since "$SINCE" 2>/dev/null)"; is "related, no news and the PATH $wrong names nothing: exit" "$?" 3
  is "related, no news and the PATH $wrong names nothing: it could not tell" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and $wrong is no file or folder of o/r on its default branch: it is written wrong (a PATH is named from the top of the repository, in its own case), or it is gone from there)"
done
o="$(GH_CANNED="$S/gh/quiet" ghc related o/r 9 'docs/a#b? c.md' --since "$SINCE")"; is "related, a PATH whose name holds what an address cannot: it is asked for in a form GitHub can read, and found: exit" "$?" 0
o="$(GH_CANNED="$S/gh/quiet" ghc related o/r 68 docs/kept.md --since "$SINCE" 2>/dev/null)"; is "related, a pull request into a branch that is gone: exit" "$?" 3
is "related, a pull request into a branch that is gone: it says the branch is gone, and not that the PATH is written wrong" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#68 since 2026-12-10T00:00:00Z, and o/r has no branch gone-branch any more, which o/r#68 merges into, so whether it holds docs/kept.md could not be looked up)"
o="$(GH_CANNED="$S/gh/quiet" ghc related o/r 9 broken.md --since "$SINCE" 2>/dev/null)"; is "related, a PATH that could not be looked up: exit" "$?" 3
is "related, a PATH that could not be looked up: it says so, in gh's words" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and whether o/r holds broken.md could not be read (gh api repos/o/r/contents/broken.md failed: gh: Server Error (HTTP 500)))"
for bad in "" /src/a.py .. ../x lib/../..; do
  o="$(ghc related o/r 9 --since "$SINCE" "$bad" 2>/dev/null)"; is "related, the PATH [$bad] is not one of the repository's: exit" "$?" 3
  has "related, the PATH [$bad] is not one of the repository's: a usage error" "$(verdict "$o")" "^VERDICT: error \(usage: related OWNER/REPO NUMBER --since TIME \[PATH\.\.\.\]; a PATH is a file or folder named from the top of the repository"
done
o="$(ghc related o/r 31 --since "$SINCE")"; is "related, an issue closed since by nobody's pull request: exit" "$?" 1
has "related, an issue closed since: its state, with the reason" "$o" "^state	closed 2026-12-16T00:00:00Z \(not planned\)$"
is "related, an issue closed since: the issue itself is the news" "$(verdict "$o")" "VERDICT: 1 issue(s) or pull request(s) around o/r#31 are news since 2026-12-10T00:00:00Z"
# A list that was cut short, with no news in the part that was read, is "could not tell"
o="$(ghc related o/r 32 --since "$SINCE" 2>/dev/null)"; is "related, closing pull requests that were not read, and no news: exit" "$?" 3
is "related, closing pull requests that were not read, and no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#32 since 2026-12-10T00:00:00Z, and only 0 of the 25 pull requests that close o/r#32 were read)"
o="$(ghc related o/r 33 --since "$SINCE" 2>/dev/null)"; is "related, issues that were not read, and no news: exit" "$?" 3
is "related, issues that were not read, and no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#33 since 2026-12-10T00:00:00Z, and only 0 of the 60 issues it closes were read)"
o="$(ghc related o/r 34 --since "$SINCE")"; is "related, an answer with no list of issues, and a merged pull request on its files: exit" "$?" 1
has "related, an answer with no list of issues: the merged pull requests are searched all the same" "$o" "^touches	o/r#20	merged 2026-12-19T00:00:00Z	eve	src/a.py	Other 20$"
has "related, an answer with no list of issues: a note says so" "$o" "^note	GitHub did not list the issues o/r#34 closes$"
o="$(GH_CANNED="$S/gh/quiet" ghc related o/r 34 --since "$SINCE" 2>/dev/null)"; is "related, an answer with no list of issues, and no news: exit" "$?" 3
is "related, an answer with no list of issues, and no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#34 since 2026-12-10T00:00:00Z, and GitHub did not list the issues o/r#34 closes)"
o="$(ghc related o/r 35 --since "$SINCE" 2>/dev/null)"; is "related, an answer with no list of closing pull requests: exit" "$?" 3
is "related, an answer with no list of closing pull requests: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#35 since 2026-12-10T00:00:00Z, and GitHub did not list the pull requests that close o/r#35)"
o="$(ghc related o/r 60 --since "$SINCE")"; is "related, news under one issue and no list of closing pull requests under the next: exit" "$?" 1
has "related, news under one issue and no list under the next: the news is printed" "$o" "^also	o/r#62	open since 2026-12-13T00:00:00Z	eve	closes o/r#61	Other 62$"
has "related, news under one issue and no list under the next: a note says what was not listed" "$o" "^note	GitHub did not list the pull requests that close o/r#63$"
is "related, news under one issue and no list under the next: verdict" "$(verdict "$o")" "VERDICT: 1 issue(s) or pull request(s) around o/r#60 are news since 2026-12-10T00:00:00Z"
o="$(GH_CANNED="$S/gh/null" ghc related o/r 9 lib/ --since "$SINCE" 2>/dev/null)"; is "related, a search that answers with no list: exit" "$?" 3
is "related, a search that answers with no list: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and the pull requests merged into o/r since 2026-12-10T00:00:00Z could not be read past the first 0 (GitHub printed no list of them))"
o="$(GH_CANNED="$S/gh/loop" ghc related o/r 9 lib/ --since "$SINCE" 2>/dev/null)"; is "related, more merged pull requests than it reads, and no news: exit" "$?" 3
is "related, more merged pull requests than it reads, and no news: a pull request listed on every page is counted once" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and only 1 of the 700 pull requests merged since then were read)"
is "related: it reads ten pages of the search and stops" "$(grep -c '^api.graphql search' "$S/gh/loop/asked")" 10
o="$(GH_CANNED="$S/gh/cut" ghc related o/r 9 lib/ --since "$SINCE" 2>/dev/null)"; is "related, files that could not all be read, and no news: exit" "$?" 3
is "related, files that could not all be read, and no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and only 120 of the 150 files of o/r#26 were read, and none of those is one this work changes or relies on)"
o="$(GH_CANNED="$S/gh/notime" ghc related o/r 9 lib/ --since "$SINCE" 2>/dev/null)"; is "related, a merged pull request with no time, and no news: exit" "$?" 3
is "related, a merged pull request with no time, and no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and o/r#41 is listed as merged with no time, and was not read)"
o="$(GH_CANNED="$S/gh/nullnode" ghc related o/r 9 lib/ --since "$SINCE" 2>/dev/null)"; is "related, a list of merged pull requests that holds a null, and no news: exit" "$?" 3
is "related, a list that holds a null: the null is not counted as read" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and only 1 of the 2 pull requests merged since then were read)"
# A later call that gh fails does not withhold the news read before it
o="$(GH_CANNED="$S/gh/badsearch" ghc related o/r 7 --since "$SINCE")"; is "related, news and then a search gh cannot read: exit" "$?" 1
has "related, news and then a search gh cannot read: the news is printed" "$o" "^also	o/r#12	open since 2026-12-13T00:00:00Z	eve	closes o/r#3	Other 12$"
has "related, news and then a search gh cannot read: a note says what was not read" "$o" "^note	the pull requests merged into o/r since 2026-12-10T00:00:00Z could not be read past the first 0 \(gh api graphql failed: gh: Bad Gateway \(HTTP 502\)\)$"
o="$(GH_CANNED="$S/gh/badfiles" ghc related o/r 7 --since "$SINCE")"; is "related, news and then its own files gh cannot read: exit" "$?" 1
has "related, news and then its own files gh cannot read: a note says what was not read" "$o" "^note	the files o/r#7 changes could not be read \(gh api repos/o/r/pulls/7/files\?per_page=100 failed: gh: Bad Gateway \(HTTP 502\)\)$"
o="$(GH_CANNED="$S/gh/badmerged" ghc related o/r 9 lib/ --since "$SINCE" 2>/dev/null)"; is "related, a merged pull request's files gh cannot read, and no news: exit" "$?" 3
is "related, a merged pull request's files gh cannot read, and no news: it could not tell" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and the files of o/r#26 could not all be read (gh api repos/o/r/pulls/26/files?per_page=100 failed: gh: Bad Gateway (HTTP 502)), and none of those read is one this work changes or relies on)"
# Of a list that fails on a later page, the pages gh had printed are read
o="$(GH_CANNED="$S/gh/somefiles" ghc related o/r 67 --since "$SINCE")"; is "related, its own files fail after their first page, and a merged pull request changes one of that page: exit" "$?" 1
has "related, its own files fail after their first page: the files that were read are looked for" "$o" "^touches	o/r#20	merged 2026-12-19T00:00:00Z	eve	src/a.py	Other 20$"
has "related, its own files fail after their first page: a note says how far they were read" "$o" "^note	the files o/r#67 changes could not be read past the first 2 \(gh api repos/o/r/pulls/67/files\?per_page=100 failed: gh: Bad Gateway \(HTTP 502\)\)$"
o="$(GH_CANNED="$S/gh/somemerged" ghc related o/r 9 lib/ --since "$SINCE")"; is "related, a merged pull request's files fail after their first page, which holds a file the work relies on: exit" "$?" 1
has "related, a merged pull request's files fail after their first page: the file on that page is found" "$o" "^relied-on	o/r#26	merged 2026-12-22T00:00:00Z	eve	lib/found.py	Other 26$"
o="$(GH_CANNED="$S/gh/pagetwo" ghc related o/r 9 lib/ --since "$SINCE")"; is "related, a search that fails on its second page, after news on the first: exit" "$?" 1
has "related, a search that fails on its second page: the first page's news is printed" "$o" "^relied-on	o/r#23	merged 2026-12-21T00:00:00Z	eve	lib/dep.py	Other 23$"
has "related, a search that fails on its second page: a note says how far it was read" "$o" "^note	the pull requests merged into o/r since 2026-12-10T00:00:00Z could not be read past the first 1 \(gh api graphql failed: gh: Bad Gateway \(HTTP 502\)\)$"
# The same two lists when the page that was read holds no news: nothing was found, and that is no answer
o="$(GH_CANNED="$S/gh/somefilesquiet" ghc related o/r 67 --since "$SINCE" 2>/dev/null)"; is "related, its own files fail after their first page, and no merged pull request changes one of that page: it cannot tell" "$?" 3
is "related, its own files fail after their first page, and no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#67 since 2026-12-10T00:00:00Z, and the files o/r#67 changes could not be read past the first 2 (gh api repos/o/r/pulls/67/files?per_page=100 failed: gh: Bad Gateway (HTTP 502)))"
o="$(GH_CANNED="$S/gh/pagetwoquiet" ghc related o/r 9 lib/ --since "$SINCE" 2>/dev/null)"; is "related, a search that fails on its second page, after a first with no news: it cannot tell" "$?" 3
is "related, a search that fails on its second page, after a first with no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and the pull requests merged into o/r since 2026-12-10T00:00:00Z could not be read past the first 1 (gh api graphql failed: gh: Bad Gateway (HTTP 502)))"
# A thing with no time is not "no news"
o="$(ghc related o/r 45 --since "$SINCE" 2>/dev/null)"; is "related, a closing pull request that carries no time: exit" "$?" 3
is "related, a closing pull request that carries no time: it could not tell" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#45 since 2026-12-10T00:00:00Z, and o/r#46, which closes o/r#45, carries no time)"
o="$(ghc related o/r 64 --since "$SINCE" 2>/dev/null)"; is "related, closing pull requests that are merged, and closed, with no time of either: exit" "$?" 3
has "related, a closing pull request that is merged with no time of the merge: it is not called open" "$o" "^also	o/r#65	merged, at a time GitHub did not give	eve	closes o/r#64	Other 65$"
has "related, a closing pull request that is closed with no time of the closing: it is not called open" "$o" "^also	o/r#66	closed, at a time GitHub did not give	eve	closes o/r#64	Other 66$"
is "related, closing pull requests that are merged, and closed, with no time of either: it could not tell" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#64 since 2026-12-10T00:00:00Z, and o/r#65, which closes o/r#64, is merged with no time of that; and o/r#66, which closes o/r#64, is closed with no time of that)"
o="$(ghc related o/r 47 --since "$SINCE" 2>/dev/null)"; is "related, an issue that is closed with no time of its closing: exit" "$?" 3
is "related, an issue that is closed with no time of its closing: it could not tell" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#47 since 2026-12-10T00:00:00Z, and o/r#47 is closed with no time of its closing)"
o="$(ghc related o/r 37 --since "$SINCE" 2>/dev/null)"; is "related, a pull request whose own files were not all read, and no news: exit" "$?" 3
has "related, a pull request whose own files were not all read: says how many" "$(verdict "$o")" "and only 2 of the 3100 files o/r#37 changes were read"
o="$(ghc related o/r 99 --since "$SINCE" 2>/dev/null)"; is "related, an answer with an error in it: exit" "$?" 3
has "related, an answer with an error in it: GitHub's words" "$(verdict "$o")" "^VERDICT: error \(GitHub answered a query with an error: Could not resolve to an issue or pull request with the number of 99\.\)$"
o="$(ghc related o/r 5 --since "$SINCE" 2>/dev/null)"; is "related, a call gh fails: exit" "$?" 3
has "related, a call gh fails: the verdict names the call" "$(verdict "$o")" "^VERDICT: error \(gh api graphql failed: gh: Not Found \(HTTP 404\)\)$"
o="$(ghc related o/r 7 2>/dev/null)"; is "related, no --since: exit" "$?" 3
has "related, no --since: the verdict says it is the usage" "$(verdict "$o")" "^VERDICT: error \(usage: related OWNER/REPO NUMBER --since TIME"

# --- base and rules: where git would push a branch, a remote pushed to at other addresses, a branch set to merge from two, a copy
# --- that cannot be stored here, a name of a remote's branch with something after it, and links among the instruction files
mkdir "$S/n"; NR="$S/n/remote.git"; NO="$S/n/other"
git init -q --bare "$NR"; git -C "$NR" symbolic-ref HEAD refs/heads/main
git init -q "$NO"; git -C "$NO" symbolic-ref HEAD refs/heads/main; git -C "$NO" remote add origin "$NR"
mkdir "$NO/docs" "$NO/docs/rules" "$NO/.github"
printf 'one\n' > "$NO/a.txt"; printf 'rules\n' > "$NO/real.md"; printf 'more\n' > "$NO/real2.md"; printf 'r\n' > "$NO/docs/rules/r.md"
ln -s real.md "$NO/CLAUDE.md"; ln -s docs/hop.md "$NO/RULES.md"; ln -s ../real2.md "$NO/docs/hop.md"; ln -s ../docs/rules "$NO/.github/rules"
ln -s /etc/hosts "$NO/.github/absolute"; ln -s ../../elsewhere.md "$NO/.github/above"; ln -s loop-b "$NO/loop-a"; ln -s loop-a "$NO/loop-b"
printf 'c\n' > "$NO/:colon.md"; printf 'd\n' > "$NO/-dash.md"
# A repository inside this one, committed as a submodule is: the commit it is at, and none of its files.
git init -q "$NO/sub"; printf 's\n' > "$NO/sub/s.txt"; commit "$NO/sub" 2026-12-01T09:00:00Z "sub"; git -C "$NO" add sub 2>/dev/null   # git warns that it is no submodule in full
commit "$NO" 2026-12-01T10:00:00Z "start"; g -C "$NO" push -q origin main; N1="$(git -C "$NO" rev-parse HEAD)"
# Each checkout has a branch of its own name, since a branch of that name on the base's remote is always asked for.
mine5() { git clone -q "$NR" "$S/n/$1"; git -C "$S/n/$1" checkout -q -b "$1"; printf 'mine\n' > "$S/n/$1/m.txt"; commit "$S/n/$1" 2026-12-02T10:00:00Z "my work"; }
theirs() { # theirs NAME ADDRESS REF: someone else adds a commit to the branch NAME of the checkout NAME, and pushes it to REF at ADDRESS
  local c; c="$(mktemp -d "$S/n/theirs.XXXXXX")"; git init -q "$c"; git -C "$c" fetch -q "$S/n/$1" "$1"; git -C "$c" checkout -q --detach FETCH_HEAD
  printf 'x\n' > "$c/x.txt"; WHO="Someone Else" commit "$c" 2026-12-09T10:00:00Z "theirs"; g -C "$c" push -q -f "$2" "HEAD:$3"; }
nb() { python3 "$C" base "$S/n/$1" "${2:-origin/main}" "$1"; }
# A push setting of the remote renames the branch: its copy is under the other name, whatever the remote is set to fetch.
mine5 ren; git -C "$S/n/ren" config remote.origin.push 'refs/heads/*:refs/heads/me/*'; theirs ren "$NR" refs/heads/me/ren
is "a push setting that renames the branch: git names the ref a push goes to, and no remote" "$(git -C "$S/n/ren" for-each-ref --format='%(push:remotename)|%(push:remoteref)' refs/heads/ren)" "|refs/heads/me/ren"
o="$(nb ren)"; is "someone pushed to the name a push setting gives the branch: exit" "$?" 1
is "someone pushed to the name a push setting gives the branch: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/me/ren that ren lacks"
git -C "$S/n/ren" update-ref -d refs/remotes/origin/me/ren; git -C "$S/n/ren" remote set-branches origin main
is "with the remote set to fetch one branch only, git's %(push) names no place" "$(git -C "$S/n/ren" for-each-ref --format='%(push)' refs/heads/ren)" ""
o="$(nb ren)"; is "the renamed copy is read all the same when the remote is set to fetch one branch only" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/me/ren that ren lacks"
git -C "$NR" update-ref -d refs/heads/me/ren
o="$(nb ren)"; is "the renamed copy, which this checkout has a record of, was deleted there: exit" "$?" 1
is "the renamed copy, which this checkout has a record of, was deleted there: it is gone" "$(verdict "$o")" "VERDICT: origin/me/ren is gone from its remote"
# No setting names where a push goes: git pushes to the one remote there is, or else to origin.
git init -q --bare "$S/n/fork.git"; mine5 tri; git -C "$S/n/tri" remote rename origin upstream 2>/dev/null; git -C "$S/n/tri" remote add origin "$S/n/fork.git"
theirs tri "$S/n/fork.git" refs/heads/tri
is "with two remotes and no setting, git would push to the one named origin" "$(git -C "$S/n/tri" -c push.default=current for-each-ref --format='%(push)' refs/heads/tri)" "refs/remotes/origin/tri"
o="$(nb tri upstream/main)"; is "someone pushed to the branch on origin, which no setting names and the base is not on: exit" "$?" 1
is "someone pushed to the branch on origin, which no setting names and the base is not on: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/tri that tri lacks"
mine5 sole; git -C "$S/n/sole" remote rename origin upstream 2>/dev/null; git -C "$S/n/sole" config remote.upstream.push 'refs/heads/*:refs/heads/me/*'
git -C "$S/n/sole" remote set-branches upstream main; theirs sole "$NR" refs/heads/me/sole
is "with one remote, whatever its name, git would push to it" "$(g -C "$S/n/sole" push --dry-run --porcelain 2>/dev/null | sed -n 's/^To //p')" "$NR"
o="$(nb sole upstream/main)"; is "someone pushed to the renamed copy on the one remote there is: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on upstream/me/sole that sole lacks"
mine5 own; git -C "$S/n/own" remote add fork "$S/n/fork.git"; g -C "$S/n/own" push -q fork own:other; git -C "$S/n/own" fetch -q fork
git -C "$S/n/own" config branch.own.remote fork; git -C "$S/n/own" config branch.own.merge refs/heads/other; theirs own "$S/n/fork.git" refs/heads/own
is "with no push setting, git would push to the branch's own remote" "$(git -C "$S/n/own" -c push.default=current for-each-ref --format='%(push)' refs/heads/own)" "refs/remotes/fork/own"
o="$(nb own)"; is "someone pushed to the branch's name on its own remote, with no record of it here: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on fork/own that own lacks"
for d in current matching; do
  git -C "$S/n/own" config push.default "$d"; o="$(nb own)"; is "the same with push.default $d" "$(verdict "$o")" "VERDICT: 1 commit(s) on fork/own that own lacks"
done
git -C "$S/n/own" config --unset push.default
# A setting names the remote a push goes to, and a push setting of that remote renames the branch there.
mine5 kit; git -C "$S/n/kit" remote add fork "$S/n/fork.git"; git -C "$S/n/kit" config branch.kit.pushRemote fork
git -C "$S/n/kit" config remote.fork.push 'refs/heads/*:refs/heads/sam/*'; theirs kit "$S/n/fork.git" refs/heads/sam/kit
is "a remote that pushes are set to go to, whose push setting renames the branch: git names both" "$(git -C "$S/n/kit" for-each-ref --format='%(push:remotename)|%(push:remoteref)' refs/heads/kit)" "fork|refs/heads/sam/kit"
o="$(nb kit)"; is "someone pushed to the renamed branch on the remote pushes are set to go to: exit" "$?" 1
is "someone pushed to the renamed branch on the remote pushes are set to go to: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on fork/sam/kit that kit lacks"
# An upstream that the branch's own settings name and this checkout keeps no record of, as in a clone of one branch:
# deleted on the remote, it is gone.
mine5 lone; git -C "$S/n/lone" remote set-branches origin main; g -C "$S/n/lone" push -q -u origin lone
git -C "$S/n/lone" rev-parse --verify --quiet refs/remotes/origin/lone >/dev/null; is "a push from a checkout set to fetch one branch only leaves no record of the branch pushed" "$?" 1
is "a push from a checkout set to fetch one branch only: git's %(upstream) names nothing, and the branch's own settings name it" "$(git -C "$S/n/lone" for-each-ref --format='%(upstream)|%(upstream:remoteref)|' refs/heads/lone)$(git -C "$S/n/lone" config branch.lone.remote) $(git -C "$S/n/lone" config branch.lone.merge)" "||origin refs/heads/lone"
git -C "$NR" update-ref -d refs/heads/lone
o="$(nb lone)"; is "an upstream that this checkout has no record of, deleted on the remote: exit" "$?" 1
is "an upstream that this checkout has no record of, deleted on the remote: it is gone" "$(verdict "$o")" "VERDICT: origin/lone is gone from its remote"
# An upstream that is a tag on the remote is read by its own name there.
mine5 tagged; g -C "$S/n/tagged" push -q origin tagged:refs/tags/v1; git -C "$S/n/tagged" config branch.tagged.remote origin; git -C "$S/n/tagged" config branch.tagged.merge refs/tags/v1
theirs tagged "$NR" refs/tags/v1
o="$(nb tagged)"; is "someone moved the tag a branch has as its upstream: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on tagged's upstream that tagged lacks"
git -C "$S/n/tagged" config --add branch.tagged.merge refs/tags/v1
o="$(nb tagged)"; is "a ref to merge from that is set twice is read once" "$(grep -c '^pushed	' <<<"$o")" 1
# The folder the run's own refs go in cannot be written: what is read through one cannot be read, and the run says so.
# (The one who can write anywhere is not stopped by the folder's mode, so the case is not run as that one.)
if [[ "$(id -u)" -ne 0 ]]; then
  mkdir -p "$S/n/tagged/.git/refs/catch-up-check"; chmod 555 "$S/n/tagged/.git/refs/catch-up-check"
  o="$(nb tagged 2>/dev/null)"; is "a folder for the run's own refs that cannot be written: it cannot tell" "$?" 3
  has "a folder for the run's own refs that cannot be written: a note says what could not be read" "$o" "^note	tagged's upstream, origin refs/tags/v1, could not be read \(git fetch of refs/tags/v1 from origin failed, so what was pushed there could not be read: "
  chmod 755 "$S/n/tagged/.git/refs/catch-up-check"
fi
# A branch set to merge from two: git's upstream is the first, and someone may have pushed to either.
mine5 oct; g -C "$S/n/oct" push -q origin oct:one oct:two; git -C "$S/n/oct" fetch -q
git -C "$S/n/oct" config branch.oct.remote origin; git -C "$S/n/oct" config --add branch.oct.merge refs/heads/one; git -C "$S/n/oct" config --add branch.oct.merge refs/heads/two
is "a branch set to merge from two: git names the first as its upstream" "$(git -C "$S/n/oct" for-each-ref --format='%(upstream)' refs/heads/oct)" "refs/remotes/origin/one"
theirs oct "$NR" refs/heads/one
o="$(nb oct)"; is "someone pushed to the first of the two a branch is set to merge from: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/one that oct lacks"
has "the second of the two is read as well" "$o" "^pushed	origin refs/heads/two	0	commit\(s\) there that oct lacks$"
# A leftover ref of this script's kind with a number too large to be a process: the run deletes it and goes on.
git -C "$S/n/oct" update-ref refs/catch-up-check/99999999999999999999999-abcdef12 HEAD
o="$(nb oct)"; is "a leftover ref with a number too large to be a process: the run goes on" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/one that oct lacks"
is "a leftover ref with a number too large to be a process: it is deleted" "$(git -C "$S/n/oct" for-each-ref refs/catch-up-check | wc -l | tr -d ' ')" 0
# A ref of the very name this script keeps its own under is in the way of them. No run of this script made it, so it is
# left, and the note says what is in the way, which git's own words for it do not.
git -C "$S/n/oct" update-ref refs/catch-up-check HEAD
o="$(nb oct)"; is "a ref in the way of this script's own, beside a copy that is ahead: exit" "$?" 1
has "a ref in the way of this script's own: the note names it" "$o" "^note	oct's upstream, origin refs/heads/two, could not be read \(a ref named refs/catch-up-check is in the way of the ref this run fetches into, and no run of this script made it, so it is left as it is: git update-ref -d refs/catch-up-check deletes it\)$"
is "a ref in the way of this script's own: it is left" "$(git -C "$S/n/oct" for-each-ref --format='%(refname)' refs/catch-up-check)" "refs/catch-up-check"
git -C "$S/n/oct" update-ref -d refs/catch-up-check
# A run stopped by a signal between its fetch and its delete leaves its ref. The next run of base deletes it, whatever that run fetches.
mkdir "$S/n/stop" "$S/n/slowfork" "$S/n/slowown" "$S/n/lock"
printf '#!/bin/sh\n"%s" "$@"; code=$?\ncase " $* " in *" fetch "*refs/catch-up-check/*) kill -TERM "$PPID"; sleep 1 ;; esac\nexit "$code"\n' "$(command -v git)" > "$S/n/stop/git"
printf '#!/bin/sh\ncase " $* " in *" fetch "*" fork "*) exec sleep 30 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$S/n/slowfork/git"
printf '#!/bin/sh\ncase " $* " in *" fetch "*refs/catch-up-check/*) exec sleep 30 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$S/n/slowown/git"
cat > "$S/n/lock/git" <<'SHEOF'
#!/bin/sh
case " $* " in *" fetch "*) echo fetch >> "$FETCHES"
  [ "$(wc -l < "$FETCHES")" -gt "$LOSES" ] || { echo "error: cannot lock ref 'refs/remotes/origin/main': is at 1111 but expected 2222" >&2; exit 1; } ;; esac
exec "$REAL_GIT" "$@"
SHEOF
chmod +x "$S/n/stop/git" "$S/n/slowfork/git" "$S/n/slowown/git" "$S/n/lock/git"
( PATH="$S/n/stop:$PATH" python3 "$C" base "$S/n/oct" origin/main oct; exit "$?" ) >/dev/null 2>&1; is "a run stopped by a signal after its fetch into a ref of its own: it ends by the signal" "$?" 143
is "a run stopped by a signal after its fetch into a ref of its own: the ref is left" "$(git -C "$S/n/oct" for-each-ref refs/catch-up-check | wc -l | tr -d ' ')" 1
python3 "$C" base "$S/n/oct" origin/main main >/dev/null 2>&1
is "the next run of base deletes the ref, though it fetches into none of its own" "$(git -C "$S/n/oct" for-each-ref refs/catch-up-check | wc -l | tr -d ' ')" 0
# A fetch that never ends, into a ref of the run's own and from a remote other than the base's: a note, and the rest is printed.
o="$(PATH="$S/n/slowown:$PATH" python3 "$C" base "$S/n/oct" origin/main oct --fetch-timeout 1)"; is "a fetch into the run's own ref that never ends, beside a copy that is ahead: exit" "$?" 1
has "a fetch into the run's own ref that never ends: a note says what could not be read" "$o" "^note	oct's upstream, origin refs/heads/two, could not be read \(git fetch origin did not finish in 1 seconds, "
is "a fetch into the run's own ref that never ends: the ref is not left" "$(git -C "$S/n/oct" for-each-ref refs/catch-up-check | wc -l | tr -d ' ')" 0
o="$(PATH="$S/n/slowfork:$PATH" python3 "$C" base "$S/n/own" origin/main own --fetch-timeout 1 2>/dev/null)"; is "a remote other than the base's that never answers, and nothing else moved: it cannot tell" "$?" 3
has "a remote other than the base's that never answers: what the base shows is printed" "$o" "^behind	0	"
has "a remote other than the base's that never answers: a note says what is not compared" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork did not finish in 1 seconds, "
# Two fetches of one branch at once: git refuses the one that loses, and that one is made once more.
o="$(REAL_GIT="$(command -v git)" FETCHES="$S/n/lock/once" LOSES=1 PATH="$S/n/lock:$PATH" python3 "$C" rules "$S/n/oct" origin/main --since "$N1")"; is "a fetch that loses to another fetch of the same branch: exit" "$?" 0
is "a fetch that loses to another fetch of the same branch is made once more" "$(wc -l < "$S/n/lock/once" | tr -d ' ')" 2
o="$(REAL_GIT="$(command -v git)" FETCHES="$S/n/lock/twice" LOSES=2 PATH="$S/n/lock:$PATH" python3 "$C" rules "$S/n/oct" origin/main --since "$N1" 2>/dev/null)"; is "a fetch that loses twice: it cannot tell" "$?" 3
is "a fetch that loses twice is not made a third time" "$(wc -l < "$S/n/lock/twice" | tr -d ' ')" 2
has "a fetch that loses twice: git's words are the reason" "$(verdict "$o")" "^VERDICT: error \(git fetch origin failed, so what this checkout knows of origin may be stale: error: cannot lock ref "
# A name of a remote's branch with something after it moves with every fetch as the name alone does.
is "the branch this checkout was on before, and its upstream, as git reads them" "$(git -C "$S/n/oct" rev-parse --symbolic-full-name '@{-1}' '@{-1}@{u}' | tr '\n' ' ')" "refs/heads/main refs/remotes/origin/main "
for moved in '@{upstream}' '@{u}' '@{upstream}~0' 'oct@{u}^0' '@{u}^{commit}' 'oct@{upstream}@{0}' '@{-1}@{u}~0' 'origin/main@{0}' 'origin/main^{/start}' 'origin/main:a.txt'; do
  o="$(python3 "$C" base "$S/n/oct" origin/main oct --since "$moved" 2>/dev/null)"; is "--since $moved, a remote's branch with something after it: exit" "$?" 3
  has "--since $moved: refused as a name that every fetch moves" "$(verdict "$o")" "^VERDICT: error \(usage: --since .* names a remote's branch, which every fetch moves"
done
for kept in 'oct~0' 'HEAD^{commit}' "$N1^0" 'oct@{0}'; do
  o="$(python3 "$C" base "$S/n/oct" origin/main oct --since "$kept")"; has "--since $kept, a name of this checkout's own with something after it, is taken" "$o" "^since	[0-9a-f]{40}	the commit given"
done
# A remote pushed to at another address than it is fetched from: the copy at each address pushed to is read, whether
# the fetch found the branch or not, and whether this checkout has a record of it or not.
for n in 1 2 3 4; do git init -q --bare "$S/n/push$n.git"; done
mine5 both; g -C "$S/n/both" push -q origin both; git -C "$S/n/both" config remote.origin.pushurl "$S/n/push1.git"; g -C "$S/n/both" push -q origin both
theirs both "$S/n/push1.git" refs/heads/both
o="$(nb both)"; is "both addresses hold the branch, and someone pushed to the one this checkout pushes to: exit" "$?" 1
has "both addresses hold the branch: the copy where the fetch looks is level" "$o" "^pushed	origin/both	0	commit\(s\) there that both lacks$"
is "both addresses hold the branch: the copy where a push goes is ahead" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/both at the address this checkout pushes to that both lacks"
is "both addresses hold the branch: the address pushed to, which may hold a password, is not printed" "$(grep -cF "$S/n/push1.git" <<<"$o")" 0
mine5 unrec; git -C "$S/n/unrec" config remote.origin.pushurl "$S/n/push2.git"; theirs unrec "$S/n/push2.git" refs/heads/unrec
o="$(nb unrec)"; is "only the address pushed to holds the branch, and this checkout has no record of it: exit" "$?" 1
is "only the address pushed to holds the branch, and this checkout has no record of it: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/unrec at the address this checkout pushes to that unrec lacks"
mine5 none; git -C "$S/n/none" config remote.origin.pushurl "$S/n/push2.git"
o="$(nb none)"; is "no address holds the branch, and this checkout has no record of it: exit" "$?" 0
hasnt "no address holds the branch, and this checkout has no record of it: nothing calls it gone" "$o" "is gone"
has "no address holds the branch, and this checkout has no record of it: a note says it has no copy" "$o" "^note	none has no copy on a remote: origin has no branch of that name, and this checkout knows of none elsewhere$"
git -C "$S/n/none" config remote.origin.pushurl "$S/n/no-such.git"
o="$(nb none 2>/dev/null)"; is "an address pushed to that cannot be read, for a branch this checkout has no record of: it cannot tell" "$?" 3
has "an address pushed to that cannot be read, for a branch this checkout has no record of: verdict" "$(verdict "$o")" "^VERDICT: error \(nothing was found to have moved, and origin/none is not at the address this checkout fetches from, and origin/none at the address this checkout pushes to could not be read "
mine5 twice; git -C "$S/n/twice" config remote.origin.pushurl "$S/n/push3.git"; git -C "$S/n/twice" config --add remote.origin.pushurl "$S/n/push4.git"
g -C "$S/n/twice" push -q origin twice; theirs twice "$S/n/push4.git" refs/heads/twice
o="$(nb twice)"; is "two addresses pushed to, the first level and the second ahead: exit" "$?" 1
has "two addresses pushed to: the first is compared" "$o" "^pushed	origin/twice at address 1 of the 2 this checkout pushes to	0	commit\(s\) there that twice lacks$"
is "two addresses pushed to: the second is compared too, and is the verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/twice at address 2 of the 2 this checkout pushes to that twice lacks"
g -C "$S/n/twice" push -q -f "$S/n/push4.git" twice; git -C "$S/n/twice" config --replace-all remote.origin.pushurl "$S/n/no-such.git" 'push4\.git$'
o="$(nb twice 2>/dev/null)"; is "two addresses pushed to, the first level and the second not to be read: it cannot tell" "$?" 3
has "two addresses pushed to, one not to be read: the other is compared" "$o" "^pushed	origin/twice at address 1 of the 2 this checkout pushes to	0	commit"
has "two addresses pushed to, one not to be read: a note says which" "$o" "^note	origin/twice is not at the address this checkout fetches from, and origin/twice at address 2 of the 2 this checkout pushes to could not be read \(git fetch of refs/heads/twice from that address failed, "
hasnt "two addresses pushed to, one not to be read: nothing calls the branch gone" "$o" "is gone"
is "two addresses pushed to, one not to be read: no address is printed" "$(grep -cF -e "$S/n/no-such.git" -e "$S/n/push3.git" <<<"$o")" 0
git -C "$S/n/twice" config --replace-all remote.origin.pushurl "$S/n/push4.git" 'no-such\.git$'; git -C "$S/n/push3.git" update-ref -d refs/heads/twice
o="$(nb twice)"; is "one of two addresses pushed to still holds the branch: it is not gone" "$(verdict "$o")" "$(still twice)"
git -C "$S/n/push4.git" update-ref -d refs/heads/twice
o="$(nb twice)"; is "no address holds a branch this checkout has a record of: it is gone" "$(verdict "$o")" "VERDICT: origin/twice is gone from its remote"
# An address that a push setting names is read where a push to it goes, which url.<base>.pushInsteadOf may make another place.
git init -q --bare "$S/n/real-fork.git"; mine5 re; git -C "$S/n/re" config branch.re.pushRemote "$S/n/written.git"
git -C "$S/n/re" config "url.$S/n/shorter.git.pushInsteadOf" "$S/n/writ"; git -C "$S/n/re" config "url.$S/n/real-fork.git.pushInsteadOf" "$S/n/written.git"
theirs re "$S/n/real-fork.git" refs/heads/re
is "an address that pushes are set to go to, rewritten for a push: git pushes to the longest match's place" "$(g -C "$S/n/re" push --dry-run --porcelain 2>&1 | sed -n 's/^To //p')" "$S/n/real-fork.git"
o="$(nb re)"; is "someone pushed to the place an address is rewritten to for a push: exit" "$?" 1
is "someone pushed to the place an address is rewritten to for a push: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on the address re is set to be pushed to that re lacks"
is "an address rewritten for a push: neither address is printed" "$(grep -cF -e "$S/n/written.git" -e "$S/n/real-fork.git" <<<"$o")" 0
# A push setting of the remote, in each form git pushes the branch by: its short name, its full one, HEAD while it is
# checked out, one * on each side, and a place with no refs/ before it. Git's own %(push:remoteref) names the place
# for some of the forms only, so the script reads the settings.
mine5 form; theirs form "$NR" refs/heads/me/form; named=""
for value in 'form:me/form' 'form:refs/heads/me/form' 'heads/form:me/form' 'refs/heads/form:me/form' '+refs/heads/form:refs/heads/me/form' 'HEAD:refs/heads/me/form' '@:me/form' 'refs/heads/f*m:refs/heads/me/f*m'; do
  git -C "$S/n/form" config --replace-all remote.origin.push "$value"
  is "a push setting $value: git would push the branch to the other name" "$(g -C "$S/n/form" push --dry-run --porcelain 2>/dev/null | grep -c ':refs/heads/me/form	')" 1
  named+="[$(git -C "$S/n/form" for-each-ref --format='%(push:remoteref)' refs/heads/form)]"
  o="$(nb form)"; is "a push setting $value: the copy under the other name is read" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/me/form that form lacks"
done
is "git names the place a push setting gives only when the setting spells the branch out in full" "$named" "[][][][me/form][refs/heads/me/form][][][refs/heads/me/form]"
# HEAD in a push setting is the branch only while the checkout is on it.
git -C "$S/n/form" config --replace-all remote.origin.push 'HEAD:refs/heads/me/form'; git -C "$S/n/form" checkout -q --detach
o="$(nb form)"; is "a push setting that names HEAD, in a checkout that is on no branch: the other name is not asked for" "$(verdict "$o")" "$(still form)"
git -C "$S/n/form" checkout -q form
# A place outside refs/heads/ is no branch: what a review system takes under refs/for/ is not asked for as a branch of that name.
git -C "$S/n/form" config --replace-all remote.origin.push 'refs/heads/*:refs/for/*'; theirs form "$NR" refs/heads/refs/for/form
o="$(nb form)"; is "a push setting that sends the branch outside refs/heads/: no branch is asked for by that place's name" "$(verdict "$o")" "$(still form)"
# A setting that names what to push by something after a name is one the script cannot read, and it says so.
git -C "$S/n/form" config --replace-all remote.origin.push 'form~0:refs/heads/me/form'
o="$(nb form 2>/dev/null)"; is "a push setting that cannot be read, and nothing else moved: it cannot tell" "$?" 3
has "a push setting that cannot be read: a note names it" "$o" "^note	a push setting of the remote form is pushed to is one this script cannot read \(form~0:refs/heads/me/form\), so a copy of form that it writes under another name is not compared$"
git -C "$S/n/form" config --add remote.origin.push 'form:me/form'
o="$(nb form)"; is "a push setting that cannot be read, beside one that can and a copy that is ahead: exit" "$?" 1
is "a push setting that cannot be read, beside one that can: what was found is the verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/me/form that form lacks"
# Two push settings fit the branch: git pushes by both, and each place is read.
mine5 duo; git -C "$S/n/duo" config --add remote.origin.push 'refs/heads/duo:refs/heads/duo-a'; git -C "$S/n/duo" config --add remote.origin.push 'duo:duo-b'
g -C "$S/n/duo" push -q origin; theirs duo "$NR" refs/heads/duo-b
is "two push settings that fit the branch: git names the first place only" "$(git -C "$S/n/duo" for-each-ref --format='%(push:remoteref)' refs/heads/duo)" "refs/heads/duo-a"
o="$(nb duo)"; is "someone pushed to the second of two places a branch is pushed to: exit" "$?" 1
has "two places a branch is pushed to: the first is compared" "$o" "^pushed	origin/duo-a	0	commit\(s\) there that duo lacks$"
is "two places a branch is pushed to: the second is compared too, and is the verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/duo-b that duo lacks"
# A mirror: a fetch of the remote's address is rewritten to the mirror (url.<mirror>.insteadOf), and a push goes to the
# repository itself (url.<itself>.pushInsteadOf). Someone's push is at the repository, and the mirror does not have it yet.
git clone -q --mirror "$NR" "$S/n/mirror.git"; mine5 mir
git -C "$S/n/mir" config "url.$S/n/mirror.git.insteadOf" "$NR"; git -C "$S/n/mir" config "url.$NR.pushInsteadOf" "$NR"
is "a mirror: git fetches from the mirror and pushes to the repository" "$(git -C "$S/n/mir" remote get-url origin) $(git -C "$S/n/mir" remote get-url --push origin)" "$S/n/mirror.git $NR"
theirs mir "$NR" refs/heads/mir
o="$(nb mir)"; is "someone pushed to the repository a mirror copies, and the mirror lacks the branch: exit" "$?" 1
is "someone pushed to the repository a mirror copies: the repository is read, and not the mirror a second time" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/mir at the address this checkout pushes to that mir lacks"
is "a mirror: neither address is printed" "$(grep -cF -e "$S/n/mirror.git" -e "$NR" <<<"$o")" 0
# The same for an address that pushes of the branch are set to go to, and that is no remote's name.
git clone -q --mirror "$S/n/fork.git" "$S/n/fork-mirror.git"; mine5 mir2; git -C "$S/n/mir2" config branch.mir2.pushRemote "$S/n/fork.git"
git -C "$S/n/mir2" config "url.$S/n/fork-mirror.git.insteadOf" "$S/n/fork.git"; git -C "$S/n/mir2" config "url.$S/n/fork.git.pushInsteadOf" "$S/n/fork.git"
theirs mir2 "$S/n/fork.git" refs/heads/mir2
is "an address that pushes go to, which a fetch would read a mirror for: git pushes to the address itself" "$(g -C "$S/n/mir2" push --dry-run --porcelain 2>&1 | sed -n 's/^To //p')" "$S/n/fork.git"
o="$(nb mir2)"; is "someone pushed to an address that pushes go to, which a fetch would read a mirror for: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on the address mir2 is set to be pushed to that mir2 lacks"
# With no pushInsteadOf setting that fits, git rewrites a push to an address by insteadOf, and that place is read.
mine5 mir3; git -C "$S/n/mir3" config branch.mir3.pushRemote "short:fork"; git -C "$S/n/mir3" config "url.$S/n/fork.git.insteadOf" "short:fork"
theirs mir3 "$S/n/fork.git" refs/heads/mir3
is "an address that pushes go to, rewritten by insteadOf alone: git pushes to the place it is rewritten to" "$(g -C "$S/n/mir3" push --dry-run --porcelain 2>&1 | sed -n 's/^To //p')" "$S/n/fork.git"
o="$(nb mir3)"; is "someone pushed to the place insteadOf rewrites a push address to: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on the address mir3 is set to be pushed to that mir3 lacks"
# And when the address is the branch's own remote, with the branch's name there as its upstream: the one ref is read
# where a fetch of the address goes, as its upstream, and where a push to the address goes.
mine5 mir4; g -C "$S/n/mir4" push -q "$S/n/fork.git" mir4; git -C "$S/n/fork-mirror.git" fetch -q "$S/n/fork.git" '+refs/heads/mir4:refs/heads/mir4'
git -C "$S/n/mir4" config branch.mir4.remote "$S/n/fork.git"; git -C "$S/n/mir4" config branch.mir4.merge refs/heads/mir4
git -C "$S/n/mir4" config "url.$S/n/fork-mirror.git.insteadOf" "$S/n/fork.git"; git -C "$S/n/mir4" config "url.$S/n/fork.git.pushInsteadOf" "$S/n/fork.git"
theirs mir4 "$S/n/fork.git" refs/heads/mir4
o="$(nb mir4)"; is "someone pushed to the upstream at an address, which a fetch reads a mirror for: exit" "$?" 1
has "an upstream at an address, which a fetch reads a mirror for: the mirror's copy is level" "$o" "^pushed	refs/heads/mir4 at the address mir4 has as its remote	0	commit\(s\) there that mir4 lacks$"
is "an upstream at an address, which a fetch reads a mirror for: where a push goes is read too, and is the verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on mir4's upstream, where a push to its address goes, that mir4 lacks"
is "an upstream at an address, which a fetch reads a mirror for: no address is printed" "$(grep -cF -e "$S/n/fork.git" -e "$S/n/fork-mirror.git" <<<"$o")" 0
# A branch whose own remote is an address: with no other setting, that is where git pushes it, under its own name.
mine5 addr; g -C "$S/n/addr" push -q "$S/n/fork.git" addr:addr-other
git -C "$S/n/addr" config branch.addr.remote "$S/n/fork.git"; git -C "$S/n/addr" config branch.addr.merge refs/heads/addr-other; git -C "$S/n/addr" config push.default current
theirs addr "$S/n/fork.git" refs/heads/addr
is "a branch whose own remote is an address: git names the address as where a push goes" "$(git -C "$S/n/addr" for-each-ref --format='%(push:remotename)' refs/heads/addr)" "$S/n/fork.git"
o="$(nb addr)"; is "someone pushed to the branch's name at the address it has as its remote: exit" "$?" 1
has "a branch whose own remote is an address: its upstream there is compared" "$o" "^pushed	refs/heads/addr-other at the address addr has as its remote	0	commit\(s\) there that addr lacks$"
is "someone pushed to the branch's name at the address it has as its remote: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on the address addr is set to be pushed to that addr lacks"
# The one ref at the one address, as the branch's upstream and as where a push of it goes, is read once.
git -C "$S/n/addr" config branch.addr.merge refs/heads/addr
o="$(nb addr)"; is "an address that is the upstream and where a push goes: it is read once" "$(grep -c '^pushed	' <<<"$o")" 1
is "an address that is the upstream and where a push goes: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on addr's upstream that addr lacks"
# An upstream that this checkout keeps no copy of is read by its own name, at each address the remote is pushed to as well.
mine5 up; git -C "$S/n/up" remote set-branches origin main; git -C "$S/n/up" config remote.origin.pushurl "$S/n/push1.git"
git -C "$S/n/up" config branch.up.remote origin; git -C "$S/n/up" config branch.up.merge refs/heads/up-other; theirs up "$S/n/push1.git" refs/heads/up-other
o="$(nb up)"; is "an upstream with no copy here, which only the address pushed to holds, and someone pushed there: exit" "$?" 1
is "an upstream with no copy here, at the address pushed to: it is compared, and nothing calls it gone" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin refs/heads/up-other at the address this checkout pushes to that up lacks"
git -C "$S/n/push1.git" update-ref -d refs/heads/up-other
o="$(nb up)"; is "an upstream with no copy here that no address holds: it is gone" "$(verdict "$o")" "VERDICT: up's upstream is gone from its remote"
git -C "$S/n/up" config remote.origin.pushurl "$S/n/no-such.git"
o="$(nb up 2>/dev/null)"; is "an upstream with no copy here, and an address pushed to that cannot be read: it cannot tell" "$?" 3
hasnt "an upstream with no copy here, and an address pushed to that cannot be read: nothing calls it gone" "$o" "is gone"
# A remote with two url values: git fetches from the first and pushes to each, so the second is an address pushed to.
git init -q --bare "$S/n/second.git"; mine5 urls; git -C "$S/n/urls" config --add remote.origin.url "$S/n/second.git"; g -C "$S/n/urls" push -q origin urls
is "a remote with two url values: git pushed the branch to both" "$(git -C "$NR" rev-parse refs/heads/urls) $(git -C "$S/n/second.git" rev-parse refs/heads/urls)" "$(git -C "$S/n/urls" rev-parse urls) $(git -C "$S/n/urls" rev-parse urls)"
theirs urls "$S/n/second.git" refs/heads/urls
is "a remote with two url values: a fetch reads the first, and does not see a push to the second" "$(git -C "$S/n/urls" fetch -q origin && git -C "$S/n/urls" rev-list --count urls..origin/urls)" 0
o="$(nb urls)"; is "someone pushed to the second of a remote's two url values: exit" "$?" 1
has "a remote with two url values: the first, which a fetch reads, is level" "$o" "^pushed	origin/urls	0	commit\(s\) there that urls lacks$"
is "someone pushed to the second of a remote's two url values: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/urls at the address this checkout pushes to that urls lacks"
# An address with a name and a password in it, at a port nothing listens on: none of what git says of the failed fetch
# is printed, since git does not leave a password out of everything it says (see the cases with a stand-in for git below).
mine5 creds; git -C "$S/n/creds" config branch.creds.pushRemote 'http://alice:S3cret@127.0.0.1:9/hidden-path.git'
o="$(python3 "$C" base "$S/n/creds" origin/main creds --fetch-timeout 20 2>&1)"; is "an address with a password that cannot be reached: it cannot tell" "$?" 3
has "an address with a password that cannot be reached: a note says what could not be read" "$o" "^note	refs/heads/creds at the address creds is set to be pushed to could not be read \("
is "an address with a password: its name, its password, and its path are not printed" "$(grep -cE 'alice|S3cret|hidden-path' <<<"$o")" 0
has "an address with a password: the note says that git's words are not printed" "$o" "^note	refs/heads/creds at the address creds is set to be pushed to could not be read \(.*: what git said is not printed, since an address in the settings git reads for this repository may hold a password: the same fetch by hand shows it\)$"
# A branch set to merge from two, the second of which has no copy here: the verdict says which upstream it means.
mine5 pair; g -C "$S/n/pair" push -q origin pair:pair-one pair:pair-two; git -C "$S/n/pair" fetch -q
git -C "$S/n/pair" config branch.pair.remote origin; git -C "$S/n/pair" config --add branch.pair.merge refs/heads/pair-one; git -C "$S/n/pair" config --add branch.pair.merge refs/heads/pair-two
theirs pair "$NR" refs/heads/pair-two
o="$(nb pair)"; is "someone pushed to the second of two a branch is set to merge from: the verdict names it" "$(verdict "$o")" "VERDICT: 1 commit(s) on pair's upstream, origin refs/heads/pair-two, that pair lacks"
git -C "$NR" update-ref -d refs/heads/pair-two
o="$(nb pair)"; is "the second of two a branch is set to merge from is deleted: the verdict names it" "$(verdict "$o")" "VERDICT: pair's upstream, origin refs/heads/pair-two, is gone from its remote"
# One copy cannot be stored here, so each branch is asked for alone, and another copy is gone from the remote: it is found gone.
mine5 fall; git -C "$S/n/fall" update-ref refs/remotes/origin/fall/old HEAD; g -C "$S/n/fall" push -q "$NR" fall:fall
git -C "$S/n/fall" update-ref refs/remotes/origin/fall-up HEAD; git -C "$S/n/fall" config branch.fall.remote origin; git -C "$S/n/fall" config branch.fall.merge refs/heads/fall-up
o="$(nb fall 2>/dev/null)"; is "a copy that cannot be stored here beside one that is gone from the remote: exit" "$?" 1
is "a copy that cannot be stored here beside one that is gone from the remote: the one that is gone is the verdict" "$(verdict "$o")" "VERDICT: origin/fall-up is gone from its remote"
has "a copy that cannot be stored here beside one that is gone from the remote: a note names the first" "$o" "^note	origin/fall could not be fetched, so it is not compared "
# A copy of the branch that git cannot store here, because a branch under its name is in the way: the base is fetched alone.
mine5 clash; git -C "$S/n/clash" update-ref refs/remotes/origin/clash/old HEAD; g -C "$S/n/clash" push -q "$NR" clash:clash
o="$(nb clash 2>/dev/null)"; is "a copy that cannot be stored here, and nothing else moved: it cannot tell" "$?" 3
has "a copy that cannot be stored here: the base is fetched all the same" "$o" "^fetched	origin	main$"
has "a copy that cannot be stored here: a note names it" "$o" "^note	origin/clash could not be fetched, so it is not compared \(git fetch origin failed, "
has "a copy that cannot be stored here, and nothing else moved: verdict" "$(verdict "$o")" "^VERDICT: error \(nothing was found to have moved, and origin/clash could not be fetched, so it is not compared "
# A fetch that does not finish is not asked again: the same wait would follow.
mkdir "$S/n/slow"; printf '#!/bin/sh\ncase " $* " in *" fetch "*) echo fetch >> "%s"; exec sleep 30 ;; esac\nexec "%s" "$@"\n' "$S/n/fetches" "$(command -v git)" > "$S/n/slow/git"
chmod +x "$S/n/slow/git"
o="$(PATH="$S/n/slow:$PATH" python3 "$C" base "$S/n/clash" origin/main clash --fetch-timeout 1 2>/dev/null)"; is "a fetch of the base and a copy that does not finish: exit" "$?" 3
is "a fetch of the base and a copy that does not finish is made once" "$(wc -l < "$S/n/fetches" | tr -d ' ')" 1
# The base moves: the files behind two links change, and a copy that cannot be stored no longer withholds what the base shows.
printf 'more, changed\n' > "$NO/real2.md"; printf 'r, changed\n' > "$NO/docs/rules/r.md"; printf 'c, changed\n' > "$NO/:colon.md"; printf 'd, changed\n' > "$NO/-dash.md"
printf 's, changed\n' > "$NO/sub/s.txt"; commit "$NO/sub" 2026-12-08T09:00:00Z "sub moved"
WHO="Someone Else" commit "$NO" 2026-12-08T10:00:00Z "the linked rules changed"; g -C "$NO" push -q origin main; N2="$(git -C "$NO" rev-parse HEAD)"
o="$(nb clash 2>&1)"; is "a copy that cannot be stored here, and the base moved: exit" "$?" 1
is "a copy that cannot be stored here, and the base moved: what the base shows is the verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) reached origin/main since then"
has "a copy that cannot be stored here, and the base moved: a note names the copy" "$o" "^note	origin/clash could not be fetched, so it is not compared "
# A link among the instruction files is one more name for what it points at: a change to that is a change to the instructions.
nr() { python3 "$C" rules "$S/n/both" origin/main "$@"; }
o="$(nr --since "$N1")"; is "rules, a folder under .github is a link, and a file behind it changed: exit" "$?" 1
has "rules, a folder that is a link: the file behind it is to be read again" "$o" "^reread	docs/rules/r.md$"
has "rules, a folder that is a link: a note names the link that was followed" "$o" "^note	.github/rules is a link to docs/rules, which is compared as well$"
has "rules, a link whose file did not change is named too" "$o" "^note	CLAUDE.md is a link to real.md, which is compared as well$"
hasnt "rules, a file behind a link that nobody named is not compared" "$o" "real2.md"
has "rules, a link that points outside the repository by a full path: a note, and nothing is compared for it" "$o" "^note	.github/absolute is a link to /etc/hosts, outside the repository: what is there is not on origin/main, and is not compared$"
has "rules, a link that points above the top of the repository: a note" "$o" "^note	.github/above is a link to ../../elsewhere.md, outside the repository: what is there is not on origin/main, and is not compared$"
o="$(nr --since "$N1" RULES.md)"; has "rules, a PATH that is a link to a link: what the second points at is to be read again" "$o" "^reread	real2.md$"
has "rules, a link to a link: the first is named" "$o" "^note	RULES.md is a link to docs/hop.md, which is compared as well$"
has "rules, a link to a link: the second is named" "$o" "^note	docs/hop.md is a link to real2.md, which is compared as well$"
# Names that git or this script would read as something else: a colon first, a dash first, and a submodule.
o="$(nr --since "$N1" :colon.md sub ./-dash.md)"; has "rules, a PATH that starts with a colon is that file" "$o" "^reread	:colon.md$"
has "rules, a PATH that is a submodule whose commit changed is to be read again" "$o" "^reread	sub$"
# What git prints for such a path, which SKILL.md's reading of a `reread` line rests on.
o2="$(git -C "$S/n/both" show origin/main:sub 2>&1)"; is "git show of a path that is a submodule: exit" "$?" 128
has "git show of a path that is a submodule: git's words" "$o2" "^fatal: bad object origin/main:sub$"
has "git ls-tree of a path that is a submodule prints the commit it is at" "$(git -C "$S/n/both" ls-tree origin/main sub)" "^160000 commit [0-9a-f]{40}	sub$"
has "rules, a PATH that starts with a dash, given with ./ before it, is that file" "$o" "^reread	-dash.md$"
o="$(nr --since "$N1" -dash.md 2>/dev/null)"; is "rules, a PATH that starts with a dash, given bare: exit" "$?" 3
is "rules, a PATH that starts with a dash, given bare: the message says how to give it" "$(verdict "$o")" "VERDICT: error (usage: unknown argument -dash.md (a PATH that starts with a dash is given as ./-dash.md))"
o="$(nr --since "$N1" -- 2>/dev/null)"; is "rules, two dashes alone are a PATH like any other that starts with a dash: exit" "$?" 3
is "rules, two dashes alone: the message says how to give it" "$(verdict "$o")" "VERDICT: error (usage: unknown argument -- (a PATH that starts with a dash is given as ./--))"
o="$(nr --since "$N2" RULES.md loop-a)"; is "rules, nothing differs behind any link, and two links point at each other: exit" "$?" 0
is "rules, nothing differs behind any link: verdict" "$(verdict "$o")" "VERDICT: the repository's instructions on origin/main are as they were"
has "rules, two links that point at each other: each is followed once" "$o" "^note	loop-b is a link to loop-a, which is compared as well$"
printf 'rules, changed\n' > "$NO/real.md"; WHO="Someone Else" commit "$NO" 2026-12-09T10:00:00Z "the rules behind CLAUDE.md changed"; g -C "$NO" push -q origin main
N3="$(git -C "$NO" rev-parse HEAD)"
o="$(nr --since "$N2")"; is "rules, CLAUDE.md is a link and the file behind it changed: exit" "$?" 1
is "rules, CLAUDE.md is a link and the file behind it changed: verdict" "$(verdict "$o")" "VERDICT: 1 file(s) of the repository's instructions differ on origin/main"
has "rules, CLAUDE.md is a link and the file behind it changed: that file is to be read again" "$o" "^reread	real.md$"
has "rules, CLAUDE.md is a link and the file behind it changed: the commit is listed" "$o" "^rule	[0-9a-f]{12}	2026-12-09T10:00:00Z	Someone Else	the rules behind CLAUDE.md changed	real.md$"
o="$(nr --since "$N2" "$S/n/both/CLAUDE.md")"; is "rules, the same link given by its full path: exit" "$?" 1
has "rules, the same link given by its full path: the file behind it is to be read again" "$o" "^reread	real.md$"
# More links than are listed: twenty of a kind are named, and the rest are counted.
for n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22; do ln -s ../a.txt "$NO/.github/in$n"; ln -s "/nowhere/$n" "$NO/.github/out$n"; done
WHO="Someone Else" commit "$NO" 2026-12-10T10:00:00Z "many links"; g -C "$NO" push -q origin main
o="$(nr --since "$N3")"
is "rules, more links than are listed: twenty that are followed are named" "$(grep -c 'which is compared as well$' <<<"$o")" 20
has "rules, more links than are listed: the rest are counted" "$o" "^note	4 more link\(s\) are followed to what they point at, and are not listed$"
is "rules, more links than are listed: twenty that point outside are named" "$(grep -c ', outside the repository: ' <<<"$o")" 20
has "rules, more links than are listed: the rest of those are counted" "$o" "^note	4 more link\(s\) point outside the repository, and are not listed$"

# A link that the base no longer holds is followed as the starting point held it: what it led to was the instructions then.
N4="$(git -C "$NO" rev-parse HEAD)"
git -C "$NO" rm -q .github/rules; printf 'r, changed again\n' > "$NO/docs/rules/r.md"
WHO="Someone Else" commit "$NO" 2026-12-11T10:00:00Z "the link is gone, and its file changed"; g -C "$NO" push -q origin main
o="$(nr --since "$N4")"; is "rules, a link the base no longer holds, and the file it led to changed: exit" "$?" 1
has "rules, a link the base no longer holds: the link is removed" "$o" "^removed	.github/rules$"
has "rules, a link the base no longer holds: the file it led to is to be read again" "$o" "^reread	docs/rules/r.md$"
# Where a link leads is worked out in the commit, part by part: through a folder that is a link, into a submodule, to
# nothing, by a full path into this checkout, and round two folders that are links to each other. The many links of
# the case above are taken away first: twenty of a kind are listed, and these are to be among them.
git -C "$NO" rm -q '.github/in*' '.github/out*'
printf 'p\n' > "$NO/plain.md"; ln -s docs/rules "$NO/hops"; ln -s hops/r.md "$NO/via.md"; ln -s sub/s.txt "$NO/into.md"; ln -s no/such.md "$NO/dangling.md"
ln -s "$S/n/both/plain.md" "$NO/full.md"; ln -s round-b "$NO/round-a"; ln -s round-a "$NO/round-b"; ln -s round-a/f.md "$NO/spin.md"
WHO="Someone Else" commit "$NO" 2026-12-12T10:00:00Z "links of more kinds"; g -C "$NO" push -q origin main; N5="$(git -C "$NO" rev-parse HEAD)"
printf 'r, a third time\n' > "$NO/docs/rules/r.md"; printf 'p, changed\n' > "$NO/plain.md"
printf 's, again\n' > "$NO/sub/s.txt"; commit "$NO/sub" 2026-12-12T11:00:00Z "sub moved again"
WHO="Someone Else" commit "$NO" 2026-12-12T12:00:00Z "what the links lead to changed"; g -C "$NO" push -q origin main; N6="$(git -C "$NO" rev-parse HEAD)"
o="$(nr --since "$N5" via.md into.md dangling.md full.md spin.md)"; is "rules, links of more kinds, and what three of them lead to changed: exit" "$?" 1
has "rules, a link through a folder that is a link: the file it leads to is to be read again" "$o" "^reread	docs/rules/r.md$"
has "rules, a link through a folder that is a link: the note names where it leads" "$o" "^note	via.md is a link to docs/rules/r.md, which is compared as well$"
has "rules, a link into a submodule whose commit moved: the submodule is to be read again" "$o" "^reread	sub$"
has "rules, a link into a submodule: the note says what is compared and what is not" "$o" "^note	into.md is a link into the submodule sub, of which the commit it is at is compared, and what is in it is not$"
has "rules, a link by a full path into this checkout: the file is to be read again" "$o" "^reread	plain.md$"
has "rules, a link by a full path into this checkout: the note names the file" "$o" "^note	full.md is a link to plain.md, which is compared as well$"
has "rules, a link to nothing: the note says it is not compared" "$o" "^note	dangling.md is a link to no/such.md, which neither commit holds: it is not compared$"
has "rules, a link through two folders that are links to each other: it ends, and is not compared" "$o" "^note	spin.md is a link to round-[ab]/f.md, by way of more than 40 links, so its end is not looked for \(links that lead to each other have none\): it is not compared$"
hasnt "rules, a link through two folders that are links to each other is not said to lead to what neither commit holds" "$o" "^note	spin.md .*neither commit holds"
hasnt "rules, a link that is not compared is not said to be" "$o" "^note	(dangling|spin).md is a link (to|into) .*compared as well"
has "rules, a link through two folders that are links to each other: each is named as a link it passes through, and compared as one" "$o" "^note	spin.md is a link that passes through the link round-a, which is compared as well$"
o="$(python3 "$C" rules "$S/n/oct" origin/main --since "$N5" full.md)"
has "rules, a link by a full path into another checkout points outside this one" "$o" "^note	full.md is a link to $S/n/both/plain.md, outside the repository: what is there is not on origin/main, and is not compared$"
hasnt "rules, a link by a full path into another checkout: no file of this one is compared for it" "$o" "^reread	plain.md$"
# Nothing differs behind a link to nothing: nothing changed, and the note still says what was not compared.
o="$(nr --since "$N6" dangling.md)"; is "rules, a link to nothing, and nothing differs: exit" "$?" 0
has "rules, a link to nothing, and nothing differs: the note says it is not compared" "$o" "^note	dangling.md is a link to no/such.md, which neither commit holds: it is not compared$"
# The base adds the file a link led to: the link leads there in one of the two commits, and the file is compared.
mkdir "$NO/no"; printf 'now here\n' > "$NO/no/such.md"
WHO="Someone Else" commit "$NO" 2026-12-13T10:00:00Z "the file a link led to is added"; g -C "$NO" push -q origin main; N7="$(git -C "$NO" rev-parse HEAD)"
o="$(nr --since "$N6" dangling.md)"; is "rules, the base adds the file a link led to: exit" "$?" 1
has "rules, the base adds the file a link led to: it is to be read" "$o" "^reread	no/such.md$"
has "rules, the base adds the file a link led to: the note names it" "$o" "^note	dangling.md is a link to no/such.md, which is compared as well$"
# A link with no text at all, which git can hold and a checkout cannot: it leads nowhere, and the note says so. (The next
# commit of everything in the folder takes it away again, since the folder never held it.)
N8="$(git -C "$NO" rev-parse HEAD)"
git -C "$NO" update-index --add --cacheinfo "120000,$(git -C "$NO" hash-object -w --stdin </dev/null),empty.md"
GIT_AUTHOR_DATE=2026-12-15T10:00:00Z GIT_COMMITTER_DATE=2026-12-15T10:00:00Z g -C "$NO" commit -q -m "a link with no text"; g -C "$NO" push -q origin main
o="$(nr --since "$N8" empty.md)"
has "rules, a link with no text: the note says it leads nowhere" "$o" "^note	empty.md is a link to nothing at all, which neither commit holds: it is not compared$"
# More links of those two kinds than are listed.
for n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21; do ln -s ../sub/s.txt "$NO/.github/mod$n"; ln -s "gone/$n" "$NO/.github/none$n"; done
WHO="Someone Else" commit "$NO" 2026-12-14T10:00:00Z "many more links"; g -C "$NO" push -q origin main
o="$(nr --since "$N7")"
is "rules, more links into a submodule than are listed: twenty are named" "$(grep -c ' is a link into the submodule sub, ' <<<"$o")" 20
has "rules, more links into a submodule than are listed: the rest are counted" "$o" "^note	1 more link\(s\) lead into a submodule, and are not listed$"
is "rules, more links to nothing than are listed: twenty are named" "$(grep -c ', which neither commit holds: it is not compared$' <<<"$o")" 20
has "rules, more links to nothing than are listed: the rest are counted" "$o" "^note	1 more link\(s\) lead to what neither commit holds, and are not listed$"
# --- rules and base: what a sixth review found. A repository of its own, so that no count above moves.
mkdir "$S/q"; QR="$S/q/remote.git"; QO="$S/q/other"
git init -q --bare "$QR"; git -C "$QR" symbolic-ref HEAD refs/heads/main
git init -q "$QO"; git -C "$QO" symbolic-ref HEAD refs/heads/main; git -C "$QO" remote add origin "$QR"
mkdir -p "$QO/v1" "$QO/v2" "$QO/a/b" "$QO/docs" "$QO/d0"
printf 'do this\n' > "$QO/v1/rules.md"; printf 'stop\n' > "$QO/v2/rules.md"; printf 'k\n' > "$QO/a/b/k"; printf 'r1\n' > "$QO/a/rules.md"
printf 'decoy\n' > "$QO/rules.md"; printf 'r\n' > "$QO/docs/r.md"; printf 'f\n' > "$QO/file"; printf '1\n' > "$QO/d0/r"
# CLAUDE.md and AGENTS.md each lead through a folder that is a link. The base will point the first folder elsewhere and take the second away.
ln -s v1 "$QO/current"; ln -s current/rules.md "$QO/CLAUDE.md"; ln -s v1 "$QO/going"; ln -s going/rules.md "$QO/AGENTS.md"
# A file of another name that leads through a third such folder, which the base will point outside the repository.
ln -s v1 "$QO/out"; ln -s out/rules.md "$QO/ext.md"
# A link whose own text the base will change, one the base will replace with a file, one whose way goes through a folder
# that leads into one submodule and then into another, and one whose way goes through a folder that leads outside the
# repository, to one place and then to another. Each is given as a PATH, so no count below moves.
ln -s v1/rules.md "$QO/swap.md"; ln -s v1/rules.md "$QO/plain.md"; mkdir "$QO/sub1" "$QO/sub2"
git -C "$QO" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub1
git -C "$QO" update-index --add --cacheinfo 160000,2222222222222222222222222222222222222222,sub2
ln -s sub1 "$QO/modway"; ln -s modway/docs/rules.md "$QO/mod.md"; ln -s ../one "$QO/away"; ln -s away/rules.md "$QO/far.md"
# A full path with .. after a folder that is a link: `deep` leads to a/b, so deep/../rules.md is a/rules.md, and not the rules.md at the top.
ln -s a/b "$QO/deep"; ln -s "$S/q/work/deep/../rules.md" "$QO/full.md"
# Two folders that are links on one way; parts of a link that are empty or a dot; a file where a folder is wanted; and forty and forty-one links on one way.
ln -s docs "$QO/hop1"; ln -s hop1 "$QO/hop2"; ln -s hop2/r.md "$QO/two.md"; ln -s ./docs//./r.md "$QO/dots.md"; ln -s file/r.md "$QO/under-a-file.md"
n=1; while [[ "$n" -le 41 ]]; do ln -s "d$((n - 1))" "$QO/d$n"; n=$((n + 1)); done; ln -s d40/r "$QO/forty.md"; ln -s d41/r "$QO/forty-one.md"
commit "$QO" 2026-12-01T10:00:00Z "start"; g -C "$QO" push -q origin main; Q1="$(git -C "$QO" rev-parse HEAD)"
git clone -q "$QR" "$S/q/work"; git -C "$S/q/work" checkout -q -b topic
qr() { python3 "$C" rules "$S/q/work" origin/main --since "$Q1" "$@"; }
o="$(qr full.md two.md dots.md under-a-file.md forty.md forty-one.md)"; is "rules, links that lead through folders that are links, and nothing moved: exit" "$?" 0
has "rules, a link through a folder that is a link: a note names the folder, which is compared as the link it is" "$o" "^note	CLAUDE.md is a link that passes through the link current, which is compared as well$"
has "rules, a link through forty links: it is followed to its end" "$o" "^note	forty.md is a link to d0/r, which is compared as well$"
has "rules, a link through forty-one links: the note says its end is not looked for, and that it is not compared" "$o" "^note	forty-one.md is a link to d41/r, by way of more than 40 links, so its end is not looked for \(links that lead to each other have none\): it is not compared$"
hasnt "rules, nothing moved: no note says that a link leads elsewhere on the base" "$o" "^note	on origin/main, "
hasnt "rules, a link through forty-one links is not said to lead to what neither commit holds" "$o" "^note	forty-one.md .*neither commit holds"
is "rules, more links passed through than are listed: twenty are named" "$(grep -c ' is a link that passes through the link ' <<<"$o")" 20
has "rules, more links passed through than are listed: the rest are counted" "$o" "^note	66 more link\(s\) pass through another link, and are not listed$"
has "rules, a link under a file: it leads to nothing either commit holds" "$o" "^note	under-a-file.md is a link to file/r.md, which neither commit holds: it is not compared$"
# A PATH with .. after a name is refused: where it leads depends on whether the name is a link, in each commit.
o="$(qr deep/../rules.md 2>/dev/null)"; is "rules, a PATH with .. after a name: exit" "$?" 3
is "rules, a PATH with .. after a name: a usage error" "$(verdict "$o")" "VERDICT: error (usage: a PATH is a file or folder of this repository, named from its top with no .. after a name)"
o="$(qr "$S/q/work/deep/../rules.md" 2>/dev/null)"; is "rules, a full path with .. after a name inside the checkout: a usage error" "$(verdict "$o")" "VERDICT: error (usage: a PATH is a file or folder of this repository, named from its top with no .. after a name)"
# Git fails while a link's way is walked: that is "could not tell", and never a link that leads nowhere. The stand-in
# fails each call whose arguments, with a space before and after each, fit the pattern in GIT_FAILS, with the words in
# GIT_SAYS, and is git for every other.
mkdir "$S/q/bin"; printf '%s\n' '#!/bin/sh' 'if [ -n "${GIT_FAILS:-}" ]; then case " $* " in $GIT_FAILS) echo "${GIT_SAYS:-fatal: unable to read it (a stand-in for a store that lacks the object)}" >&2; exit 128;; esac; fi' "exec \"$(command -v git)\" \"\$@\"" > "$S/q/bin/git"; chmod +x "$S/q/bin/git"
o="$(GIT_FAILS='* ls-tree *' PATH="$S/q/bin:$PATH" qr 2>/dev/null)"; is "rules, git cannot list a folder on a link's way: exit" "$?" 3
has "rules, git cannot list a folder on a link's way: it could not tell, and says which folder" "$(verdict "$o")" "^VERDICT: error \(git could not list the top in [0-9a-f]{12} of $S/q/work: fatal: unable to read it "
# `current` and `going` hold the same text, so one object is both: the call that reads it is the one made on the way.
o="$(GIT_FAILS="* $(git -C "$QO" rev-parse "$Q1:current") *" PATH="$S/q/bin:$PATH" qr 2>/dev/null)"; is "rules, git cannot read a link on another link's way: exit" "$?" 3
has "rules, git cannot read a link on another link's way: it could not tell, and names the link" "$(verdict "$o")" "^VERDICT: error \(git could not read the link (current|going|out) in [0-9a-f]{12} of $S/q/work: fatal: unable to read it "
# The base moves: one folder that is a link points elsewhere, one is gone, and the files behind the other links change.
ln -sfn v2 "$QO/current"; git -C "$QO" rm -q going; ln -sfn ../elsewhere "$QO/out"; ln -sfn v2/rules.md "$QO/swap.md"; rm "$QO/plain.md"; printf 'plain\n' > "$QO/plain.md"; ln -sfn sub2 "$QO/modway"; ln -sfn ../two "$QO/away"; printf 'r2\n' > "$QO/a/rules.md"; printf 'r, changed\n' > "$QO/docs/r.md"; printf 'f, changed\n' > "$QO/file"; printf '2\n' > "$QO/d0/r"
WHO="Someone Else" commit "$QO" 2026-12-05T10:00:00Z "the folders that are links moved"; g -C "$QO" push -q origin main
is "a folder that is a link was pointed elsewhere: CLAUDE.md reads differently on the base, and no file behind it changed" "$(cat "$S/q/work/CLAUDE.md")|$(cat "$QO/CLAUDE.md")|$(git -C "$QO" diff --name-only "$Q1" HEAD -- v1 v2 | wc -l | tr -d ' ')" "do this|stop|0"
o="$(qr)"; is "rules, the base points a folder on a link's way elsewhere, and removes another: exit" "$?" 1
is "rules, the base points a folder on a link's way elsewhere, and removes another: verdict" "$(verdict "$o")" "VERDICT: 2 file(s) of the repository's instructions differ on origin/main"
has "rules, a folder on a link's way that the base points elsewhere is to be read again" "$o" "^reread	current$"
has "rules, a folder on a link's way that the base removed is removed" "$o" "^removed	going$"
has "rules, a folder on a link's way that the base points elsewhere: the place it led to is named" "$o" "^note	CLAUDE.md is a link to v1/rules.md, which is compared as well$"
has "rules, a folder on a link's way that the base points elsewhere: the place it leads to now is named" "$o" "^note	CLAUDE.md is a link to v2/rules.md, which is compared as well$"
has "rules, a folder on a link's way that the base removed: a note names it" "$o" "^note	AGENTS.md is a link that passes through the link going, which is compared as well$"
has "rules, a folder on a link's way that the base points elsewhere: the commit is listed" "$o" "^rule	[0-9a-f]{12}	2026-12-05T10:00:00Z	Someone Else	the folders that are links moved	current, going$"
# The notes above name both places and not which is which: one more note says where the link leads on the base.
has "rules, a link whose way the base moved: a note says where it leads on the base, and where it led" "$o" "^note	on origin/main, CLAUDE.md leads to v2/rules.md; at the starting point it leads to v1/rules.md$"
has "rules, a link whose way the base cut: the note says that the commit does not hold the place" "$o" "^note	on origin/main, AGENTS.md leads to going/rules.md, which the commit does not hold; at the starting point it leads to v1/rules.md$"
is "rules, a link that passes through one link in both commits: the note of that is printed once" "$(grep -c '^note	CLAUDE.md is a link that passes through the link current, ' <<<"$o")" 1
o="$(qr ext.md swap.md plain.md mod.md far.md)"; is "rules, links that the base leads elsewhere, each in its own way: exit" "$?" 1
has "rules, a link whose way the base leads outside the repository: the note says so" "$o" "^note	on origin/main, ext.md leads outside the repository, to \.\./elsewhere/rules\.md; at the starting point it leads to v1/rules.md$"
has "rules, a link whose own text the base changed: the note says where it leads on the base, and where it led" "$o" "^note	on origin/main, swap.md leads to v2/rules.md; at the starting point it leads to v1/rules.md$"
has "rules, a link the base replaced with a file: the note says it is no link there" "$o" "^note	on origin/main, plain.md is no link; at the starting point it leads to v1/rules.md$"
has "rules, a link whose way the base leads into another submodule: the note names both" "$o" "^note	on origin/main, mod.md leads into the submodule sub2, to docs/rules.md there; at the starting point it leads into the submodule sub1, to docs/rules.md there$"
has "rules, a folder on a way that ends in a submodule, pointed into another: the folder is to be read again" "$o" "^reread	modway$"
has "rules, a folder on a way that ends in a submodule: a note names the folder" "$o" "^note	mod.md is a link that passes through the link modway, which is compared as well$"
has "rules, a folder on a way that ends outside the repository, pointed at another place outside: the folder is to be read again" "$o" "^reread	away$"
has "rules, a folder on a way that ends outside the repository: a note names the folder" "$o" "^note	far.md is a link that passes through the link away, which is compared as well$"
has "rules, a folder on a way that ends outside the repository, pointed at another place outside: the note names both places" "$o" "^note	on origin/main, far.md leads outside the repository, to \.\./two/rules\.md; at the starting point it leads outside the repository, to \.\./one/rules\.md$"
# The folder on the way of a PATH the caller gave, which the base points outside the repository: nothing is there on the
# base to compare, and the folder itself reads differently.
o="$(qr ext.md)"; is "rules, a PATH whose way goes through a folder that the base points outside the repository: exit" "$?" 1
has "rules, a PATH whose way goes through a folder that the base points outside: the folder is to be read again" "$o" "^reread	out$"
has "rules, a PATH whose way goes through a folder that the base points outside: a note names the folder" "$o" "^note	ext.md is a link that passes through the link out, which is compared as well$"
o="$(qr full.md)"
has "rules, a full path with .. after a folder that is a link: the file the way leads to is to be read again" "$o" "^reread	a/rules.md$"
has "rules, a full path with .. after a folder that is a link: the note names that file" "$o" "^note	full.md is a link to a/rules.md, which is compared as well$"
hasnt "rules, a full path with .. after a folder that is a link: the file of that name at the top is not compared for it" "$o" "(^reread	rules.md$|full.md is a link to rules.md)"
o="$(qr two.md)"; has "rules, two folders that are links on one way: the file behind both is to be read again" "$o" "^reread	docs/r.md$"
has "rules, two folders that are links on one way: the note names the file" "$o" "^note	two.md is a link to docs/r.md, which is compared as well$"
o="$(qr dots.md)"; has "rules, a link with empty and dot parts: the file it leads to is to be read again" "$o" "^reread	docs/r.md$"
has "rules, a link with empty and dot parts: the note names the file" "$o" "^note	dots.md is a link to docs/r.md, which is compared as well$"
o="$(qr under-a-file.md)"; hasnt "rules, a link under a file: the file is not compared for it" "$o" "(^reread	file$|under-a-file.md is a link to file,)"
has "rules, a link under a file, after the file changed: it still leads to nothing either commit holds" "$o" "^note	under-a-file.md is a link to file/r.md, which neither commit holds: it is not compared$"
o="$(qr forty.md)"; has "rules, a link through forty links: the file at the end is to be read again" "$o" "^reread	d0/r$"
o="$(qr forty-one.md)"; hasnt "rules, a link through forty-one links: the file at the end is not compared for it" "$o" "^reread	d0/r$"
has "rules, a link through forty-one links, after the file changed: the note still says it is not compared" "$o" "^note	forty-one.md is a link to d41/r, by way of more than 40 links, "
# A committed link whose text has .. after a name that the commit does not hold as a folder. A submodule is a folder in
# every checkout, so it is stepped over, and the file the link reads is the one that is compared. A name the commit
# does not hold at all is another matter: a checkout can have a folder there, or a link that leads elsewhere, and no
# commit says which. Such a link is followed no further: a note says that where it leads cannot be told, and that is
# exit 3 when nothing else was found, since the file behind the link may have changed.
# hl NAME TEXT makes a remote whose CLAUDE.md holds TEXT, with CHECKOUT in it standing for the checkout's own path, a
# checkout of it that has the folders node_modules and build/gen, which are not committed, and a base on which house.md
# then changes, and runs rules there. past_note LINK NAME REST prints the note for a link whose way goes on past NAME.
past_note() { printf 'note\t%s is a link that goes on past %s, which neither commit holds (its way is %s/%s): what a checkout has at that name is not in git, so where the link leads cannot be told from the commits, and it is not compared' "$1" "$2" "$2" "$3"; }
past_verdict="VERDICT: error (no instruction file that was read differs on origin/main, and where 1 link(s) lead could not be told from the commits: CLAUDE.md)"
hl() {
  local o="$S/q/h-$1-o" w="$S/q/h-$1"
  git init -q "$o"; git -C "$o" symbolic-ref HEAD refs/heads/main; printf 'always rebase\n' > "$o/house.md"; printf 'f\n' > "$o/file"; printf 'node_modules/\nbuild/\n' > "$o/.gitignore"
  mkdir "$o/sub"; git -C "$o" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub
  ln -s "${2//CHECKOUT/$w}" "$o/CLAUDE.md"; commit "$o" 2026-12-01T10:00:00Z "start"
  git clone -q "$o" "$w"; git -C "$w" checkout -q -b topic; mkdir -p "$w/node_modules" "$w/build/gen"
  printf 'never rebase\n' > "$o/house.md"; WHO="Someone Else" commit "$o" 2026-12-05T10:00:00Z "the house rules changed"
  python3 "$C" rules "$w" origin/main --since "$(git -C "$w" rev-parse HEAD)"
}
for row in 'full-sub|CHECKOUT/sub/../house.md' 'sub-deep|sub/x/../../house.md'; do
  o="$(hl "${row%%|*}" "${row##*|}")"; is "rules, a link written ${row##*|}, and the file it reads in the checkout changed on the base: exit" "$?" 1
  has "rules, a link written ${row##*|}: the file it reads in the checkout is to be read again" "$o" "^reread	house.md$"
  has "rules, a link written ${row##*|}: the note names that file" "$o" "^note	CLAUDE.md is a link to house.md, which is compared as well$"
done
for row in 'full-ignored|CHECKOUT/node_modules/../house.md|node_modules|../house.md' 'rel-ignored|node_modules/../house.md|node_modules|../house.md' 'deep|build/gen/../../house.md|build|gen/../../house.md' 'under|node_modules/x/../y.md|node_modules|x/../y.md'; do
  IFS='|' read -r hn ht hm hr <<<"$row"
  o="$(hl "$hn" "$ht" 2>/dev/null)"; is "rules, a link written $ht, whose way goes on past a name that is not committed: exit" "$?" 3
  is "rules, a link written $ht: the note says that where it leads cannot be told" "$(grep -F 'goes on past' <<<"$o")" "$(past_note CLAUDE.md "$hm" "$hr")"
  is "rules, a link written $ht: the verdict counts the link and names it" "$(verdict "$o")" "$past_verdict"
  hasnt "rules, a link written $ht: no file is said to be compared for it" "$o" "^reread	|compared as well"
done
is "the checkout reads such a link through the folder that is not committed, which no commit says is a folder" "$(cat "$S/q/h-full-ignored/CLAUDE.md")|$(cat "$S/q/h-deep/CLAUDE.md")|$(cat "$S/q/h-full-sub/CLAUDE.md")" "always rebase|always rebase|always rebase"
o="$(hl file 'file/../house.md')"; is "rules, a link with .. after a committed file, which the checkout cannot read either: exit" "$?" 0
has "rules, a link with .. after a committed file: it leads to nothing either commit holds" "$o" "^note	CLAUDE.md is a link to file/\.\./house\.md, which neither commit holds: it is not compared$"
o="$(hl stays 'node_modules/x.md')"; is "rules, a link into a folder that is not committed, with no .. after it: exit" "$?" 0
has "rules, a link into a folder that is not committed: it leads to nothing either commit holds" "$o" "^note	CLAUDE.md is a link to node_modules/x\.md, which neither commit holds: it is not compared$"
o="$(hl into 'sub/x.md')"; is "rules, a link into a submodule, with no .. after it: exit" "$?" 0
has "rules, a link into a submodule, with no .. after it: the note says it leads into the submodule" "$o" "^note	CLAUDE.md is a link into the submodule sub, "
# base: each checkout has a branch of its own name, as above.
qmine() { git clone -q "$QR" "$S/q/$1"; git -C "$S/q/$1" checkout -q -b "$1"; printf 'mine\n' > "$S/q/$1/m.txt"; commit "$S/q/$1" 2026-12-06T10:00:00Z "my work"; }
qtheirs() { # qtheirs NAME ADDRESS REF: someone else adds a commit to the branch NAME of the checkout NAME, and pushes it to REF at ADDRESS
  local c; c="$(mktemp -d "$S/q/theirs.XXXXXX")"; git init -q "$c"; git -C "$c" fetch -q "$S/q/$1" "$1"; git -C "$c" checkout -q --detach FETCH_HEAD
  printf 'x\n' > "$c/x.txt"; WHO="Someone Else" commit "$c" 2026-12-09T10:00:00Z "theirs"; g -C "$c" push -q -f "$2" "HEAD:$3"; }
qb() { python3 "$C" base "$S/q/$1" origin/main "$1"; }
# A push setting whose place is written heads/<name>: git pushes to the branch <name> when the remote holds one, and to
# the branch heads/<name> when it does not.
qmine pub; g -C "$S/q/pub" push -q origin pub:refs/heads/published; git -C "$S/q/pub" config remote.origin.push refs/heads/pub:heads/published
is "a push setting to heads/published, and the remote holds a branch published: git pushes to that branch" "$(g -C "$S/q/pub" push --dry-run --porcelain 2>/dev/null | grep -c ':refs/heads/published	')" 1
qtheirs pub "$QR" refs/heads/published
o="$(qb pub)"; is "someone pushed to the branch a place written heads/published names: exit" "$?" 1
is "someone pushed to the branch a place written heads/published names: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/published that pub lacks"
qmine pub2; git -C "$S/q/pub2" config remote.origin.push refs/heads/pub2:heads/fresh
is "a push setting to heads/fresh, and the remote holds no branch fresh: git pushes to the branch heads/fresh" "$(g -C "$S/q/pub2" push --dry-run --porcelain 2>/dev/null | grep -c ':refs/heads/heads/fresh	')" 1
g -C "$S/q/pub2" push -q origin; qtheirs pub2 "$QR" refs/heads/heads/fresh
o="$(qb pub2)"; is "someone pushed to the branch heads/fresh: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/heads/fresh that pub2 lacks"
# A place given in full as refs/heads/heads/<name> is that branch and no other: a branch <name> beside it is nobody's copy of this one.
qmine pub3; git -C "$S/q/pub3" config remote.origin.push refs/heads/pub3:refs/heads/heads/held; qtheirs pub3 "$QR" refs/heads/held
is "a push setting to refs/heads/heads/held: git pushes to the branch heads/held" "$(g -C "$S/q/pub3" push --dry-run --porcelain 2>/dev/null | grep -c ':refs/heads/heads/held	')" 1
o="$(qb pub3)"; is "a place given in full as refs/heads/heads/held, beside someone's branch held: exit" "$?" 0
hasnt "a place given in full as refs/heads/heads/held: the branch held is not taken for a copy" "$o" "^pushed	origin/held	"
# A push setting that names another branch's commit pushes nothing of this branch's, and is passed over. One that names
# no branch at all (@{u}) may be this branch's, and is still one the script cannot read.
qmine snap; git -C "$S/q/snap" config remote.origin.push 'main~0:refs/heads/snap-of-main'
o="$(qb snap)"; is "a push setting this script cannot read, of another branch: exit" "$?" 0
hasnt "a push setting this script cannot read, of another branch: no note of it" "$o" "is one this script cannot read"
git -C "$S/q/snap" config --replace-all remote.origin.push '@{u}:refs/heads/snap-up'
o="$(qb snap 2>/dev/null)"; is "a push setting this script cannot read, which names no branch: it cannot tell" "$?" 3
has "a push setting this script cannot read, which names no branch: a note names it" "$o" "^note	a push setting of the remote snap is pushed to is one this script cannot read \(@\{u\}:refs/heads/snap-up\), "
# The branch can be named HEAD or @ while it is checked out, and heads/<name>: a setting with something after one of those is this branch's too.
for src in 'HEAD~0' '@~0' 'heads/snap~0' 'refs/heads/snap~0'; do
  git -C "$S/q/snap" config --replace-all remote.origin.push "$src:refs/heads/snap-up"
  o="$(qb snap 2>/dev/null)"; is "a push setting this script cannot read, which names the branch as $src: it cannot tell" "$?" 3
  has "a push setting this script cannot read, which names the branch as $src: a note names it" "$o" "^note	a push setting of the remote snap is pushed to is one this script cannot read \($src:refs/heads/snap-up\), "
done
# A remote that cannot be fetched from, and is pushed to at another address: that address is still read.
git init -q --bare "$S/q/push.git"; qmine down; g -C "$S/q/down" push -q "$S/q/push.git" down
git -C "$S/q/down" remote add fork "$S/q/gone.git"; git -C "$S/q/down" config remote.fork.pushurl "$S/q/push.git"; git -C "$S/q/down" config branch.down.pushRemote fork
o="$(qb down 2>/dev/null)"; is "a remote that cannot be fetched from, level where it is pushed to: it cannot tell" "$?" 3
has "a remote that cannot be fetched from: the copy where it is pushed to is compared" "$o" "^pushed	fork/down at the address this checkout pushes to	0	commit\(s\) there that down lacks$"
qtheirs down "$S/q/push.git" refs/heads/down
o="$(qb down)"; is "a remote that cannot be fetched from, and someone pushed to the address it is pushed to: exit" "$?" 1
is "a remote that cannot be fetched from, and someone pushed to the address it is pushed to: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on fork/down at the address this checkout pushes to that down lacks"
has "a remote that cannot be fetched from: the note of that is still printed" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared "
is "a remote that cannot be fetched from: the address pushed to is not printed" "$(grep -cF "$S/q/push.git" <<<"$o")" 0
# A remote that answers at neither address: the branch is not said to be missing from the one fetched from, which never answered.
qmine both; git -C "$S/q/both" remote add fork "$S/q/gone.git"; git -C "$S/q/both" config remote.fork.pushurl "$S/q/gone2.git"; git -C "$S/q/both" config branch.both.pushRemote fork
o="$(qb both 2>/dev/null)"; is "a remote that answers at neither address: it cannot tell" "$?" 3
has "a remote that answers at neither address: a note for the address it is pushed to" "$o" "^note	fork/both at the address this checkout pushes to could not be read \("
hasnt "a remote that answers at neither address: the branch is not said to be missing from the address fetched from" "$o" "is not at the address this checkout fetches from"
# The same for an upstream that is read by its own name, with no copy kept here.
qmine down2; g -C "$S/q/down2" push -q "$S/q/push.git" down2:refs/pull/1/head
git -C "$S/q/down2" remote add fork "$S/q/gone.git"; git -C "$S/q/down2" config remote.fork.pushurl "$S/q/push.git"
git -C "$S/q/down2" config branch.down2.remote fork; git -C "$S/q/down2" config branch.down2.merge refs/pull/1/head; qtheirs down2 "$S/q/push.git" refs/pull/1/head
o="$(qb down2)"; is "an upstream at a remote that cannot be fetched from, and someone pushed to the address it is pushed to: exit" "$?" 1
is "an upstream at a remote that cannot be fetched from: where a push goes is read, and is the verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on fork refs/pull/1/head at the address this checkout pushes to that down2 lacks"
has "an upstream at a remote that cannot be fetched from: the note of that is still printed" "$o" "^note	down2's upstream, fork refs/pull/1/head, could not be read "
# The settings a caller passes in the environment (GIT_CONFIG_COUNT) are kept beside the one this script adds for a fetch
# of an address: the checkout refuses local addresses, and the caller's setting allows them again.
git init -q --bare "$S/q/push5.git"; qmine envc; git -C "$S/q/envc" config remote.origin.pushurl "$S/q/push5.git"; qtheirs envc "$S/q/push5.git" refs/heads/envc
git -C "$S/q/envc" config protocol.file.allow never
o="$(qb envc 2>/dev/null)"; is "a checkout that refuses local addresses: the base cannot be fetched" "$?" 3
o="$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always qb envc)"; is "the caller allows them in the environment, and someone pushed to the address pushed to: exit" "$?" 1
is "the caller's setting in the environment is kept for the fetch of an address: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/envc at the address this checkout pushes to that envc lacks"
# A fetch that fails at an address a url.<base>.insteadOf setting rewrote: git names the place it was rewritten to, and
# that is taken out of its words like the address itself.
qmine hid; git -C "$S/q/hid" config branch.hid.remote "short:up"; git -C "$S/q/hid" config branch.hid.merge refs/heads/hid
git -C "$S/q/hid" config "url.$S/q/hidden-path.git.insteadOf" "short:up"
o="$(qb hid 2>&1)"; is "an upstream at an address that is rewritten to a place that is not there: it cannot tell" "$?" 3
has "an upstream at an address that is rewritten: a note says it could not be read" "$o" "^note	hid's upstream, .* could not be read \(.*that address"
is "an upstream at an address that is rewritten: neither the address nor the place it is rewritten to is printed" "$(grep -c -e 'hidden-path' -e 'short:up' <<<"$o")" 0
# What git prints for a path that is a link, which SKILL.md's reading of a `reread` line rests on: where the link points,
# and not the file behind it.
is "git show of a path that is a link prints where it points, and not the file behind it" "$(git -C "$S/q/work" show origin/main:CLAUDE.md)|$(git -C "$S/q/work" show origin/main:current)" "current/rules.md|v2"
# The place a link names can pass through a folder that is a link, and git follows none: SKILL.md has the session show
# that folder and go on from the place it prints.
o="$(git -C "$S/q/work" show origin/main:current/rules.md 2>&1)"; is "git show of a place through a folder that is a link: exit" "$?" 128
has "git show of a place through a folder that is a link: git says the path is not in the base, in one of its two wordings" "$o" "^fatal: path 'current/rules.md' (does not exist in|exists on disk, but not in) 'origin/main'$"
is "git show of the same place, by the folder the link leads to: the rules on the base" "$(git -C "$S/q/work" show origin/main:v2/rules.md)" "stop"
# A commit a repository does not hold, which SKILL.md has the session ask for before it reads a submodule's file at one:
# cat-file -e exits 1, and show says only that the path is on disk and not in the commit.
lacked=0123456789abcdef0123456789abcdef01234567
git -C "$S/q/work" cat-file -e "$lacked" 2>/dev/null; is "git cat-file -e of a commit the repository lacks: exit" "$?" 1
git -C "$S/q/work" cat-file -e "$Q1"; is "git cat-file -e of a commit the repository holds: exit" "$?" 0
has "git show of a file at a commit the repository lacks: git's words name the path, and not the missing commit" "$(git -C "$S/q/work" show "$lacked:rules.md" 2>&1)" "^fatal: path 'rules.md' exists on disk, but not in '$lacked'$"
# A submodule that is not checked out is a folder of the repository around it, and git answers there from that
# repository: SKILL.md has the session ask where it is, and for the commit, before it reads a file at one. The clone
# holds sub1 as git made it, an empty folder, and sub2 with a repository of its own in it.
git clone -q "$QR" "$S/q/subs"; git init -q "$S/q/subs/sub2"; printf 's\n' > "$S/q/subs/sub2/s.txt"; commit "$S/q/subs/sub2" 2026-12-01T09:00:00Z "sub"
at1=1111111111111111111111111111111111111111; at2="$(git -C "$S/q/subs/sub2" rev-parse HEAD)"
is "git rev-parse --show-prefix in a submodule that is not checked out: its path in the repository around it" "$(git -C "$S/q/subs/sub1" rev-parse --show-prefix)" "sub1/"
git -C "$S/q/subs/sub1" cat-file -e "$at1^{commit}" 2>/dev/null; is "git cat-file -e of a submodule's commit, where it is not checked out: exit" "$?" 128
has "git show of a file at a submodule's commit, where it is not checked out: git says only that the commit lacks the path" "$(git -C "$S/q/subs/sub1" show "$at1:docs/rules.md" 2>&1)" "^fatal: path 'docs/rules.md' (does not exist in|exists on disk, but not in) '$at1'$"
is "git rev-parse --show-prefix in a submodule with a repository of its own: an empty line" "$(git -C "$S/q/subs/sub2" rev-parse --show-prefix)|" "|"
git -C "$S/q/subs/sub2" cat-file -e "$at2^{commit}"; is "git cat-file -e of a commit the submodule's own repository holds: exit" "$?" 0
is "git show of a file at that commit: the file" "$(git -C "$S/q/subs/sub2" show "$at2:s.txt")" "s"
# A remote's branch with @{0} after it, in a clone that has no record of a fetch yet: git names no ref for it and exits
# 128 there, and it is refused as the starting point all the same, by the name before the @{.
git clone -q "$QR" "$S/q/fresh"
git -C "$S/q/fresh" rev-parse --symbolic-full-name 'origin/main@{0}' >/dev/null 2>&1; is "a remote's branch with @{0} after it, in a fresh clone: git exits 128 for it" "$?" 128
o="$(python3 "$C" rules "$S/q/fresh" origin/main --since 'origin/main@{0}' 2>/dev/null)"; is "rules, --since origin/main@{0} in a fresh clone: exit" "$?" 3
has "rules, --since origin/main@{0} in a fresh clone: refused as a remote's branch" "$(verdict "$o")" "^VERDICT: error \(usage: --since origin/main@\{0\} names a remote's branch, which every fetch moves"
# A push setting that begins with ^ keeps a push made by the settings from a ref of the remote. It is passed over: the
# branch may have been pushed to that ref before the setting was made, or by a push that names the place, so the branch
# a pattern names is asked for all the same. (One round of this script left such a branch out, and someone else's commits
# on it read as "no copy of it on a remote is ahead".)
qmine neg; git -C "$S/q/neg" config remote.origin.push 'refs/heads/*:refs/heads/me/*'; qtheirs neg "$QR" refs/heads/me/neg
is "a pattern that sends the branch to me/neg: git pushes it there" "$(g -C "$S/q/neg" push --dry-run --porcelain 2>/dev/null | grep -c ':refs/heads/me/neg	')" 1
o="$(qb neg)"; is "someone pushed to the branch a pattern sends this one to: exit" "$?" 1
is "someone pushed to the branch a pattern sends this one to: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/me/neg that neg lacks"
for bar in '^me/neg|1' '^refs/heads/me/neg|0' '^refs/heads/me/n*|0'; do
  git -C "$S/q/neg" config --replace-all remote.origin.push 'refs/heads/*:refs/heads/me/*'; git -C "$S/q/neg" config --add remote.origin.push "${bar%%|*}"
  is "the same, beside ${bar%%|*}: how many refs named me/neg git pushes to by the settings" "$(g -C "$S/q/neg" push --dry-run --porcelain 2>/dev/null | grep -c ':refs/heads/me/neg	')" "${bar##*|}"
  o="$(qb neg)"; is "beside ${bar%%|*}, someone's push to the branch the pattern names is still found: exit" "$?" 1
  is "beside ${bar%%|*}, someone's push to the branch the pattern names is still found: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/me/neg that neg lacks"
  hasnt "beside ${bar%%|*}: the setting is not said to be one the script cannot read" "$o" "cannot read"
done
git -C "$QR" update-ref -d refs/heads/me/neg
o="$(qb neg)"; is "beside a setting that begins with ^, the branch the pattern names was deleted on the remote: exit" "$?" 1
is "beside a setting that begins with ^, the branch the pattern names was deleted on the remote: verdict" "$(verdict "$o")" "VERDICT: origin/me/neg is gone from its remote"
# Git leaves the name and password out of most of what it says of an address, and not of all: of a git:// address it
# cannot look up it prints both, with what was written %40 as @ and the rest cut off where a %2F stood (seen on git
# 2.55.0 and Apple Git 2.54.0 on 2026-12-30, through a core.gitProxy stand-in that prints the host git hands it), and
# of a password written with a / in it git takes what follows for a path, and prints what stands before. No pattern
# takes every such form out, so where an address in the settings may hold a password, none of git's words are
# printed. The stand-in here says git's words for the fetch, so that these cases look no name up.
n=0
for form in 'alice:S3cret@|alice:S3cret@127.0.0.1:9' 'alice:S3%40cret@|alice:S3@cret@127.0.0.1:9' 'alice:S3 cret@|alice:S3 cret@127.0.0.1:9' 'alice:S3%2Fcret@|alice:S3' 'alice:S3/cret@|alice:S3'; do
  n=$((n + 1)); written="${form%%|*}"; looked="fatal: unable to look up ${form##*|} (port 9418) (nodename nor servname provided, or not known)"
  qmine "creds$n"; git -C "$S/q/creds$n" remote add fork "git://${written}127.0.0.1:9/hidden-path.git"; git -C "$S/q/creds$n" config "branch.creds$n.pushRemote" fork
  o="$(GIT_FAILS='* fetch * fork *' GIT_SAYS="$looked" PATH="$S/q/bin:$PATH" qb "creds$n" 2>&1)"; is "a remote whose address is written with $written, and git prints it its own way: it cannot tell" "$?" 3
  has "a remote whose address is written with $written: the note says that git's words are not printed, and why" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork failed, so what this checkout knows of fork may be stale: what git said is not printed, since an address in the settings git reads for this repository may hold a password: the same fetch by hand shows it\)$"
  is "a remote whose address is written with $written: no part of the name or the password is printed" "$(grep -cE 'alice|S3|cret' <<<"$o")" 0
done
qmine credsa; git -C "$S/q/credsa" config branch.credsa.pushRemote 'git://alice:S3%40cret@127.0.0.1:9/hidden-path.git'
o="$(GIT_FAILS='* fetch * +refs/heads/credsa:refs/catch-up-check/*' GIT_SAYS='fatal: unable to look up alice:S3@cret@127.0.0.1:9 (port 9418)' PATH="$S/q/bin:$PATH" qb credsa 2>&1)"; is "an address that holds a name and a password, and git prints both its own way: it cannot tell" "$?" 3
has "an address that holds a name and a password: the note says that git's words are not printed" "$o" "^note	refs/heads/credsa at the address credsa is set to be pushed to could not be read \(.*: what git said is not printed, since an address in the settings git reads for this repository may hold a password: the same fetch by hand shows it\)$"
is "an address that holds a name and a password: neither is printed, nor the path" "$(grep -cE 'alice|S3|cret|hidden-path' <<<"$o")" 0
# An address with a name and no password: git's words are printed as git said them, the name with them.
qmine named; git -C "$S/q/named" remote add fork 'git://alice@127.0.0.1:9/hidden-path.git'; git -C "$S/q/named" config branch.named.pushRemote fork
o="$(GIT_FAILS='* fetch * fork *' GIT_SAYS='fatal: unable to look up alice@127.0.0.1:9 (port 9418)' PATH="$S/q/bin:$PATH" qb named 2>&1)"; is "a remote whose address holds a name and no password: it cannot tell" "$?" 3
has "a remote whose address holds a name and no password: git's words are printed" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork failed, so what this checkout knows of fork may be stale: fatal: unable to look up alice@127\.0\.0\.1:9 \(port 9418\)\)$"
# The settings cannot be listed, so whether an address in them holds a password is not known: git's words are not printed.
qmine nolist; git -C "$S/q/nolist" remote add fork "$S/q/gone.git"; git -C "$S/q/nolist" config branch.nolist.pushRemote fork
o="$(qb nolist 2>&1)"; has "a remote that is not there: git's words say so" "$o" "^note	fork could not be fetched from, .* does not appear to be a git repository\)$"
o="$(GIT_FAILS='* config --list -z *' PATH="$S/q/bin:$PATH" qb nolist 2>&1)"; is "the same, where the settings cannot be listed: it cannot tell" "$?" 3
has "the same, where the settings cannot be listed: the note says that git's words are not printed, and why" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork failed, so what this checkout knows of fork may be stale: what git said is not printed: the settings git reads for this repository could not be listed, so whether an address in them holds a password is not known\)$"
hasnt "the same, where the settings cannot be listed: git's words are not printed" "$o" "does not appear to be a git repository"
# What git said of a failed fetch is read as git said it, and only what is printed is held back: a branch whose name
# holds NAME@, where an address in the settings is that NAME's, is answered for as any other branch is.
qmine at; git -C "$S/q/at" branch -m at bump/node@18; git -C "$S/q/at" remote add other 'https://node@127.0.0.1:9/x.git'
o="$(python3 "$C" base "$S/q/at" origin/main bump/node@18)"; is "a branch named bump/node@18 that was never pushed, beside an address of the user node: exit" "$?" 0
has "a branch named bump/node@18 that was never pushed: the note says it has no copy" "$o" "^note	bump/node@18 has no copy on a remote: origin has no branch of that name, and this checkout knows of none elsewhere$"
g -C "$S/q/at" push -q -u origin bump/node@18 2>/dev/null; git -C "$QR" update-ref -d refs/heads/bump/node@18
o="$(python3 "$C" base "$S/q/at" origin/main bump/node@18)"; is "the same branch, pushed and then deleted on its remote: exit" "$?" 1
is "the same branch, pushed and then deleted on its remote: verdict" "$(verdict "$o")" "VERDICT: origin/bump/node@18 is gone from its remote"
# --- rules and base: what an eighth review found
# e0 NAME starts a remote of its own, with v1 and v2 (a rules.md in each, and one in v1/docs), a folder dir, house.md,
# and a submodule sub at one commit; e1 commits that and makes the checkout; and e2 [PATH...] commits what the base
# then changed, and runs rules in the checkout from the first commit. The caller writes the links between the three.
e0() {
  EO="$S/q/e-$1-o"; EW="$S/q/e-$1"; git init -q "$EO"; git -C "$EO" symbolic-ref HEAD refs/heads/main
  mkdir -p "$EO/v1/docs" "$EO/v2" "$EO/dir" "$EO/sub"; printf 'old\n' > "$EO/v1/rules.md"; printf 'old, deep\n' > "$EO/v1/docs/rules.md"
  printf 'new\n' > "$EO/v2/rules.md"; printf 'x\n' > "$EO/dir/x"; printf 'house\n' > "$EO/house.md"
  git -C "$EO" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub
}
e1() { commit "$EO" 2026-12-01T10:00:00Z "start"; git clone -q "$EO" "$EW"; git -C "$EW" checkout -q -b topic; }
e2() { WHO="Someone Else" commit "$EO" 2026-12-05T10:00:00Z "the base changed"; python3 "$C" rules "$EW" origin/main --since "$(git -C "$EW" rev-parse HEAD)" "$@"; }
# A link moved from one file of a submodule to another, by its own text and by a folder on its way. Nothing of the
# submodule is in this repository to compare, so what the way holds after the submodule is all that tells the two apart.
e0 sub-text; ln -s sub/v1/rules.md "$EO/CLAUDE.md"; e1; ln -sfn sub/v2/rules.md "$EO/CLAUDE.md"
o="$(e2)"; is "rules, a link moved from one file of a submodule to another: exit" "$?" 1
has "rules, a link moved from one file of a submodule to another: the link is to be read again" "$o" "^reread	CLAUDE.md$"
has "rules, a link moved from one file of a submodule to another: the note names both files" "$o" "^note	on origin/main, CLAUDE.md leads into the submodule sub, to v2/rules.md there; at the starting point it leads into the submodule sub, to v1/rules.md there$"
e0 sub-folder; ln -s sub/v1 "$EO/cur"; ln -s cur/rules.md "$EO/CLAUDE.md"; e1; ln -sfn sub/v2 "$EO/cur"
o="$(e2)"; has "rules, a folder on a link's way moved within a submodule: the folder is to be read again" "$o" "^reread	cur$"
has "rules, a folder on a link's way moved within a submodule: the note names both files" "$o" "^note	on origin/main, CLAUDE.md leads into the submodule sub, to v2/rules.md there; at the starting point it leads into the submodule sub, to v1/rules.md there$"
# A folder that the base points below a submodule's top: the file is named from the submodule's top, where the link's
# own text holds only the last part of it.
e0 sub-deep; ln -s v1 "$EO/cur"; ln -s cur/docs/rules.md "$EO/AGENTS.md"; e1; ln -sfn sub/x "$EO/cur"
o="$(e2)"; has "rules, a folder pointed below a submodule's top: the note names the file from the submodule's top" "$o" "^note	on origin/main, AGENTS.md leads into the submodule sub, to x/docs/rules.md there; at the starting point it leads to v1/docs/rules.md$"
# A link to the submodule's own folder has nothing after the submodule to name.
e0 sub-top; ln -s sub "$EO/pin"; e1; ln -sfn v1 "$EO/pin"
o="$(e2 pin)"; has "rules, a link to a submodule's own folder, pointed at a folder: the note names the submodule alone" "$o" "^note	on origin/main, pin leads to v1; at the starting point it leads into the submodule sub$"
# A link moved from one place outside the repository to another: the place is named as the way is written from the
# repository's top, or as the full path that the link, or a folder on its way, holds.
e0 out-text; ln -s ../one/rules.md "$EO/CLAUDE.md"; e1; ln -sfn ../two/rules.md "$EO/CLAUDE.md"
o="$(e2)"; is "rules, a link moved from one place outside the repository to another: exit" "$?" 1
has "rules, a link moved from one place outside the repository to another: the note names both places" "$o" "^note	on origin/main, CLAUDE.md leads outside the repository, to \.\./two/rules\.md; at the starting point it leads outside the repository, to \.\./one/rules\.md$"
e0 out-full; ln -s /nowhere-1/rules.md "$EO/CLAUDE.md"; ln -s /nowhere-1 "$EO/away"; ln -s away/rules.md "$EO/AGENTS.md"; e1
ln -sfn /nowhere-2/rules.md "$EO/CLAUDE.md"; ln -sfn /nowhere-2 "$EO/away"
o="$(e2)"; has "rules, a link moved from one full path outside the checkout to another: the note names both paths" "$o" "^note	on origin/main, CLAUDE.md leads outside the repository, to /nowhere-2/rules\.md; at the starting point it leads outside the repository, to /nowhere-1/rules\.md$"
has "rules, a folder on a link's way moved from one full path outside the checkout to another: the note names both paths" "$o" "^note	on origin/main, AGENTS.md leads outside the repository, to /nowhere-2/rules\.md; at the starting point it leads outside the repository, to /nowhere-1/rules\.md$"
# The base puts a file where a folder on a link's way stood. No file that is compared differs, and the link reads
# differently all the same (a checkout of the base cannot open it), so that is exit 1 by itself.
e0 dir-to-file; ln -s dir/../house.md "$EO/CLAUDE.md"; e1; git -C "$EO" rm -rq dir; printf 'now a file\n' > "$EO/dir"
o="$(e2)"; is "rules, a file put where a folder on a link's way stood: exit" "$?" 1
is "rules, a file put where a folder on a link's way stood: the verdict counts the link" "$(verdict "$o")" "VERDICT: 1 link(s) among the repository's instructions lead elsewhere on origin/main"
has "rules, a file put where a folder on a link's way stood: the note says that the commit does not hold the place" "$o" "^note	on origin/main, CLAUDE.md leads to dir/\.\./house\.md, which the commit does not hold; at the starting point it leads to house\.md$"
hasnt "rules, a file put where a folder on a link's way stood: no file is to be read again" "$o" "^(reread|removed)	"
e0 gen-file; ln -s gen/../house.md "$EO/CLAUDE.md"; e1; mkdir "$EW/gen"; printf 'now a file\n' > "$EO/gen"
o="$(e2)"; is "rules, a file added at a name that a link's way goes on past: exit" "$?" 1
is "rules, a file added at a name that a link's way goes on past: the verdict counts the link" "$(verdict "$o")" "VERDICT: 1 link(s) among the repository's instructions lead elsewhere on origin/main"
has "rules, a file added at a name that a link's way goes on past: the note says what is so in each commit" "$o" "^note	on origin/main, CLAUDE.md leads to gen/\.\./house\.md, which the commit does not hold; at the starting point it goes on past gen, which is not in the commit, so where it leads cannot be told \(its way is gen/\.\./house\.md\)$"
hasnt "rules, a file added at a name that a link's way goes on past: the link is not listed as one that goes on past a name neither commit holds" "$o" "is a link that goes on past"
# Only the submodule's commit moved, and the link steps over the submodule: the file it reads did not change.
e0 sub-stepped; ln -s sub/../house.md "$EO/CLAUDE.md"; e1; git -C "$EO" update-index --cacheinfo 160000,2222222222222222222222222222222222222222,sub
o="$(e2)"; is "rules, a link that steps over a submodule whose commit moved: exit" "$?" 0
is "rules, a link that steps over a submodule whose commit moved: the base does hold the submodule at another commit" "$(git -C "$EO" ls-tree HEAD sub | cut -f1)" "160000 commit 2222222222222222222222222222222222222222"
is "rules, a link that steps over a submodule whose commit moved: verdict" "$(verdict "$o")" "VERDICT: the repository's instructions on origin/main are as they were"
# Twenty-one links that the base leads elsewhere: each gets a note of its own, where the notes of the other kinds stop at
# twenty of a kind and count the rest. A link with no such note is then one that leads where it led.
e0 many; n=1; while [[ "$n" -le 21 ]]; do mkdir "$EO/k$n"; ln -s ../v1/rules.md "$EO/k$n/CLAUDE.md"; n=$((n + 1)); done; e1
n=1; while [[ "$n" -le 21 ]]; do ln -sfn ../v2/rules.md "$EO/k$n/CLAUDE.md"; n=$((n + 1)); done
o="$(e2)"; is "rules, twenty-one links that the base leads elsewhere: each has a note of its own" "$(grep -cE '^note	on origin/main, k[0-9]+/CLAUDE\.md leads to v2/rules\.md; at the starting point it leads to v1/rules\.md$' <<<"$o")" 21
hasnt "rules, twenty-one links that the base leads elsewhere: no note counts links that lead elsewhere and are not listed" "$o" "more link\(s\) lead elsewhere"
has "rules, twenty-one links that the base leads elsewhere: the notes of where the links lead in either commit still stop at twenty" "$o" "^note	22 more link\(s\) are followed to what they point at, and are not listed$"
# A folder on a link's way that the base makes one of two links that lead to each other.
e0 endless; ln -s v1 "$EO/cur"; ln -s cur/rules.md "$EO/CLAUDE.md"; e1; ln -sfn loop "$EO/cur"; ln -s cur "$EO/loop"
o="$(e2)"; has "rules, a way that the base turns into links that lead to each other: the note says so, and where the link led" "$o" "^note	on origin/main, CLAUDE.md leads through more than 40 links; at the starting point it leads to v1/rules.md$"
# A token written where the user name stands in an http or https address is a whole credential, and git names it when
# it wants a password that it may not ask for (`fatal: could not read Password for 'https://TOKEN123@127.0.0.1:9':
# terminal prompts disabled`, from `git credential fill` with GIT_TERMINAL_PROMPT=0). A scheme in capitals is read as
# the same one (`git ls-remote HTTPS://127.0.0.1:9/x.git` tries that port), and a colon written %3A is a colon to git
# (`git fetch-pack --diag-url` prints the host and port of git://alice%3AS3cret@127.0.0.1:9/x.git as
# alice:S3cret@127.0.0.1:9, and the same for %3a). All of it on git 2.55.0 and Apple Git 2.54.0 on 2026-12-30. The
# stand-in says git's words for the fetch, so these cases reach for no address.
n=0
for form in "https://TOKEN123@|fatal: could not read Password for 'https://TOKEN123@127.0.0.1:9': terminal prompts disabled" \
    "http://TOKEN123@|fatal: could not read Password for 'http://TOKEN123@127.0.0.1:9': terminal prompts disabled" \
    "HTTPS://TOKEN123@|fatal: could not read Password for 'https://TOKEN123@127.0.0.1:9': terminal prompts disabled" \
    'git://alice%3AS3cret@|fatal: unable to look up alice:S3cret@127.0.0.1:9 (port 9418)' 'git://alice%3aS3cret@|fatal: unable to look up alice:S3cret@127.0.0.1:9 (port 9418)'; do
  n=$((n + 1)); written="${form%%|*}"
  qmine "tok$n"; git -C "$S/q/tok$n" remote add fork "${written}127.0.0.1:9/hidden-path.git"; git -C "$S/q/tok$n" config "branch.tok$n.pushRemote" fork
  o="$(GIT_FAILS='* fetch * fork *' GIT_SAYS="${form##*|}" PATH="$S/q/bin:$PATH" qb "tok$n" 2>&1)"; is "a remote whose address is written with $written, and git prints what stands there: it cannot tell" "$?" 3
  has "a remote whose address is written with $written: the note says that git's words are not printed, and why" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork failed, so what this checkout knows of fork may be stale: what git said is not printed, since an address in the settings git reads for this repository may hold a password: the same fetch by hand shows it\)$"
  is "a remote whose address is written with $written: nothing of what stands before the host is printed" "$(grep -cE 'TOKEN123|alice|S3|cret' <<<"$o")" 0
done
# The base's own remote written so: rules cannot fetch, and prints nothing of the token either.
qmine tokr; git -C "$S/q/tokr" config remote.origin.url 'https://TOKEN123@127.0.0.1:9/hidden-path.git'
o="$(GIT_FAILS='* fetch * origin *' GIT_SAYS="fatal: could not read Password for 'https://TOKEN123@127.0.0.1:9': terminal prompts disabled" PATH="$S/q/bin:$PATH" python3 "$C" rules "$S/q/tokr" origin/main --since "$(git -C "$S/q/tokr" rev-parse HEAD)" 2>&1)"; is "rules, the base's remote written with a token before the host, which cannot be fetched from: it cannot tell" "$?" 3
has "rules, the base's remote written with a token before the host: the verdict says that git's words are not printed" "$(verdict "$o")" "^VERDICT: error \(git fetch origin failed, so what this checkout knows of origin may be stale: what git said is not printed, since an address in the settings git reads for this repository may hold a password: the same fetch by hand shows it\)$"
is "rules, the base's remote written with a token before the host: the token is not printed" "$(grep -c 'TOKEN123' <<<"$o")" 0
# A link that only the base holds: the note says where it leads there, and that the starting point has no such link.
e0 link-added; e1; ln -s v1/rules.md "$EO/CLAUDE.md"
o="$(e2)"; is "rules, a link that only the base holds: exit" "$?" 1
has "rules, a link that only the base holds: the note says where it leads there" "$o" "^note	on origin/main, CLAUDE.md leads to v1/rules.md; at the starting point it is no link$"
# A name the commit lacks is not followed, whatever a checkout has there: the commit can hold the name in another case
# as a link, which a file system that ignores case opens in its place, and the checkout can hold a link of that name
# that is not committed. In the first two setups the file the link reads there, v1/house.md, changes on the base, and
# an earlier script answered exit 0 under a note that the house.md at the top was compared, or was not committed.
e0 over-case; printf 'the house of v1\n' > "$EO/v1/house.md"; ln -s v1/docs "$EO/docs"; ln -s Docs/../house.md "$EO/CLAUDE.md"; e1; printf 'a new house of v1\n' > "$EO/v1/house.md"
o="$(e2 2>/dev/null)"; is "rules, a link with .. after a name the commit holds in another case as a link: exit" "$?" 3
is "rules, a link with .. after a name the commit holds in another case as a link: the note says that where it leads cannot be told" "$(grep -F 'goes on past' <<<"$o")" "$(past_note CLAUDE.md Docs ../house.md)"
is "rules, a link with .. after a name the commit holds in another case as a link: verdict" "$(verdict "$o")" "$past_verdict"
hasnt "rules, a link with .. after a name the commit holds in another case as a link: no note says that a file was compared, or that the place is not committed" "$o" "compared as well|not committed"
e0 over-link; printf 'the house of v1\n' > "$EO/v1/house.md"; ln -s gen/../house.md "$EO/CLAUDE.md"; e1; ln -s v1/docs "$EW/gen"; printf 'a new house of v1\n' > "$EO/v1/house.md"
o="$(e2 2>/dev/null)"; is "rules, a link with .. after a name that is a link in the checkout and is not committed: exit" "$?" 3
is "rules, a link with .. after a name that is a link in the checkout and is not committed: the checkout reads the file that link leads to" "$(cat "$EW/CLAUDE.md")" "the house of v1"
is "rules, a link with .. after a name that is a link in the checkout and is not committed: the note says that where it leads cannot be told" "$(grep -F 'goes on past' <<<"$o")" "$(past_note CLAUDE.md gen ../house.md)"
is "rules, a link with .. after a name that is a link in the checkout and is not committed: verdict" "$(verdict "$o")" "$past_verdict"
hasnt "rules, a link with .. after a name that is a link in the checkout and is not committed: no note says that a file was compared, or that the place is not committed" "$o" "compared as well|not committed"
# The same link where the checkout has nothing at that name, and the house.md at the top changes on the base: the
# script answers the same, since it reads nothing of the checkout.
e0 over-none; ln -s gen/../house.md "$EO/CLAUDE.md"; e1; printf 'never rebase\n' > "$EO/house.md"
o="$(e2 2>/dev/null)"; is "rules, a link with .. after a name that nothing holds: exit" "$?" 3
is "rules, a link with .. after a name that nothing holds: the note says that where it leads cannot be told" "$(grep -F 'goes on past' <<<"$o")" "$(past_note CLAUDE.md gen ../house.md)"
# The same link in a folder below the top: the name it goes on past is named from the top, as the link is.
e0 past-below; mkdir "$EO/pkg"; printf 'the house of pkg\n' > "$EO/pkg/house.md"; ln -s gen/../house.md "$EO/pkg/CLAUDE.md"; e1; printf 'the house of pkg, changed\n' > "$EO/pkg/house.md"
o="$(e2 2>/dev/null)"; is "rules, a link in a folder below the top, with .. after a name that nothing holds: exit" "$?" 3
is "rules, a link in a folder below the top: the note names the name from the top" "$(grep -F 'goes on past' <<<"$o")" "$(past_note pkg/CLAUDE.md pkg/gen ../house.md)"
is "rules, a link in a folder below the top: the verdict names the link" "$(verdict "$o")" "VERDICT: error (no instruction file that was read differs on origin/main, and where 1 link(s) lead could not be told from the commits: pkg/CLAUDE.md)"
# A file, a folder, or a submodule of that name in another case, with house.md at the top changed on the base, and a
# link of that name in another case that only the base holds: the name itself is in neither commit, so each is the same.
for row in 'file|a file|printf "f\n" > "$EO/docs"|:' 'added|a link that only the base holds|:|ln -s v1/docs "$EO/docs"' 'Dir|a folder|:|:' 'Sub|a submodule|:|:'; do
  IFS='|' read -r on ow pre post <<<"$row"; om=Docs; if [[ "$on" == Dir || "$on" == Sub ]]; then om="$on"; fi
  e0 "over-$on"; eval "$pre"; ln -s "$om/../house.md" "$EO/CLAUDE.md"; e1; printf 'never rebase\n' > "$EO/house.md"; eval "$post"
  o="$(e2 2>/dev/null)"; is "rules, a link with .. after a name that is held in another case, as $ow: exit" "$?" 3
  is "rules, a link with .. after a name that is held in another case, as $ow: the note says that where it leads cannot be told" "$(grep -F 'goes on past' <<<"$o")" "$(past_note CLAUDE.md "$om" ../house.md)"
  is "rules, a link with .. after a name that is held in another case, as $ow: verdict" "$(verdict "$o")" "$past_verdict"
  hasnt "rules, a link with .. after a name that is held in another case, as $ow: no file is said to be compared for it" "$o" "^reread	|compared as well"
done
# Such a link beside something that was found: the note is printed, and the exit is that of what was found.
e0 past-differs; ln -s gen/../house.md "$EO/CLAUDE.md"; printf 'agents\n' > "$EO/AGENTS.md"; e1; printf 'agents, changed\n' > "$EO/AGENTS.md"
o="$(e2)"; is "rules, a link whose way goes on past a name neither commit holds, beside a file that differs: exit" "$?" 1
is "rules, such a link beside a file that differs: the note is printed" "$(grep -F 'goes on past' <<<"$o")" "$(past_note CLAUDE.md gen ../house.md)"
is "rules, such a link beside a file that differs: the file is to be read again, and the verdict counts it" "$(grep -E '^reread' <<<"$o")|$(verdict "$o")" "reread	AGENTS.md|VERDICT: 1 file(s) of the repository's instructions differ on origin/main"
e0 past-moved; ln -s gen/../house.md "$EO/CLAUDE.md"; ln -s dir/../house.md "$EO/AGENTS.md"; e1; git -C "$EO" rm -rq dir; printf 'now a file\n' > "$EO/dir"
o="$(e2)"; is "rules, such a link beside a link that leads elsewhere on the base: exit" "$?" 1
is "rules, such a link beside a link that leads elsewhere on the base: the note is printed" "$(grep -F 'is a link that goes on past' <<<"$o")" "$(past_note CLAUDE.md gen ../house.md)"
is "rules, such a link beside a link that leads elsewhere on the base: the verdict counts the link that leads elsewhere" "$(verdict "$o")" "VERDICT: 1 link(s) among the repository's instructions lead elsewhere on origin/main"
# Two such links, and a PATH that is in neither commit: the verdict counts each kind, and names them.
e0 past-two; ln -s gen/../house.md "$EO/CLAUDE.md"; ln -s Dir/../house.md "$EO/AGENTS.md"; e1
o="$(e2 nosuch.md 2>/dev/null)"; is "rules, two links that go on past a name neither commit holds, and a path in neither commit: exit" "$?" 3
is "rules, two such links: each has its note" "$(grep -F 'is a link that goes on past' <<<"$o")" "$(past_note AGENTS.md Dir ../house.md)
$(past_note CLAUDE.md gen ../house.md)"
is "rules, two such links and a path in neither commit: the verdict counts both kinds" "$(verdict "$o")" "VERDICT: error (no instruction file that was read differs on origin/main, and 1 path(s) given are in neither commit: nosuch.md, and where 2 link(s) lead could not be told from the commits: AGENTS.md, CLAUDE.md)"
# Where the two commits differ on such a link, it leads elsewhere, and the note of where it leads on the base says
# which commit lacks the name: the base removed the folder, the base added it, and the base holds a link of that
# way that the starting point does not hold. That is exit 1, and the link is not listed among those above.
e0 past-gone; ln -s dir/../house.md "$EO/CLAUDE.md"; e1; git -C "$EO" rm -rq dir
o="$(e2)"; is "rules, a folder on a link's way that the base removed, with .. after it: exit" "$?" 1
has "rules, a folder on a link's way that the base removed: the note says that the way goes on past it on the base" "$o" "^note	on origin/main, CLAUDE.md goes on past dir, which is not in the commit, so where it leads cannot be told \(its way is dir/\.\./house\.md\); at the starting point it leads to house\.md$"
is "rules, a folder on a link's way that the base removed: the verdict counts the link" "$(verdict "$o")" "VERDICT: 1 link(s) among the repository's instructions lead elsewhere on origin/main"
hasnt "rules, a folder on a link's way that the base removed: the link is not listed as one that goes on past a name neither commit holds" "$o" "is a link that goes on past"
e0 past-came; ln -s gen/../house.md "$EO/CLAUDE.md"; e1; mkdir "$EO/gen"; printf 'x\n' > "$EO/gen/x"
o="$(e2)"; is "rules, a folder on a link's way that the base added, with .. after it: exit" "$?" 1
has "rules, a folder on a link's way that the base added: the note says that the way went on past it at the starting point" "$o" "^note	on origin/main, CLAUDE.md leads to house\.md; at the starting point it goes on past gen, which is not in the commit, so where it leads cannot be told \(its way is gen/\.\./house\.md\)$"
hasnt "rules, a folder on a link's way that the base added: the link is not listed as one that goes on past a name neither commit holds" "$o" "is a link that goes on past"
e0 past-added; e1; ln -s gen/../house.md "$EO/CLAUDE.md"
o="$(e2)"; is "rules, a link that only the base holds, whose way goes on past a name the commit lacks: exit" "$?" 1
has "rules, a link that only the base holds, whose way goes on past a name the commit lacks: the note says both" "$o" "^note	on origin/main, CLAUDE.md goes on past gen, which is not in the commit, so where it leads cannot be told \(its way is gen/\.\./house\.md\); at the starting point it is no link$"
# The base rewrites the link so that it no longer goes that way, and adds a folder of the name: "neither commit holds"
# would be untrue of it, and the link is not listed so.
e0 past-text; ln -s gen/../house.md "$EO/CLAUDE.md"; e1; ln -sfn house.md "$EO/CLAUDE.md"; mkdir "$EO/gen"; printf 'x\n' > "$EO/gen/x"
o="$(e2)"; is "rules, a link that went on past a name the base now holds, rewritten on the base: exit" "$?" 1
has "rules, a link that went on past a name the base now holds, rewritten on the base: the note says where it leads in each commit" "$o" "^note	on origin/main, CLAUDE.md leads to house\.md; at the starting point it goes on past gen, which is not in the commit, so where it leads cannot be told \(its way is gen/\.\./house\.md\)$"
hasnt "rules, a link that went on past a name the base now holds, rewritten on the base: no note says that neither commit holds the name" "$o" "is a link that goes on past"
# A PATH that is in neither commit, beside a link that leads elsewhere: what was found is the answer, and it is exit 1.
e0 absent-moved; ln -s dir/../house.md "$EO/CLAUDE.md"; e1; git -C "$EO" rm -rq dir; printf 'now a file\n' > "$EO/dir"
o="$(e2 nosuch.md)"; is "rules, a path in neither commit beside a link that leads elsewhere: exit" "$?" 1
has "rules, a path in neither commit beside a link that leads elsewhere: the note names the path" "$o" "^note	nosuch.md is in neither commit, so nothing could be compared for it: "
is "rules, a path in neither commit beside a link that leads elsewhere: the verdict counts the link" "$(verdict "$o")" "VERDICT: 1 link(s) among the repository's instructions lead elsewhere on origin/main"
# An upstream read by its own name, at a remote with a name whose address holds a password: git's words for that fetch
# are withheld as they are for any other.
qmine credsu; git -C "$S/q/credsu" remote add fork 'git://alice:S3cret@127.0.0.1:9/hidden-path.git'
git -C "$S/q/credsu" config branch.credsu.remote fork; git -C "$S/q/credsu" config branch.credsu.merge refs/pull/1/head
o="$(GIT_FAILS='* fetch * fork *' GIT_SAYS='fatal: unable to look up alice:S3cret@127.0.0.1:9 (port 9418)' PATH="$S/q/bin:$PATH" qb credsu 2>&1)"; is "an upstream read by its own name at a remote whose address holds a password: it cannot tell" "$?" 3
has "an upstream read by its own name at a remote whose address holds a password: the note says that git's words are not printed" "$o" "^note	credsu's upstream, fork refs/pull/1/head, could not be read \(.*: what git said is not printed, since an address in the settings git reads for this repository may hold a password: the same fetch by hand shows it\)$"
is "an upstream read by its own name at a remote whose address holds a password: neither the name nor the password is printed" "$(grep -cE 'alice|S3cret' <<<"$o")" 0
# --- git's words: what a ninth review found
# A clone made with --filter lacks objects, and git fetches one when it is read. What git says of that fetch can hold
# a password as what it says of any other can, so it goes through the same test. Here the clone's own remote becomes a
# git:// address with a password, and a stand-in for core.gitProxy prints the host git hands it and fails, so that no
# address is reached for. The base is on a second remote, which is a folder.
e0 lazy; ln -s v1/rules.md "$EO/CLAUDE.md"; commit "$EO" 2026-12-01T10:00:00Z "start"
git -C "$EO" config uploadpack.allowFilter true; git -C "$EO" config uploadpack.allowAnySHA1InWant true
printf '%s\n' '#!/bin/sh' 'echo "proxy was handed: $1" >&2; exit 1' > "$S/q/proxy"; chmod +x "$S/q/proxy"
git clone -q --no-checkout --filter=blob:none "file://$EO" "$EW"; LZ="$(git -C "$EW" rev-parse HEAD)"
ln -sfn v2/rules.md "$EO/CLAUDE.md"; WHO="Someone Else" commit "$EO" 2026-12-05T10:00:00Z "the base changed"
git -C "$EW" remote add up "$EO"; git -C "$EW" fetch -q up
git -C "$EW" config core.gitProxy "$S/q/proxy"; git -C "$EW" config remote.origin.url 'git://alice:S3cret@127.0.0.1:9/hidden-path.git'
has "a clone made with --filter, whose own remote holds a password: git says both of the fetch it starts for a link it lacks" "$(git -C "$EW" cat-file blob "$LZ:CLAUDE.md" 2>&1)" "^proxy was handed: alice:S3cret@127\.0\.0\.1:9$"
o="$(python3 "$C" rules "$EW" up/main --since "$LZ" 2>&1)"; is "rules in a clone made with --filter, whose own remote holds a password and cannot be reached: exit" "$?" 3
has "rules in a clone made with --filter: the verdict names the link, and says that git's words are not printed" "$(verdict "$o")" "^VERDICT: error \(git could not read the link CLAUDE.md in ${LZ:0:12} of $EW: what git said is not printed, since an address in the settings git reads for this repository may hold a password: the same command by hand shows it\)$"
is "rules in a clone made with --filter: neither the name nor the password is printed" "$(grep -cE 'alice|S3cret' <<<"$o")" 0
# Each other place that prints what git said of a command that failed withholds it in the same way. The stand-in
# fails the one call named, in the words the proxy's stand-in printed above.
e0 said; ln -s v1/rules.md "$EO/CLAUDE.md"; ln -s v1 "$EO/cur"; ln -s cur/rules.md "$EO/AGENTS.md"; e1; printf 'newer\n' > "$EO/v1/rules.md"
o="$(e2)"; is "rules, two links to one file, one of them by way of a folder that is a link: exit" "$?" 1
git -C "$EW" config remote.other.url 'git://alice:S3cret@127.0.0.1:9/hidden-path.git'; SF="$(git -C "$EW" rev-parse HEAD)"
for row in "rules|* merge-base --is-ancestor *|git merge-base failed in $EW" "rules|* diff-tree -r --no-renames --name-status *|git diff-tree failed in $EW" \
    "rules|* log --first-parent *|git log failed in $EW" "rules|* diff-tree -r --no-renames --raw *|git could not list the links in [0-9a-f]{12} of $EW" \
    "rules|* cat-file blob $(git -C "$EO" rev-parse HEAD:CLAUDE.md) *|git could not read the link CLAUDE.md in [0-9a-f]{12} of $EW" \
    "rules|* cat-file blob $(git -C "$EO" rev-parse HEAD:cur) *|git could not read the link cur in [0-9a-f]{12} of $EW" \
    "rules|* ls-tree -z *|git could not list the top in [0-9a-f]{12} of $EW" "base|* rev-list --count *|git rev-list failed in $EW" \
    "base|* status --porcelain=v1 *|git status failed in $EW" "gap|* log -1 --format=%cI refs/heads/topic *|cannot read branch topic in $EW"; do
  IFS='|' read -r pc pf pw <<<"$row"
  case "$pc" in rules) a=(rules "$EW" origin/main --since "$SF");; base) a=(base "$EW" origin/main topic);; *) a=(gap --now "$NOW" --repo "$EW" --branch topic);; esac
  o="$(GIT_FAILS="$pf" GIT_SAYS='proxy was handed: alice:S3cret@127.0.0.1:9' PATH="$S/q/bin:$PATH" python3 "$C" "${a[@]}" 2>&1)"; is "$pc, where git fails at [$pf] in words that hold a password: exit" "$?" 3
  has "$pc, where git fails at [$pf]: the verdict names what failed, and says that git's words are not printed" "$(verdict "$o")" "^VERDICT: error \($pw: what git said is not printed, since an address in the settings git reads for this repository may hold a password: the same command by hand shows it\)$"
  is "$pc, where git fails at [$pf]: neither the name nor the password is printed" "$(grep -cE 'alice|S3cret' <<<"$o")" 0
done
# Where the folder is no repository there are no settings of its own to list, and git's words are tested alone.
o="$(GIT_FAILS='* rev-parse --git-dir *' GIT_SAYS="fatal: could not read Password for 'https://TOKEN123@127.0.0.1:9': terminal prompts disabled" PATH="$S/q/bin:$PATH" python3 "$C" rules "$EW" origin/main --since "$SF" 2>&1)"; is "rules, where git cannot read the repository and says a token in an address: exit" "$?" 3
is "rules, where git cannot read the repository and says a token in an address: the verdict says that git's words are not printed" "$(verdict "$o")" "VERDICT: error (cannot read $EW as a git repository: what git said is not printed, since its own words hold a name or a token in an address: the same command by hand shows it)"
# Git may not ask at a terminal in any call that reads the repository: a fetch that git starts by itself would wait
# there. The stand-in writes down what each call was made with, and its first word: every call names the repository
# with -C but the one that asks whether a name is fit for a branch, which reads nothing.
mkdir "$S/q/envbin"; printf '%s\n' '#!/bin/sh' "echo \"\${GIT_TERMINAL_PROMPT-unset} \$1\" >> \"$S/q/prompt-seen\"" "exec \"$(command -v git)\" \"\$@\"" > "$S/q/envbin/git"; chmod +x "$S/q/envbin/git"
o="$(unset GIT_TERMINAL_PROMPT; PATH="$S/q/envbin:$PATH" python3 "$C" rules "$EW" origin/main --since "$SF")"
is "rules: every call of git that reads the repository is made with terminal prompts off, and there are more than ten" "$(grep -v '^unset check-ref-format$' "$S/q/prompt-seen" | sort -u | tr '\n' '|')$(( $(wc -l < "$S/q/prompt-seen") > 10 ))" "0 -C|1"
# A name that git takes from a credential.username setting, or from a credential helper, stands in no address that a
# setting holds, and git says the same words of it (`git credential fill` with such a setting and
# GIT_TERMINAL_PROMPT=0 on git 2.55.0 and Apple Git 2.54.0, by tests/catch-up/probe-git-names-a-token.sh). So a line
# of git's that itself holds an http, https, ftp, or ftps address with an @ in it is not printed, whatever the
# settings hold.
n=0
for setting in 'credential.username' 'credential.https://127.0.0.1:9.username'; do
  n=$((n + 1)); qmine "cred$n"; git -C "$S/q/cred$n" remote add fork 'https://127.0.0.1:9/hidden-path.git'; git -C "$S/q/cred$n" config "branch.cred$n.pushRemote" fork; git -C "$S/q/cred$n" config "$setting" TOKEN123
  o="$(GIT_FAILS='* fetch * fork *' GIT_SAYS="fatal: could not read Password for 'https://TOKEN123@127.0.0.1:9': terminal prompts disabled" PATH="$S/q/bin:$PATH" qb "cred$n" 2>&1)"; is "a token held in $setting, which git says in an address: it cannot tell" "$?" 3
  has "a token held in $setting: the note says that git's words are not printed, and why" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork failed, so what this checkout knows of fork may be stale: what git said is not printed, since its own words hold a name or a token in an address: the same fetch by hand shows it\)$"
  is "a token held in $setting: the token is not printed" "$(grep -c 'TOKEN123' <<<"$o")" 0
done
# Git quotes the whole line of a credential helper that tells it to quit, and that line can hold a password (both
# gits, by the same probe): a line that quotes a helper is not printed.
qmine credh; git -C "$S/q/credh" remote add fork 'https://127.0.0.1:9/hidden-path.git'; git -C "$S/q/credh" config branch.credh.pushRemote fork
git -C "$S/q/credh" config credential.helper '!f() { echo password=S3cret; echo quit=1; }; f'
o="$(GIT_FAILS='* fetch * fork *' GIT_SAYS="fatal: credential helper '!f() { echo password=S3cret; echo quit=1; }; f' told us to quit" PATH="$S/q/bin:$PATH" qb credh 2>&1)"; is "a credential helper's line that git quotes: it cannot tell" "$?" 3
has "a credential helper's line that git quotes: the note says that git's words are not printed, and why" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork failed, so what this checkout knows of fork may be stale: what git said is not printed, since it quotes a credential helper's line, which can hold a password: the same fetch by hand shows it\)$"
is "a credential helper's line that git quotes: the password is not printed" "$(grep -c 'S3cret' <<<"$o")" 0
# The same for rules, in git's words for an http and an ftp address (`git credential fill` says them, by the same
# probe). The last row is a stand-in's words: a scheme in capitals and ftps were not seen in what git says.
qmine credr; git -C "$S/q/credr" config remote.origin.url 'https://127.0.0.1:9/hidden-path.git'; git -C "$S/q/credr" config credential.username TOKEN123
for said in "fatal: could not read Password for 'https://TOKEN123@127.0.0.1:9': terminal prompts disabled" "fatal: could not read Password for 'http://TOKEN123@127.0.0.1:9': terminal prompts disabled" \
    "fatal: could not read Password for 'ftp://TOKEN123@127.0.0.1:9': terminal prompts disabled" 'fatal: no answer from "FTPS://TOKEN123@127.0.0.1:9/x.git"'; do
  o="$(GIT_FAILS='* fetch * origin *' GIT_SAYS="$said" PATH="$S/q/bin:$PATH" python3 "$C" rules "$S/q/credr" origin/main --since "$(git -C "$S/q/credr" rev-parse HEAD)" 2>&1)"; is "rules, where git says [$said] of the fetch: it cannot tell" "$?" 3
  is "rules, where git says [$said] of the fetch: the verdict says that git's words are not printed" "$(verdict "$o")" "VERDICT: error (git fetch origin failed, so what this checkout knows of origin may be stale: what git said is not printed, since its own words hold a name or a token in an address: the same fetch by hand shows it)"
  is "rules, where git says [$said] of the fetch: the token is not printed" "$(grep -c 'TOKEN123' <<<"$o")" 0
done
# A name before the host of an http or https address is seen in the settings with a / in it as well, which git reads
# as the start of the path, and prints whole.
qmine tokslash; git -C "$S/q/tokslash" remote add fork 'https://TOK/EN123@127.0.0.1:9/hidden-path.git'; git -C "$S/q/tokslash" config branch.tokslash.pushRemote fork
o="$(GIT_FAILS='* fetch * fork *' GIT_SAYS="fatal: unable to access 'https://TOK/EN123@127.0.0.1:9/hidden-path.git/': Failed to connect to 127.0.0.1 port 9 after 0 ms: Couldn't connect to server" PATH="$S/q/bin:$PATH" qb tokslash 2>&1)"; is "a remote whose address holds a name with a / in it before the host: it cannot tell" "$?" 3
has "a remote whose address holds a name with a / in it before the host: the note says that an address in the settings may hold a password" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork failed, so what this checkout knows of fork may be stale: what git said is not printed, since an address in the settings git reads for this repository may hold a password: the same fetch by hand shows it\)$"
is "a remote whose address holds a name with a / in it before the host: no part of it is printed" "$(grep -cE 'TOK|EN123' <<<"$o")" 0
# An ssh address holds a user's name and no password: nothing is withheld for one, in the settings or in what is said.
qmine sshn; git -C "$S/q/sshn" remote add fork 'ssh://git@127.0.0.1:9/hidden-path.git'; git -C "$S/q/sshn" config branch.sshn.pushRemote fork
o="$(GIT_FAILS='* fetch * fork *' GIT_SAYS='git@127.0.0.1: Permission denied (publickey).' PATH="$S/q/bin:$PATH" qb sshn 2>&1)"; is "a remote at an ssh address with a user's name: it cannot tell" "$?" 3
has "a remote at an ssh address with a user's name: what was said is printed, the name with it" "$o" "^note	fork could not be fetched from, so the branch's copy there is not compared \(git fetch fork failed, so what this checkout knows of fork may be stale: git@127\.0\.0\.1: Permission denied \(publickey\)\.\)$"
# --- what SKILL.md and the README say
skill="$(tr -s ' \n' ' ' < "$ROOT/skills/catch-up/SKILL.md")"
has "SKILL.md: on the short path, pr is run for each piece that has a pull request or an issue" "$skill" "Away under 24 hours:.* run Step 3's .base. for each branch, and its .pr. for each piece that has a pull request or an issue"
has "SKILL.md: on the short path, a note of gap that a branch or a notes file changed means go on" "$skill" "Away under 24 hours:.* If one exits 1 or 3, or .gap. printed such a note, go on\."
has "SKILL.md: on the short path, the one line is the report, and the last message of the turn" "$skill" "Away under 24 hours:.* That line is this path's report, and Step 5's rule about the last message holds for it: if the turn then goes on with the work, its last message is that line again, followed by \*\*Since the report:\*\* and what was done\."
has "SKILL.md: a link that rules did not compare is read where it is, and is said not to have been compared with the base" "$skill" "A .note. from .rules. that a link is not compared \(it points outside the repository, leads to a place that neither commit holds, or goes on past a name that neither commit holds\), or that it leads into a submodule, names rules the script could not compare: read that file where it is, and say under \"Not checked\" that it was not compared with the base\."
has "SKILL.md: for a link that a note of where it leads on the base is about, the item on the changed rules says what to read" "$skill" "For a link that an .on <remote>/<base>,. note is about, item 2 below says what to read in its place\."
has "SKILL.md: the script reads commits, and a link that goes on past a name neither commit holds is could not tell" "$skill" "The script reads commits, and never what only a checkout has: of a link that .goes on past. a name neither commit holds \(an uncommitted folder, file, or link, or a name the commit holds in another case\) it cannot tell where the link leads, and the file behind it may have changed on the base\. When .rules. found nothing else, it exits 3 for such a link, and its verdict counts them: the rules are then \"could not tell\", and never \"as they were\"\."
has "SKILL.md: a link that passes through another link needs nothing more" "$skill" "A .note. that a link passes through another link says that the second is compared too, and needs nothing more\."
has "SKILL.md: links that are counted and not listed, a way through more than 40 links, a push setting that cannot be read, and a ref in the way, are not checked, and the ref is not deleted" "$skill" "A .note. that counts links it does not list, one that a link's way passes through more than 40 links, a .note. from .base. that a push setting is one the script cannot read, and one that a ref named .refs/catch-up-check. is in the way, each go under \"Not checked\": the last names a command that deletes the ref, which is not run before the report\."
has "SKILL.md: a removed file is no longer followed, and the report says so" "$skill" "A file it printed as .removed. is no longer on the base: stop following it, and say so in the report\."
has "SKILL.md: where a reread link leads on the base is taken from the notes of rules" "$skill" "A .reread. path that is a link prints the place it points to there, and not the rules behind it: where the link leads on the base is in the notes of .rules.\."
has "SKILL.md: a link that leads elsewhere on the base is read at the new place, and the old file is no longer followed unless it is still among the instructions" "$skill" "A .note. that begins .on <remote>/<base>,. says it of a link that leads elsewhere there than at the starting point \(.on origin/main, CLAUDE\.md leads to v2/rules\.md; at the starting point it leads to v1/rules\.md.\): read the file at the first place with the same command, and stop following the file at the second, unless it is still among the instructions on the base: it is an instruction file by its own name \(.CLAUDE\.md., .AGENTS\.md., or .CONTRIBUTING\.md., or a file under .\.github. or .\.claude.\), it was given to .rules. as a path, or another link leads to it there \(by that link's own .on <remote>/<base>,. note, or by its .is a link to. note when it has none\)\."
has "SKILL.md: a link that leads elsewhere can be all that rules found" "$skill" "Such a note can be all that .rules. found: it exits 1 for a link that leads elsewhere also when no file it compared differs, and its verdict then counts those links\."
has "SKILL.md: a link with no such note leads where it led, since each link that leads elsewhere has one" "$skill" "A link with no such note leads where it led: each link that leads elsewhere on the base has one, however many there are\. The place is the one its .is a link to. note names, when that note is among those listed\."
has "SKILL.md: a link that leads to nothing the base can show is not checked, and the old file is not followed" "$skill" "When an .on <remote>/<base>,. note says that on the base the link .leads outside the repository., leads to a place .which the commit does not hold., or leads .through more than 40 links., the rules behind it are not on the base to read: say so in the report, under \"Not checked\", and do not follow the file the link led to before, unless it is still among the instructions on the base as above\."
has "SKILL.md: a link that on the base goes on past a name the commit lacks is not checked, and the old file is still followed" "$skill" "When it says that on the base the link .goes on past. a name .which is not in the commit., where it leads there cannot be told from the commits: say so under \"Not checked\", and go on following the file it led to before, read from the base, when the base holds it: the link may lead there still\."
has "SKILL.md: a link the base replaced with a file, and one it leads into a submodule" "$skill" "When it says the link .is no link. there, the path is either printed as .removed., and is gone from the base as said above, or holds a file of its own on the base, and what .show. printed for it is the rules\. When it says the link .leads into the submodule <path>, to <file> there., the rules are that file of the submodule, named from the submodule's top as the way to it is written, and are read as a submodule's file is\."
has "SKILL.md: a reread path that is a submodule is read in the submodule's own repository, once two commands have shown it is there and holds the commit" "$skill" "A .reread. path that is a submodule fails there with .fatal: bad object.: .git -C <repo> ls-tree <remote>/<base> <path>. prints the commit the base holds it at, and its files are read in the submodule's own repository at that commit \(.git -C <repo>/<path> show <commit>:<file>.\), once two commands have shown that the repository is there and holds the commit: .git -C <repo>/<path> rev-parse --show-prefix. prints an empty line \(where the submodule is not checked out it prints .<path>/., and git answers there from the repository around it\), and .git -C <repo>/<path> cat-file -e '<commit>\^\{commit\}'. exits 0\."
has "SKILL.md: without the two commands, what show says reads as a file the submodule dropped, and a failed one is not checked" "$skill" "Without them, .show. says only that the file .does not exist in. the commit, or .exists on disk, but not in. it, which reads as a file the submodule dropped\. When either fails, the question goes under \"Not checked\"\."
has "SKILL.md: a submodule's file that show cannot read though both commands passed is not checked, and is not reported as dropped" "$skill" "When both pass and .show. still fails for the file a note names, the way to it holds a .\.\.. or passes a link inside the submodule, and is written as the link has it, which is no path .show. can read: the question goes under \"Not checked\" then too, and the file is not reported as one the submodule dropped\."
has "SKILL.md: the one write is the fetch, with the refs of the script's own" "$skill" "The one write is the .git fetch. that the check script runs, with the refs of its own that it fetches into and deletes again\."
has "SKILL.md: --since is a time or a commit's id, and never the base's name" "$skill" "never the name .<remote>/<base>.: the first command's fetch moves it"
has "SKILL.md: the copy of the base wants the checkout's absolute path" "$skill" ".<repo>. is the checkout's absolute path"
has "SKILL.md: a copy of the base that cannot be made is not checked" "$skill" "If the copy cannot be made.* goes under \"Not checked\""
readme="$(cat "$ROOT/README.md")"
has "README: the plugin's commands name catch-up" "$readme" "invoked as .*/stavxyz:catch-up"
has "README: the symlink install links catch-up" "$readme" '^ln -s "\$PWD/skills/skills/catch-up" +~/\.claude/skills/catch-up$'
has "README: the bare names include catch-up" "$readme" "bare name \(.*/catch-up"

# A failing case can name a path in the scratch directory, so only a run without one removes it.
if [[ "${CATCH_UP_TEST_KEEP:-}" == 1 ]]; then echo "the scratch directory is kept: $S"; elif [[ "$fail" -eq 0 && -d "$S" ]]; then rm -rf "$S"; fi
echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
