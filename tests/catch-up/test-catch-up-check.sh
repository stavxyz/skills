#!/usr/bin/env bash
# test-catch-up-check.sh: tests skills/catch-up/catch-up-check.py.
#
# Usage: tests/catch-up/test-catch-up-check.sh
# Exit 0 if every case passes. It works on transcripts and repositories it
# writes itself under the system temp folder, reaches no network (the remote
# it fetches from is a folder beside them, and gh is a stub on PATH that
# prints canned answers), and starts no session. Scratch directories are
# left there.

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
o="$(base --since 2026-12-14T23:59:59Z)"; has "one made a second later had not" "$o" "^since	$START	what this checkout's copy of origin/main held before its record of fetches begins, which is after 2026-12-14T23:59:59Z$"
is "since a time before that fetch: every commit it brought counts, also the ones dated earlier" "$(verdict "$o")" "VERDICT: 4 commit(s) reached origin/main since then; 2 commit(s) that topic lacks touch files it changes"
o="$(base --since 2026-12-15T01:59:59+02:00)"; has "a time in another zone is the same moment" "$o" "^since	$START	"
o="$(base --since 2026-11-01)"; has "a date alone is midnight UTC" "$o" "^since	$START	what this checkout's copy of origin/main held before its record of fetches begins, which is after 2026-11-01T00:00:00Z$"
for bad in "--since nonsense" "--since" "--since $TIP --since $TIP" "--since 2999-01-01" "--fetch-timeout 0" "--fetch-timeout soon" "--frob 1"; do
  # shellcheck disable=SC2086  # the words of one case are separate arguments
  o="$(base $bad 2>/dev/null)"; is "base $bad: exit" "$?" 3; has "base $bad: a usage error" "$(verdict "$o")" "^VERDICT: error \(usage: "
done
o="$(base --since 2999-01-01 2>/dev/null)"; is "base, a time later than now: said" "$(verdict "$o")" "VERDICT: error (usage: --since 2999-01-01T00:00:00Z is later than now)"
o="$(python3 "$C" base "$W" origin/main 2>/dev/null)"; is "base with no branch named: exit" "$?" 3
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
o="$(rules --since 2026-12-13T00:00:00Z)"; is "rules since a time before this checkout fetched the change: exit" "$?" 1
has "rules since a time: the same starting point as base" "$o" "^since	$START	what this checkout's copy of origin/main held before its record of fetches begins, which is after 2026-12-13T00:00:00Z$"
o="$(rules --since 2026-12-15T00:00:00Z)"; is "rules since a time after this checkout fetched the change: exit" "$?" 0
o="$(rules --since 2999-01-01 2>/dev/null)"; is "rules, a time later than now: exit" "$?" 3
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
# The case this is for: a commit dated before the session went away, and pushed while it was away.
mine "$S/c/away"; WAS="$(git -C "$S/c/away" rev-parse origin/main)"
printf 'one, theirs\n' > "$O2/src/app.py"; printf 'rules, changed\n' > "$O2/CLAUDE.md"; WHO="Someone Else" commit "$O2" 2026-12-05T10:00:00Z "made before the gap, pushed during it"; g -C "$O2" push -q origin main
o="$(GIT_COMMITTER_DATE=2026-12-20T00:00:00Z python3 "$C" base "$S/c/away" origin/main topic --since 2026-12-06T21:14:00Z)"; is "a commit dated before the time and fetched after it: exit" "$?" 1
has "a commit dated before the time and fetched after it: the count starts at what the checkout held" "$o" "^since	$WAS	what this checkout's copy of origin/main held before its record of fetches begins, which is after 2026-12-06T21:14:00Z$"
is "a commit dated before the time and fetched after it: it counts, and it touches the branch's file" "$(verdict "$o")" "VERDICT: 1 commit(s) reached origin/main since then; 1 commit(s) that topic lacks touch files it changes"
o="$(python3 "$C" rules "$S/c/away" origin/main --since 2026-12-06T21:14:00Z)"; is "rules, a rule dated before the time and fetched after it: exit" "$?" 1
has "rules, a rule dated before the time and fetched after it: read it again" "$o" "^reread	CLAUDE.md$"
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

# A fetch that fails, or never ends, is "could not tell"
git clone -q "$R" "$S/cut"; git -C "$S/cut" checkout -q -b topic; git -C "$S/cut" remote set-url origin "$S/nowhere.git"
o="$(python3 "$C" base "$S/cut" origin/main topic 2>/dev/null)"; is "base, the fetch fails: exit" "$?" 3
has "base, the fetch fails: it says the copy may be stale" "$(verdict "$o")" "^VERDICT: error \(git fetch origin failed, so what this checkout knows of origin may be stale: "
o="$(python3 "$C" rules "$S/cut" origin/main --since "$START" 2>/dev/null)"; is "rules, the fetch fails: exit" "$?" 3
REAL="$(command -v git)"; mkdir -p "$S/slow" "$S/slower"
printf '#!/bin/sh\ncase " $* " in *" fetch "*) exec sleep 30 ;; esac\nexec "%s" "$@"\n' "$REAL" > "$S/slow/git"
printf '#!/bin/sh\ncase " $* " in *" fetch "*) sleep 30 & echo $! > "%s"; wait ;; esac\nexec "%s" "$@"\n' "$S/slower/helper" "$REAL" > "$S/slower/git"
chmod +x "$S/slow/git" "$S/slower/git"
o="$(PATH="$S/slow:$PATH" python3 "$C" base "$W" origin/main topic --fetch-timeout 1 2>/dev/null)"; is "base, the fetch never ends: exit" "$?" 3
has "base, the fetch never ends: it says so" "$(verdict "$o")" "^VERDICT: error \(git fetch origin did not finish in 1 seconds, so what this checkout knows of origin may be stale "
o="$(PATH="$S/slower:$PATH" python3 "$C" rules "$W" origin/main --since "$MID" --fetch-timeout 1 2>/dev/null)"; is "rules, the fetch never ends and its helper keeps the pipe open: exit" "$?" 3
has "rules, the fetch never ends and its helper keeps the pipe open: it says so" "$(verdict "$o")" "did not finish in 1 seconds"
kill -0 "$(cat "$S/slower/helper")" 2>/dev/null; is "a fetch that is stopped takes the helper it started with it" "$?" 1
o="$(python3 "$C" 2>&1)"; has "the usage text names base" "$o" "catch-up-check.py base REPO BASE BRANCH"; has "the usage text names rules" "$o" "catch-up-check.py rules REPO BASE --since"
has "the usage text names pr" "$o" "catch-up-check.py pr OWNER/REPO NUMBER --since TIME"; has "the usage text names related" "$o" "catch-up-check.py related OWNER/REPO NUMBER --since TIME \[PATH\.\.\.\]"

# --- SKILL.md's commands for a copy of the base, run as it writes them
mkdir "$S/k" "$S/k/scratch"; KR="$S/k/remote.git"; KO="$S/k/other"; KW="$S/k/work"
git init -q --bare "$KR"; git -C "$KR" symbolic-ref HEAD refs/heads/main
git init -q "$KO"; git -C "$KO" symbolic-ref HEAD refs/heads/main; git -C "$KO" remote add origin "$KR"
mkdir "$KO/tests"; printf 'one\n' > "$KO/a.txt"; printf 't1\n' > "$KO/tests/t.sh"; printf 'tests export-ignore\n' > "$KO/.gitattributes"
commit "$KO" 2026-12-01T10:00:00Z "start"; g -C "$KO" push -q origin main
git clone -q "$KR" "$KW"; git -C "$KW" checkout -q -b topic; printf 'mine\n' > "$KW/a.txt"; printf 'new\n' > "$KW/untracked.txt"
printf 'two\n' > "$KO/a.txt"; printf 't2\n' > "$KO/tests/t.sh"; commit "$KO" 2026-12-09T10:00:00Z "moved"; g -C "$KO" push -q origin main
o="$(python3 "$C" base "$KW" origin/main topic)"; tip="$(awk -F'\t' '$1 == "base" {print $3}' <<<"$o")"
is "base prints the commit its fetch brought the base to" "$tip" "$(git -C "$KO" rev-parse HEAD)"
state() { git -C "$KW" status --porcelain; git -C "$KW" rev-parse HEAD; git -C "$KW" for-each-ref; git -C "$KW" worktree list | wc -l; }
before="$(state)"
recipe="$(awk '/^   ```bash$/ {on = 1; next} /^   ```$/ {on = 0} on' "$ROOT/skills/catch-up/SKILL.md")"
has "SKILL.md gives commands that copy the base into a scratch folder" "$(tr '\n' ' ' <<<"$recipe")" "git clone .*--no-checkout <repo> <scratch>/base .*checkout .*--detach <base commit>"
# shellcheck disable=SC2016  # the names are for the shell that runs the commands
recipe="$(sed -e 's|<repo>|"$KW"|g' -e 's|<scratch>|"$KS"|g' -e 's|<base commit>|"$tip"|g' <<<"$recipe")"
KW="$KW" KS="$S/k/scratch" tip="$tip" bash -c "$recipe" >/dev/null 2>&1; is "SKILL.md's commands for a copy of the base: exit" "$?" 0
is "the copy holds the base's files as they are now, the ones git archive leaves out too" "$(cat "$S/k/scratch/base/a.txt" "$S/k/scratch/base/tests/t.sh" 2>&1 | tr '\n' ' ')" "two t2 "
is "the checkout, its branches, and its worktrees are as they were" "$(state)" "$before"
mkdir "$S/k/arch"; git -C "$KW" archive origin/main | tar -x -C "$S/k/arch"
is "git archive, which the copy is not made with, leaves out what the repository marks export-ignore" "$([[ -e "$S/k/arch/a.txt" && ! -e "$S/k/arch/tests" ]] && echo yes || echo no)" yes

# --- pr and related: gh is a stub that prints what a file under $GH_CANNED holds for the call, and writes the call down
mkdir -p "$S/gh/bin" "$S/gh/none" "$S/gh/slow" "$S/gh/canned" "$S/gh/null" "$S/gh/loop" "$S/gh/cut"; export GH_CANNED="$S/gh/canned"
cat > "$S/gh/bin/gh" <<'SHEOF'
#!/bin/sh
[ "$1" = api ] || { echo "gh stub: only api is canned" >&2; exit 2; }
shift; path=""; query=""; number=""; cursor=""
while [ $# -gt 0 ]; do
  case "$1" in
    --jq) shift ;;
    -f|-F) case "$2" in query=*) query="$2" ;; n=*) number="${2#n=}" ;; c=*) cursor=" ${2#c=}" ;; q=*) printf 'search\t%s\n' "${2#q=}" >> "$GH_CANNED/asked" ;; esac; shift ;;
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
file="$GH_CANNED/$(printf %s "$name" | tr -c 'A-Za-z0-9' '_')"
[ -f "$file.fails" ] && { cat "$file.fails" >&2; exit 1; }
[ -f "$file" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
cat "$file"
SHEOF
printf '#!/bin/sh\nexec sleep 30\n' > "$S/gh/slow/gh"; chmod +x "$S/gh/bin/gh" "$S/gh/slow/gh"
python3 - "$S/gh" <<'PYEOF'
import json, os, re, sys
home = sys.argv[1]
def put(name, answer, lines=False, fails=False, raw=False, folder="canned"):
    path = os.path.join(home, folder, re.sub(r"[^A-Za-z0-9]", "_", name) + (".fails" if fails else ""))
    with open(path, "w") as f:
        f.write(answer if fails or raw else "".join(json.dumps(row) + "\n" for row in answer) if lines else json.dumps(answer))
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
put("repos/o/r/issues/8", {"title": "Old work", "state": "closed", "pull_request": {}, "closed_at": "2026-12-02T00:00:00Z"})
put("repos/o/r/pulls/8", {"merged": True, "merged_at": "2026-12-02T00:00:00Z", "merged_by": {"login": "merger"}, "merge_commit_sha": "e" * 40,
                          "head": {"sha": B, "ref": "old", "repo": None}})
put("repos/o/r/issues/8/timeline?per_page=100", [{"event": "merged", "created_at": "2026-12-02T00:00:00Z", "actor": {"login": "merger"}}], lines=True)
# 9: an issue closed as not planned during the gap
put("repos/o/r/issues/9", {"title": "A bug", "state": "closed", "state_reason": "not_planned", "closed_at": "2026-12-16T00:00:00Z", "closed_by": {"login": "closer"}})
put("repos/o/r/issues/9/timeline?per_page=100", [{"event": "closed", "created_at": "2026-12-16T00:00:00Z", "actor": {"login": "closer"}, "state_reason": "not_planned"}], lines=True)
# 10: a host with no list of pushes; 11: more pushes than one page, all since; 16: pushes, one of which has no time
for n in (10, 11, 16):
    put(f"repos/o/r/issues/{n}", {"title": "Work", "state": "open", "pull_request": {}})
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
    put(f"repos/o/r/issues/{n}", {"title": "Odd", "state": "open"})
put("repos/o/r/issues/14/timeline?per_page=100", "<html>502</html>\n", raw=True)
put("repos/o/r/issues/15/timeline?per_page=100", [{"event": "commented", "created_at": "2026-12-12T08:00:00Z"}, "not an entry"], lines=True)
put("repos/o/r/issues/17", {"title": "Reworded", "state": "open", "updated_at": "2026-12-20T00:00:00Z"})
put("repos/o/r/issues/17/timeline?per_page=100", [], lines=True)
put("repos/o/r/issues/18/timeline?per_page=100", [{"event": "pinned"}], lines=True)
put("repos/o/r/issues/19", [])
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
put("graphql related 7", asked({"__typename": "PullRequest", "closingIssuesReferences": {"totalCount": 3, "nodes": [
    issue(3, [other(7, state="OPEN", createdAt="2026-12-01T00:00:00Z"),
              other(12, state="OPEN", createdAt="2026-12-13T00:00:00Z"),
              other(13, state="MERGED", createdAt="2026-11-01T00:00:00Z", mergedAt="2026-11-02T00:00:00Z", closedAt="2026-11-02T00:00:00Z")], title="The bug"),
    issue(4, [other(12, state="OPEN", createdAt="2026-12-13T00:00:00Z")], total=5, title="The same bug, upstream", state="CLOSED", stateReason="COMPLETED",
          closedAt="2026-12-18T00:00:00Z", repository={"nameWithOwner": "o/other"})]}}))
put("repos/o/r/pulls/7/files?per_page=100", [{"filename": "src/a.py"}, {"filename": "docs/b.md"}, {"filename": "odd\tname.txt"},
                                             {"filename": "src/new.py", "previous_filename": "src/old.py"}], lines=True)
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
# related, for a number that is neither: GitHub answers with an error and exits clean
put("graphql related 99", {"data": {"repository": {"issueOrPullRequest": None}}, "errors": [{"message": "Could not resolve to an issue or pull request with the number of 99."}]})
# Three more hosts, for the issue 9 and a path: a search with no list in it, one that never ends, and a pull request whose files stop short
for folder in ("null", "loop", "cut"):
    put("graphql related 9", nine, folder=folder)
put("graphql search", {"data": {"search": None}}, folder="null")
for name in ("graphql search", "graphql search LOOP"):
    put(name, page([other(40, mergedAt="2026-12-20T00:00:00Z", files=files("unrelated.txt"))], 700, "LOOP", more=True), folder="loop")
put("graphql search", page([other(26, mergedAt="2026-12-22T00:00:00Z", files=files(*generated, total=150))], 1), folder="cut")
put("repos/o/r/pulls/26/files?per_page=100", [{"filename": f"gen/{n}.txt"} for n in range(120)], lines=True, folder="cut")
PYEOF
SINCE=2026-12-10T00:00:00Z
ghc() { PATH="$S/gh/bin:$PATH" python3 "$C" "$@"; }
o="$(ghc pr o/r 7 --since "$SINCE")"; is "pr, a busy pull request: exit" "$?" 1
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
has "pr, a timeline that is not JSON: said" "$(verdict "$o")" "^VERDICT: error \(gh printed something that is not JSON for repos/o/r/issues/14/timeline"
o="$(ghc pr o/r 15 --since "$SINCE" 2>/dev/null)"; is "pr, a timeline that holds something that is no entry: exit" "$?" 3
is "pr, a timeline that holds something that is no entry: verdict" "$(verdict "$o")" "VERDICT: error (the timeline of o/r#15 holds something that is not an entry)"
o="$(ghc pr o/r 16 --since "$SINCE" 2>/dev/null)"; is "pr, a push with no time, and no --head: exit" "$?" 3
has "pr, a push with no time: none of the pushes is trusted, and the note says so" "$o" "^note	pushes to b16 could not be read \(GitHub did not print a list of pushes with their times\), so only --head"
o="$(ghc pr o/r 16 --since "$SINCE" --head aaaaaaa)"; is "pr, a push with no time, and the head it knew: exit" "$?" 0
o="$(ghc pr o/r 17 --since "$SINCE")"; is "pr, nothing listed and an update since: exit" "$?" 1
has "pr, nothing listed and an update since: a note to read the title and description again" "$o" "^note	GitHub says o/r#17 was updated 2026-12-20T00:00:00Z, and no push, event, or comment since 2026-12-10T00:00:00Z accounts for that: read its title and description again$"
is "pr, nothing listed and an update since: verdict" "$(verdict "$o")" "VERDICT: 1 thing(s) happened on o/r#17 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 17 --since 2026-12-20T00:00:00Z)"; is "pr, an update at the time itself: exit" "$?" 0
o="$(ghc pr o/r 18 --since "$SINCE" 2>/dev/null)"; is "pr, only an entry with no time: exit" "$?" 3
is "pr, only an entry with no time: it could not tell" "$(verdict "$o")" "VERDICT: error (nothing was found on o/r#18 since 2026-12-10T00:00:00Z, and 1 entry(ies) of o/r#18 carry no time)"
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
o="$(ghc related o/r 31 --since "$SINCE")"; is "related, an issue closed since by nobody's pull request: exit" "$?" 1
has "related, an issue closed since: its state, with the reason" "$o" "^state	closed 2026-12-16T00:00:00Z \(not planned\)$"
is "related, an issue closed since: the issue itself is the news" "$(verdict "$o")" "VERDICT: 1 issue(s) or pull request(s) around o/r#31 are news since 2026-12-10T00:00:00Z"
# A list that was cut short, with no news in the part that was read, is "could not tell"
o="$(ghc related o/r 32 --since "$SINCE" 2>/dev/null)"; is "related, closing pull requests that were not read, and no news: exit" "$?" 3
is "related, closing pull requests that were not read, and no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#32 since 2026-12-10T00:00:00Z, and only 0 of the 25 pull requests that close o/r#32 were read)"
o="$(ghc related o/r 33 --since "$SINCE" 2>/dev/null)"; is "related, issues that were not read, and no news: exit" "$?" 3
is "related, issues that were not read, and no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#33 since 2026-12-10T00:00:00Z, and only 0 of the 60 issues it closes were read)"
o="$(ghc related o/r 34 --since "$SINCE" 2>/dev/null)"; is "related, an answer with no list of issues: exit" "$?" 3
is "related, an answer with no list of issues: verdict" "$(verdict "$o")" "VERDICT: error (GitHub did not list the issues o/r#34 closes)"
o="$(ghc related o/r 35 --since "$SINCE" 2>/dev/null)"; is "related, an answer with no list of closing pull requests: exit" "$?" 3
is "related, an answer with no list of closing pull requests: verdict" "$(verdict "$o")" "VERDICT: error (GitHub did not list the pull requests that close o/r#35)"
o="$(GH_CANNED="$S/gh/null" ghc related o/r 9 lib/ --since "$SINCE" 2>/dev/null)"; is "related, a search that answers with no list: exit" "$?" 3
is "related, a search that answers with no list: verdict" "$(verdict "$o")" "VERDICT: error (GitHub did not list the pull requests merged into o/r since 2026-12-10T00:00:00Z)"
o="$(GH_CANNED="$S/gh/loop" ghc related o/r 9 lib/ --since "$SINCE" 2>/dev/null)"; is "related, more merged pull requests than it reads, and no news: exit" "$?" 3
is "related, more merged pull requests than it reads, and no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and only 10 of the 700 pull requests merged since then were read)"
is "related: it reads ten pages of the search and stops" "$(grep -c '^api.graphql search' "$S/gh/loop/asked")" 10
o="$(GH_CANNED="$S/gh/cut" ghc related o/r 9 lib/ --since "$SINCE" 2>/dev/null)"; is "related, files that could not all be read, and no news: exit" "$?" 3
is "related, files that could not all be read, and no news: verdict" "$(verdict "$o")" "VERDICT: error (no news was found around o/r#9 since 2026-12-10T00:00:00Z, and only 120 of the 150 files of o/r#26 were read, and none of those is one this work changes or relies on)"
o="$(ghc related o/r 99 --since "$SINCE" 2>/dev/null)"; is "related, an answer with an error in it: exit" "$?" 3
has "related, an answer with an error in it: GitHub's words" "$(verdict "$o")" "^VERDICT: error \(GitHub answered a query with an error: Could not resolve to an issue or pull request with the number of 99\.\)$"
o="$(ghc related o/r 5 --since "$SINCE" 2>/dev/null)"; is "related, a call gh fails: exit" "$?" 3
has "related, a call gh fails: the verdict names the call" "$(verdict "$o")" "^VERDICT: error \(gh api graphql failed: gh: Not Found \(HTTP 404\)\)$"
o="$(ghc related o/r 7 2>/dev/null)"; is "related, no --since: exit" "$?" 3
has "related, no --since: the verdict says it is the usage" "$(verdict "$o")" "^VERDICT: error \(usage: related OWNER/REPO NUMBER --since TIME"

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
