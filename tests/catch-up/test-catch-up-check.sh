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

o="$(base)"; is "base, nothing moved: exit" "$?" 0
is "base, nothing moved: verdict" "$(verdict "$o")" "VERDICT: nothing reached origin/main since then, and no copy of topic on a remote is ahead of it"
has "base says which remote it fetched" "$o" "^fetched	origin$"
has "base prints the commit the base is at" "$o" "^base	origin/main	$START$"
has "with no --since it starts where the branch left the base" "$o" "^since	$START	where topic left origin/main$"
has "a branch level with the base is behind by nothing" "$o" "^behind	0	commit\(s\) on origin/main that topic lacks$"
has "and ahead by its own commits" "$o" "^ahead	1	commit\(s\) on topic that origin/main lacks$"
has "the files the branch changes are counted" "$o" "^files	10	file\(s\) topic changes$"
has "a branch that was never pushed has no copy" "$o" "^note	topic has no copy on a remote that this checkout knows$"
o="$(rules --since "$START")"; is "rules, nothing moved: exit" "$?" 0
is "rules, nothing moved: verdict" "$(verdict "$o")" "VERDICT: the repository's instructions on origin/main are as they were"
hasnt "rules, nothing moved: no file to read again" "$o" "^(reread|removed|rule|note)	"

# Someone else lands a pull request that changes two of the branch's files, a direct commit that changes seven, and new rules.
git -C "$O" checkout -q -b fix; printf 'one, theirs\n' > "$O/src/app.py"; printf 'odd, theirs\n' > "$O/src/"$'odd\tname \303\251.py'; printf 'r\n' > "$O/docs/readme.md"
WHO="Someone Else" commit "$O" 2026-12-09T10:00:00Z "fix the app"
git -C "$O" checkout -q main
GIT_AUTHOR_DATE=2026-12-10T10:00:00Z GIT_COMMITTER_DATE=2026-12-10T10:00:00Z git -c user.name="Someone Else" -c user.email=t@example.invalid -c commit.gpgsign=false -C "$O" merge -q --no-ff -m "Merge pull request #7" fix
MERGE="$(git -C "$O" rev-parse HEAD)"
for n in 1 2 3 4 5 6 7; do printf 'f, theirs\n' > "$O/src/f$n.py"; done; printf 'two, theirs\n' > "$O/src/util.py"
WHO="Someone Else" commit "$O" 2026-12-12T10:00:00Z "tidy"; MID="$(git -C "$O" rev-parse HEAD)"
printf 'rules, changed\n' > "$O/CLAUDE.md"; printf 'ci, changed\n' > "$O/.github/workflows/ci.yml"; printf 'u\n' > "$O/docs/unrelated.md"
WHO="Someone Else" commit "$O" 2026-12-14T10:00:00Z "new rules"; TIP="$(git -C "$O" rev-parse HEAD)"
g -C "$O" push -q origin main
is "before the command runs, this checkout has not seen the push" "$(git -C "$W" rev-parse origin/main)" "$START"
o="$(base)"; is "base, the base moved: exit" "$?" 1
is "base, the base moved: verdict" "$(verdict "$o")" "VERDICT: 4 commit(s) reached origin/main, and 2 of those on its first-parent line touch files topic changes"
has "its fetch brought the base up to date" "$o" "^base	origin/main	$TIP$"
has "behind counts every commit the branch lacks" "$o" "^behind	4	commit"
has "moved counts them, and how many are on the first-parent line" "$o" "^moved	4	commit\(s\) reached origin/main since then, 3 of them on its first-parent line$"
has "a merge is listed with what it brought in: date, author, subject, and the shared files, with a tab in a name made printable" "$o" "^touch	${MERGE:0:12}	2026-12-10T10:00:00Z	Someone Else	Merge pull request #7	src/app.py, src/odd\?name é.py$"
has "a commit that changes more than five shared files names five and counts the rest" "$o" "^touch	${MID:0:12}	2026-12-12T10:00:00Z	Someone Else	tidy	src/f1.py, src/f2.py, src/f3.py, src/f4.py, src/f5.py, and 2 more$"
is "a commit that changes none of the branch's files is not listed, and the newest is first" "$(grep '^touch' <<<"$o" | cut -f2 | tr '\n' ' ')" "${MID:0:12} ${MERGE:0:12} "
touches="$(grep '^touch' <<<"$o")"

# The user's git settings, and a subfolder given as the repository, change nothing.
git -C "$W" config diff.relative true; git -C "$W" config diff.renames copies; git -C "$W" config color.ui always
git -C "$W" config log.showSignature true; git -C "$W" config diff.ignoreSubmodules all; git -C "$W" config log.date relative
o="$(python3 "$C" base "$W/src" origin/main topic)"; is "base from a subfolder, under odd settings: exit" "$?" 1
is "base from a subfolder, under odd settings: the same commits and files" "$(grep '^touch' <<<"$o")" "$touches"
has "base from a subfolder, under odd settings: the same count of files" "$o" "^files	10	"
o="$(python3 "$C" rules "$W/src" origin/main --since "$START")"; is "rules from a subfolder, under odd settings: exit" "$?" 1
has "rules from a subfolder, under odd settings: names are from the top" "$o" "^reread	CLAUDE.md$"
for k in diff.relative diff.renames color.ui log.showSignature diff.ignoreSubmodules log.date; do git -C "$W" config --unset "$k"; done

# --since as a commit and as a time
o="$(base --since "$TIP")"; is "since the base's own tip: exit" "$?" 0
is "since the base's own tip: nothing reached it, and the branch is still behind" "$(verdict "$o")" "VERDICT: nothing reached origin/main since then, and no copy of topic on a remote is ahead of it; topic is 4 commit(s) behind origin/main"
has "since a commit: the since line says so" "$o" "^since	$TIP	the commit given$"
hasnt "since the base's own tip: nothing touches" "$o" "^touch"
o="$(base --since "$MID")"; is "since an earlier commit: exit" "$?" 1
is "since an earlier commit: only what came after it" "$(verdict "$o")" "VERDICT: 1 commit(s) reached origin/main, and 0 of those on its first-parent line touch files topic changes"
o="$(base --since 2026-12-11T00:00:00Z)"; is "since a time: exit" "$?" 1
has "since a time: the commit the base's first-parent line was at" "$o" "^since	$MERGE	where its first-parent line stood at 2026-12-11T00:00:00Z, going by commit dates, which whoever commits sets$"
is "since a time: what came after it" "$(verdict "$o")" "VERDICT: 2 commit(s) reached origin/main, and 1 of those on its first-parent line touch files topic changes"
o="$(base --since 2026-12-10T10:00:00Z)"; has "a commit made at the time given was there by then" "$o" "^since	$MERGE	"
o="$(base --since 2026-12-10T09:59:59Z)"; has "one made a second later was not" "$o" "^since	$START	"
o="$(base --since 2026-12-10T11:59:59+02:00)"; has "a time in another zone is the same moment" "$o" "^since	$START	"
o="$(base --since 2026-11-01)"; is "since a date before the first commit: exit" "$?" 1
has "since a date before the first commit: all of the base counts" "$o" "^since	the beginning	no commit on its first-parent line is as old as 2026-11-01T00:00:00Z, so all of it counts$"
has "since a date before the first commit: every commit is counted" "$o" "^moved	5	commit\(s\) reached origin/main since then, 4 of them"
for bad in "--since nonsense" "--since" "--since $TIP --since $TIP" "--fetch-timeout 0" "--fetch-timeout soon" "--frob 1"; do
  # shellcheck disable=SC2086  # the words of one case are separate arguments
  o="$(base $bad 2>/dev/null)"; is "base $bad: exit" "$?" 3; has "base $bad: a usage error" "$(verdict "$o")" "^VERDICT: error \(usage: "
done
o="$(python3 "$C" base "$W" origin/main 2>/dev/null)"; is "base with no branch named: exit" "$?" 3
o="$(python3 "$C" base "$W" origin/main nope 2>/dev/null)"; is "base with a branch that does not exist: exit" "$?" 3; has "base with a branch that does not exist: says so" "$(verdict "$o")" "has no local branch nope"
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
o="$(rules --since 2026-12-13T00:00:00Z)"; is "rules since a time before the change: exit" "$?" 1
o="$(rules --since 2026-12-15T00:00:00Z)"; is "rules since a time after the change: exit" "$?" 0
o="$(rules --since 2026-11-01)"; is "rules since before the first commit: exit" "$?" 1
is "rules since before the first commit: every instruction file there is" "$(verdict "$o")" "VERDICT: 3 file(s) of the repository's instructions differ on origin/main"
o="$(rules 2>/dev/null)"; is "rules with no --since: exit" "$?" 3; has "rules with no --since: a usage error" "$(verdict "$o")" "^VERDICT: error \(usage: rules "
printf 'a\n' > "$O/docs/AGENTS.md"; mkdir -p "$O/deep/er" "$O/.claude"; printf 'c\n' > "$O/deep/er/CONTRIBUTING.md"; printf '{}\n' > "$O/.claude/settings.json"
printf 'not one\n' > "$O/src/CLAUDE.md.txt"; printf 'nor this\n' > "$O/src/MYCLAUDE.md"; git -C "$O" rm -q docs/CLAUDE.md
WHO="Someone Else" commit "$O" 2026-12-16T10:00:00Z "more rules"; g -C "$O" push -q origin main; MORE="$(git -C "$O" rev-parse HEAD)"
o="$(rules --since "$TIP")"; is "rules, files added and one removed: exit" "$?" 1
is "rules: files of those names at any depth, everything under .claude and .github, and the removed one" "$(grep -E '^(reread|removed)' <<<"$o" | tr '\n\t' ' :')" "reread:.claude/settings.json reread:deep/er/CONTRIBUTING.md reread:docs/AGENTS.md removed:docs/CLAUDE.md "
printf 'rules, changed again\n' > "$O/CLAUDE.md"; WHO="Someone Else" commit "$O" 2026-12-17T10:00:00Z "try a rule"
printf 'rules, changed\n' > "$O/CLAUDE.md"; WHO="Someone Else" commit "$O" 2026-12-18T10:00:00Z "take it back"; g -C "$O" push -q origin main
o="$(rules --since "$MORE")"; is "rules changed and changed back: exit" "$?" 0
has "rules changed and changed back: the commits are listed" "$o" "^rule	[0-9a-f]{12}	2026-12-17T10:00:00Z	Someone Else	try a rule	CLAUDE.md$"
has "rules changed and changed back: a note says so" "$o" "^note	2 commit\(s\) changed the repository's instructions and left them as they were$"
is "rules changed and changed back: verdict" "$(verdict "$o")" "VERDICT: the repository's instructions on origin/main are as they were"
NOWTIP="$(git -C "$O" rev-parse HEAD)"

# Someone else pushes to the branch itself
g -C "$W" push -q origin topic
o="$(base --since "$NOWTIP")"; is "the branch's copy on the remote is level: exit" "$?" 0
has "the branch's copy on the remote is level: the line says so" "$o" "^pushed	origin/topic	0	commit\(s\) there that topic lacks$"
hasnt "a branch with a copy gets no note that it has none" "$o" "has no copy"
git -C "$O" fetch -q origin; git -C "$O" checkout -q -b topic origin/topic; printf 'theirs\n' > "$O/src/mine.py"
WHO="Someone Else" commit "$O" 2026-12-19T10:00:00Z "a push to your branch"; g -C "$O" push -q origin topic; git -C "$O" checkout -q main
o="$(base --since "$NOWTIP")"; is "someone pushed to the branch: exit" "$?" 1
is "someone pushed to the branch: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) on origin/topic that topic lacks"
has "someone pushed to the branch: the newest commit there" "$o" "^pushed	origin/topic	1	commit\(s\) there that topic lacks	newest	[0-9a-f]{12}	2026-12-19T10:00:00Z	Someone Else	a push to your branch$"
o="$(base)"; is "the base moved and someone pushed: verdict names both" "$(verdict "$o" | grep -c 'reached origin/main.*; 1 commit(s) on origin/topic that topic lacks$')" 1
# An upstream of another name is a copy too, and the base is never one.
g -C "$W" push -q origin topic:refs/heads/elsewhere; git -C "$W" branch -q --set-upstream-to=origin/elsewhere topic
o="$(base --since "$NOWTIP")"; has "the branch's upstream is a copy, whatever its name" "$o" "^pushed	origin/elsewhere	0	"
git -C "$W" branch -q --set-upstream-to=origin/main topic
o="$(base --since "$NOWTIP")"; hasnt "a branch that tracks the base does not have the base as its copy" "$o" "^pushed	origin/main"
git -C "$W" branch -q --set-upstream-to=origin/elsewhere topic
# The copies are deleted on the remote.
g -C "$O" push -q origin :topic :elsewhere
o="$(base --since "$NOWTIP")"; is "the branch's copies were deleted on the remote: exit" "$?" 1
is "the branch's copies were deleted on the remote: verdict" "$(verdict "$o")" "VERDICT: origin/elsewhere is gone from its remote; origin/topic is gone from its remote"
has "the branch's copies were deleted on the remote: a note each" "$o" "^note	origin/topic is gone from its remote: the branch was deleted there, as a merged pull request's often is$"
o="$(base --since "$NOWTIP")"; is "a later run still knows the upstream is gone: exit" "$?" 1
is "a later run still knows the upstream is gone, and no longer the other copy" "$(verdict "$o")" "VERDICT: origin/elsewhere is gone from its remote"
git -C "$W" branch -q --unset-upstream topic

# The base itself is deleted on the remote, for each subcommand. (One fetch drops every deleted branch, so one at a time.)
g -C "$O" push -q origin :release
o="$(python3 "$C" base "$W" origin/release topic)"; is "base, the base was deleted on the remote: exit" "$?" 1
is "base, the base was deleted on the remote: verdict" "$(verdict "$o")" "VERDICT: origin/release is gone from its remote"
has "base, the base was deleted on the remote: a note" "$o" "^note	origin/release is gone from its remote: the branch was deleted or renamed there$"
g -C "$O" push -q origin :stable
o="$(python3 "$C" rules "$W" origin/stable --since "$START")"; is "rules, the base was deleted on the remote: exit" "$?" 1
is "rules, the base was deleted on the remote: verdict" "$(verdict "$o")" "VERDICT: origin/stable is gone from its remote"

# More commits touch the branch's files than are shown.
for n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22; do printf '%s\n' "$n" > "$O/src/f1.py"; WHO="Someone Else" commit "$O" "2026-12-20T10:00:$((n + 10))Z" "edit $n"; done
g -C "$O" push -q origin main
o="$(base)"; is "24 commits touch the branch's files: 20 are listed, and a line counts the rest" "$(grep -cE '^touch	[0-9a-f]{12}	' <<<"$o") $(grep -c '^touch	4 older commit(s) that touch its files are not listed$' <<<"$o")" "20 1"
has "the newest is listed first" "$(grep -m1 '^touch' <<<"$o")" "	edit 22	src/f1.py$"
has "the verdict counts all of them" "$(verdict "$o")" "and 24 of those on its first-parent line touch files topic changes"

# The base is rewritten: the commit the session knew is no longer on it.
git -C "$O" reset -q --hard "$MID"; printf 'another history\n' > "$O/docs/other.md"; WHO="Someone Else" commit "$O" 2026-12-21T10:00:00Z "rewritten"; g -C "$O" push -q --force origin main
o="$(base --since "$NOWTIP")"; is "the base was rewritten: exit" "$?" 1
has "the base was rewritten: a note names the commit that is gone from it" "$o" "^note	${NOWTIP:0:12} is not on origin/main: origin/main was rewritten since, or that commit was never on it$"
is "the base was rewritten: verdict" "$(verdict "$o")" "VERDICT: 1 commit(s) reached origin/main, and 0 of those on its first-parent line touch files topic changes; origin/main does not hold the commit given"
o="$(rules --since "$NOWTIP")"; is "rules after a rewrite compares the two trees: exit" "$?" 1
has "rules after a rewrite: the note" "$o" "^note	${NOWTIP:0:12} is not on origin/main"
has "rules after a rewrite: what differs between them" "$o" "^removed	docs/AGENTS.md$"

# A fetch that fails, or never ends, is "could not tell"
git clone -q "$R" "$S/cut"; git -C "$S/cut" checkout -q -b topic; git -C "$S/cut" remote set-url origin "$S/nowhere.git"
o="$(python3 "$C" base "$S/cut" origin/main topic 2>/dev/null)"; is "base, the fetch fails: exit" "$?" 3
has "base, the fetch fails: it says the copy may be stale" "$(verdict "$o")" "^VERDICT: error \(git fetch origin failed, so what this checkout knows of origin may be stale: "
o="$(python3 "$C" rules "$S/cut" origin/main --since 2026-12-01 2>/dev/null)"; is "rules, the fetch fails: exit" "$?" 3
REAL="$(command -v git)"; mkdir -p "$S/slow" "$S/slower"
printf '#!/bin/sh\ncase " $* " in *" fetch "*) exec sleep 30 ;; esac\nexec "%s" "$@"\n' "$REAL" > "$S/slow/git"
printf '#!/bin/sh\ncase " $* " in *" fetch "*) sleep 9 & wait ;; esac\nexec "%s" "$@"\n' "$REAL" > "$S/slower/git"
chmod +x "$S/slow/git" "$S/slower/git"
o="$(PATH="$S/slow:$PATH" python3 "$C" base "$W" origin/main topic --fetch-timeout 1 2>/dev/null)"; is "base, the fetch never ends: exit" "$?" 3
has "base, the fetch never ends: it says so" "$(verdict "$o")" "^VERDICT: error \(git fetch origin did not finish in 1 seconds, so what this checkout knows of origin may be stale "
o="$(PATH="$S/slower:$PATH" python3 "$C" rules "$W" origin/main --since "$MID" --fetch-timeout 1 2>/dev/null)"; is "rules, the fetch never ends and its helper keeps the pipe open: exit" "$?" 3
has "rules, the fetch never ends and its helper keeps the pipe open: it says so" "$(verdict "$o")" "did not finish in 1 seconds"
o="$(python3 "$C" 2>&1)"; has "the usage text names base" "$o" "catch-up-check.py base REPO BASE BRANCH"; has "the usage text names rules" "$o" "catch-up-check.py rules REPO BASE --since"
has "the usage text names pr" "$o" "catch-up-check.py pr OWNER/REPO NUMBER --since TIME"; has "the usage text names related" "$o" "catch-up-check.py related OWNER/REPO NUMBER --since TIME \[PATH\.\.\.\]"

# --- pr and related: gh is a stub that prints what a file under $GH_CANNED holds for the call, and writes the call down
mkdir -p "$S/gh/bin" "$S/gh/canned" "$S/gh/none"; export GH_CANNED="$S/gh/canned"
cat > "$S/gh/bin/gh" <<'SHEOF'
#!/bin/sh
[ "$1" = api ] || { echo "gh stub: only api is canned" >&2; exit 2; }
shift; path=""; query=""; number=""
while [ $# -gt 0 ]; do
  case "$1" in
    --jq) shift ;;
    -f|-F) case "$2" in query=*) query="$2" ;; n=*) number="${2#n=}" ;; q=*) printf 'search\t%s\n' "${2#q=}" >> "$GH_CANNED/asked" ;; esac; shift ;;
    -*) ;;
    *) [ -n "$path" ] || path="$1" ;;
  esac
  shift
done
name="$path"
if [ "$path" = graphql ]; then
  case "$query" in *issueOrPullRequest*) name="graphql related $number" ;; *"search("*) name="graphql search" ;; *) name="graphql unknown" ;; esac
fi
printf 'api\t%s\n' "$name" >> "$GH_CANNED/asked"
file="$GH_CANNED/$(printf %s "$name" | tr -c 'A-Za-z0-9' '_')"
[ -f "$file.fails" ] && { cat "$file.fails" >&2; exit 1; }
[ -f "$file" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
cat "$file"
SHEOF
chmod +x "$S/gh/bin/gh"
python3 - "$GH_CANNED" <<'PYEOF'
import json, os, re, sys
folder = sys.argv[1]
def put(name, answer, lines=False, fails=False, raw=False):
    path = os.path.join(folder, re.sub(r"[^A-Za-z0-9]", "_", name) + (".fails" if fails else ""))
    with open(path, "w") as f:
        f.write(answer if fails or raw else "".join(json.dumps(row) + "\n" for row in answer) if lines else json.dumps(answer))
A, B = "a" * 40, "b" * 40
# 7: an open draft pull request from a fork, with pushes and a busy timeline
put("repos/o/r/issues/7", {"title": "Fix the\tthing\nsecond line", "state": "open", "pull_request": {}})
put("repos/o/r/pulls/7", {"merged": False, "draft": True, "head": {"sha": A, "ref": "feat/x#1", "repo": {"full_name": "fork/r"}}})
put("repos/fork/r/activity?ref=refs%2Fheads%2Ffeat%2Fx%231&per_page=100", [
    {"activity_type": "force_push", "timestamp": "2026-12-20T10:00:00Z", "actor": {"login": "mallory"}, "before": B, "after": A},
    {"activity_type": "push", "timestamp": "2026-12-11T09:00:00Z", "actor": {"login": "sam"}, "before": "c" * 40, "after": B},
    {"activity_type": "push", "timestamp": "2026-12-01T09:00:00Z", "actor": {"login": "me"}, "before": "d" * 40, "after": "c" * 40}])
put("repos/o/r/issues/7/timeline?per_page=100", [
    {"event": "commented", "created_at": "2026-12-05T00:00:00Z", "actor": {"login": "me"}, "body": "before the gap"},
    {"event": "commented", "created_at": "2026-12-12T08:00:00Z", "actor": {"login": "sam"}, "body": "Stop: we no longer want this.\nSee the thread."},
    {"event": "reviewed", "submitted_at": "2026-12-12T09:00:00Z", "user": {"login": "rev"}, "state": "CHANGES_REQUESTED", "body": ""},
    {"event": "labeled", "created_at": "2026-12-12T10:00:00Z", "actor": {"login": "sam"}, "label": {"name": "blocked"}},
    {"event": "review_requested", "created_at": "2026-12-12T11:00:00Z", "actor": {"login": "sam"}, "requested_reviewer": {"login": "rev2"}},
    {"event": "renamed", "created_at": "2026-12-12T12:00:00Z", "actor": {"login": "sam"}, "rename": {"from": "Fix the thing", "to": "Fix the other thing"}},
    {"event": "subscribed", "created_at": "2026-12-12T12:30:00Z", "actor": {"login": "lurker"}},
    {"event": "committed", "sha": B, "author": {"name": "Ann Other", "date": "2026-12-11T08:59:00Z"}, "committer": {"date": "2026-12-11T08:59:30Z"}, "message": "rework the fix\n\nbody"},
    {"event": "cross-referenced", "created_at": "2026-12-13T00:00:00Z", "actor": {"login": "eve"},
     "source": {"type": "issue", "issue": {"number": 12, "title": "Fix it another way", "state": "open", "pull_request": {}, "repository": {"full_name": "o/r"}}}},
    {"event": "closed", "created_at": "2026-12-14T00:00:00Z", "actor": {"login": "sam"}, "state_reason": "not_planned", "commit_id": None},
    {"event": "something_new", "created_at": "2026-12-15T00:00:00Z", "actor": None},
    {"event": "pinned"}], lines=True)
# 8: merged before the gap, its fork deleted, nothing since
put("repos/o/r/issues/8", {"title": "Old work", "state": "closed", "pull_request": {}, "closed_at": "2026-12-02T00:00:00Z"})
put("repos/o/r/pulls/8", {"merged": True, "merged_at": "2026-12-02T00:00:00Z", "merged_by": {"login": "merger"}, "merge_commit_sha": "e" * 40,
                          "head": {"sha": B, "ref": "old", "repo": None}})
put("repos/o/r/issues/8/timeline?per_page=100", [{"event": "merged", "created_at": "2026-12-02T00:00:00Z", "actor": {"login": "merger"}}], lines=True)
# 9: an issue closed as not planned during the gap
put("repos/o/r/issues/9", {"title": "A bug", "state": "closed", "state_reason": "not_planned", "closed_at": "2026-12-16T00:00:00Z", "closed_by": {"login": "closer"}})
put("repos/o/r/issues/9/timeline?per_page=100", [{"event": "closed", "created_at": "2026-12-16T00:00:00Z", "actor": {"login": "closer"}, "state_reason": "not_planned"}], lines=True)
# 10: a host with no list of pushes; 11: more pushes than one page, all since
for n in (10, 11):
    put(f"repos/o/r/issues/{n}", {"title": "Work", "state": "open", "pull_request": {}})
    put(f"repos/o/r/pulls/{n}", {"merged": False, "draft": False, "head": {"sha": A, "ref": f"b{n}", "repo": {"full_name": "o/r"}}})
    put(f"repos/o/r/issues/{n}/timeline?per_page=100", [], lines=True)
put("repos/o/r/activity?ref=refs%2Fheads%2Fb10&per_page=100", "gh: Not Found (HTTP 404)\n", fails=True)
put("repos/o/r/activity?ref=refs%2Fheads%2Fb11&per_page=100",
    [{"activity_type": "push", "timestamp": f"2026-12-20T10:{n // 60:02d}:{n % 60:02d}Z", "actor": {"login": "bot"}, "before": B, "after": A} for n in range(100, 0, -1)])
# 14: a timeline that is not JSON; 15: one that holds something that is no entry; 16: pushes, one of which has no time
for n in (14, 15):
    put(f"repos/o/r/issues/{n}", {"title": "Odd", "state": "open"})
put("repos/o/r/issues/14/timeline?per_page=100", "<html>502</html>\n", raw=True)
put("repos/o/r/issues/15/timeline?per_page=100", [{"event": "commented", "created_at": "2026-12-12T08:00:00Z"}, "not an entry"], lines=True)
put("repos/o/r/issues/16", {"title": "Work", "state": "open", "pull_request": {}})
put("repos/o/r/pulls/16", {"merged": False, "draft": False, "head": {"sha": A, "ref": "b16", "repo": {"full_name": "o/r"}}})
put("repos/o/r/issues/16/timeline?per_page=100", [], lines=True)
put("repos/o/r/activity?ref=refs%2Fheads%2Fb16&per_page=100", [{"activity_type": "push", "timestamp": "2026-12-20T10:00:00Z"}, {"activity_type": "push"}])
# related, for the pull request 7: two issues it closes, other pull requests that close them, and merged ones since
def other(number, **more):
    return {"number": number, "title": f"Other {number}", "author": {"login": "eve"}, "repository": {"nameWithOwner": "o/r"}, **more}
put("graphql related 7", {"data": {"repository": {"issueOrPullRequest": {"__typename": "PullRequest", "closingIssuesReferences": {"totalCount": 3, "nodes": [
    {"number": 3, "title": "The bug", "state": "OPEN", "stateReason": None, "closedAt": None, "repository": {"nameWithOwner": "o/r"},
     "closedByPullRequestsReferences": {"totalCount": 3, "nodes": [
         other(7, state="OPEN", createdAt="2026-12-01T00:00:00Z"),
         other(12, state="OPEN", createdAt="2026-12-13T00:00:00Z"),
         other(13, state="MERGED", createdAt="2026-11-01T00:00:00Z", mergedAt="2026-11-02T00:00:00Z", closedAt="2026-11-02T00:00:00Z")]}},
    {"number": 4, "title": "The same bug, upstream", "state": "CLOSED", "stateReason": "COMPLETED", "closedAt": "2026-12-18T00:00:00Z",
     "repository": {"nameWithOwner": "o/other"},
     "closedByPullRequestsReferences": {"totalCount": 5, "nodes": [other(12, state="OPEN", createdAt="2026-12-13T00:00:00Z")]}}]}}}}})
put("repos/o/r/pulls/7/files?per_page=100", [{"filename": "src/a.py"}, {"filename": "docs/b.md"}, {"filename": "odd\tname.txt"}], lines=True)
put("graphql search", {"data": {"search": {"issueCount": 60, "nodes": [
    other(7, mergedAt="2026-12-19T00:00:00Z", files={"totalCount": 3, "nodes": [{"path": "src/a.py"}]}),
    other(20, mergedAt="2026-12-19T00:00:00Z", files={"totalCount": 2, "nodes": [{"path": "src/a.py"}, {"path": "x.txt"}]}),
    other(21, mergedAt="2026-12-19T00:00:00Z", files={"totalCount": 150, "nodes": [{"path": f"gen/{n}.txt"} for n in range(100)]}),
    other(22, mergedAt="2026-12-10T00:00:00Z", files={"totalCount": 1, "nodes": [{"path": "src/a.py"}]}),
    other(23, mergedAt="2026-12-21T00:00:00Z", files={"totalCount": 2, "nodes": [{"path": "lib/dep.py"}, {"path": "lib/deeper/x.py"}]}),
    other(24, mergedAt="2026-12-20T00:00:00Z", files={"totalCount": 3, "nodes": [{"path": "docs/b.md"}, {"path": "src/a.py"}, {"path": "lib/dep.py"}]}),
    other(25, mergedAt="2026-12-22T00:00:00Z", files={"totalCount": 1, "nodes": [{"path": "library.txt"}]}),
    {}]}}})
# related, for the issue 9: one pull request closed it before the gap
put("graphql related 9", {"data": {"repository": {"issueOrPullRequest": {"__typename": "Issue", "number": 9, "title": "A bug", "state": "CLOSED",
    "repository": {"nameWithOwner": "o/r"}, "closedByPullRequestsReferences": {"totalCount": 1, "nodes": [
        other(30, state="MERGED", createdAt="2026-11-01T00:00:00Z", mergedAt="2026-11-02T00:00:00Z", closedAt="2026-11-02T00:00:00Z")]}}}}})
# related, for a number that is neither: GitHub answers with an error and exits clean
put("graphql related 99", {"data": {"repository": {"issueOrPullRequest": None}}, "errors": [{"message": "Could not resolve to an issue or pull request with the number of 99."}]})
PYEOF
SINCE=2026-12-10T00:00:00Z
ghc() { PATH="$S/gh/bin:$PATH" python3 "$C" "$@"; }
o="$(ghc pr o/r 7 --since "$SINCE")"; is "pr, a busy pull request: exit" "$?" 1
has "pr: what it is, with a title that held a tab and a second line" "$o" "^is	pull request	o/r#7	Fix the\?thing$"
has "pr: an open draft" "$o" "^state	open, a draft$"
has "pr: the head, its branch, and the fork it is on" "$o" "^head	a{40}	feat/x#1	fork/r$"
has "pr: the branch's name is escaped in the address asked for" "$(cat "$GH_CANNED/asked")" "^api	repos/fork/r/activity\?ref=refs%2Fheads%2Ffeat%2Fx%231&per_page=100$"
has "pr: a push after the time, oldest first" "$o" "^push	2026-12-11T09:00:00Z	sam	push	cccccccccccc..bbbbbbbbbbbb$"
has "pr: a force push after the time, with who pushed" "$o" "^push	2026-12-20T10:00:00Z	mallory	force_push	bbbbbbbbbbbb..aaaaaaaaaaaa$"
is "pr: a push before the time is not listed" "$(grep -c '^push' <<<"$o")" 2
hasnt "pr: a comment before the time is not listed" "$o" "before the gap"
has "pr: a comment, by its first line" "$o" "^event	2026-12-12T08:00:00Z	sam	commented	Stop: we no longer want this\.$"
has "pr: a review, with its state in words" "$o" "^event	2026-12-12T09:00:00Z	rev	reviewed	changes requested$"
has "pr: a label" "$o" "^event	2026-12-12T10:00:00Z	sam	labeled	label blocked$"
has "pr: a request for review names who was asked" "$o" "^event	2026-12-12T11:00:00Z	sam	review_requested	rev2$"
has "pr: a rename, old and new" "$o" "^event	2026-12-12T12:00:00Z	sam	renamed	from Fix the thing to Fix the other thing$"
hasnt "pr: who was only notified is left out" "$o" "lurker"
has "pr: a commit, by the date it was made and its author's name" "$o" "^event	2026-12-11T08:59:30Z	Ann Other	committed	bbbbbbbbbbbb; rework the fix$"
has "pr: a mention from another pull request" "$o" "^event	2026-12-13T00:00:00Z	eve	cross-referenced	from o/r#12 \(pull request, open\): Fix it another way$"
has "pr: a close, with its reason" "$o" "^event	2026-12-14T00:00:00Z	sam	closed	not planned$"
has "pr: a kind this script has never heard of is printed all the same" "$o" "^event	2026-12-15T00:00:00Z	someone	something_new	$"
has "pr: an entry with no time is counted apart" "$o" "^note	1 entry\(ies\) of the timeline carry no time, and are not counted$"
is "pr: verdict" "$(verdict "$o")" "VERDICT: 11 thing(s) happened on o/r#7 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 7 --since "$SINCE" --head aaaaaaa)"; hasnt "pr --head, the head it knew: no note" "$o" "^note	the head is not"
o="$(ghc pr o/r 7 --head bbbbbbb --since "$SINCE")"; has "pr --head, another head: said" "$o" "^note	the head is not bbbbbbb: someone pushed to the branch, or it was rebased$"
is "pr --head, another head: counted" "$(verdict "$o")" "VERDICT: 12 thing(s) happened on o/r#7 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 7 --since 2026-12-12)"; has "pr: a date alone is midnight UTC" "$(verdict "$o")" "^VERDICT: 9 thing\(s\) happened on o/r#7 since 2026-12-12T00:00:00Z$"
o="$(ghc pr o/r 8 --since "$SINCE")"; is "pr, merged before the time and quiet since: exit" "$?" 0
has "pr: merged, when, by whom, and in which commit" "$o" "^state	merged	2026-12-02T00:00:00Z	by merger	in eeeeeeeeeeee$"
has "pr: a fork that is gone" "$o" "^head	b{40}	old	a repository that is gone$"
has "pr: pushes that cannot be read are a note" "$o" "^note	pushes to old could not be read \(the branch's repository is gone\), so only --head can say whether it moved$"
is "pr, quiet: verdict" "$(verdict "$o")" "VERDICT: nothing happened on o/r#8 since 2026-12-10T00:00:00Z"
: > "$GH_CANNED/asked"; o="$(ghc pr o/r 9 --since "$SINCE")"; is "pr, an issue closed since: exit" "$?" 1
has "pr: an issue" "$o" "^is	issue	o/r#9	A bug$"
has "pr: closed, when, by whom, and why" "$o" "^state	closed	2026-12-16T00:00:00Z	by closer	not planned$"
hasnt "pr: an issue is not asked about as a pull request" "$(cat "$GH_CANNED/asked")" "pulls/9|activity"
o="$(ghc pr o/r 10 --since "$SINCE")"; is "pr, a host with no list of pushes: exit" "$?" 0
has "pr, a host with no list of pushes: a note with the host's answer" "$o" "^note	pushes to b10 could not be read \(gh api repos/o/r/activity\?ref=refs%2Fheads%2Fb10&per_page=100 failed: gh: Not Found \(HTTP 404\)\), so only --head"
o="$(ghc pr o/r 11 --since "$SINCE")"; is "pr, a full page of pushes, all since: exit" "$?" 1
has "pr, a full page of pushes, all since: it says there may be more" "$o" "^note	only the newest 100 pushes were read, and all of them are after 2026-12-10T00:00:00Z: there may be earlier ones$"
is "pr, a full page of pushes: each is counted" "$(verdict "$o")" "VERDICT: 100 thing(s) happened on o/r#11 since 2026-12-10T00:00:00Z"
o="$(ghc pr o/r 404 --since "$SINCE" 2>/dev/null)"; is "pr, a number GitHub does not know: exit" "$?" 3
is "pr, a number GitHub does not know: verdict" "$(verdict "$o")" "VERDICT: error (gh api repos/o/r/issues/404 failed: gh: Not Found (HTTP 404))"
o="$(ghc pr o/r 14 --since "$SINCE" 2>/dev/null)"; is "pr, a timeline that is not JSON: exit" "$?" 3
has "pr, a timeline that is not JSON: said" "$(verdict "$o")" "^VERDICT: error \(gh printed something that is not JSON for repos/o/r/issues/14/timeline"
o="$(ghc pr o/r 15 --since "$SINCE" 2>/dev/null)"; is "pr, a timeline that holds something that is no entry: exit" "$?" 3
is "pr, a timeline that holds something that is no entry: verdict" "$(verdict "$o")" "VERDICT: error (the timeline of o/r#15 holds something that is not an entry)"
o="$(ghc pr o/r 16 --since "$SINCE")"; is "pr, a push with no time: exit" "$?" 0
has "pr, a push with no time: none of the pushes is trusted, and the note says so" "$o" "^note	pushes to b16 could not be read \(GitHub did not print a list of pushes with their times\), so only --head"
o="$(PATH="$S/gh/none" "$(python3 -c 'import sys; print(sys.executable)')" "$C" pr o/r 7 --since "$SINCE" 2>/dev/null)"; is "pr, no gh: exit" "$?" 3; is "pr, no gh: verdict" "$(verdict "$o")" "VERDICT: error (gh is not installed)"
for bad in "o 7 --since $SINCE" "o/r x --since $SINCE" "../.. 7 --since $SINCE" "o/r 7" "o/r 7 --since yesterday" "o/r 7 --since $SINCE --head HEAD" "o/r 7 8 --since $SINCE" "o/r 0 --since $SINCE"; do
  # shellcheck disable=SC2086  # the words of one command line
  ghc pr $bad >/dev/null 2>&1; is "pr $bad: exit" "$?" 3
done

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
has "related: the search asks for pull requests merged from the time on" "$(cat "$GH_CANNED/asked")" "^search	repo:o/r is:pr is:merged merged:>=2026-12-10T00:00:00Z$"
has "related: a pull request merged since that changes a file this one changes" "$o" "^touches	o/r#20	merged 2026-12-19T00:00:00Z	eve	src/a.py	Other 20$"
hasnt "related: the pull request itself is not listed as touching its own files" "$o" "^touches	o/r#7	"
hasnt "related: one merged at the time itself, not after it, is not listed" "$o" "^touches	o/r#22	"
has "related: files that were not all read, with none in common, is said" "$o" "^note	only 100 of the 150 files of o/r#21 were read, and none of those is one this work changes or relies on$"
has "related: more merged pull requests than were read is said" "$o" "^note	only 7 of the 60 pull requests merged since then were read$"
has "related: one that shares two files" "$o" "^touches	o/r#24	merged 2026-12-20T00:00:00Z	eve	docs/b.md, src/a.py	Other 24$"
is "related: the one that shares more files is first" "$(grep '^touches' <<<"$o" | cut -f2 | tr '\n' ' ')" "o/r#24 o/r#20 "
hasnt "related: with no path named, nothing is listed as relied on" "$o" "^relied-on"
is "related: each issue or pull request is news once" "$(verdict "$o")" "VERDICT: 4 issue(s) or pull request(s) around o/r#7 are news since 2026-12-10T00:00:00Z"
o="$(ghc related o/r 7 --since "$SINCE" lib/ library.txt nothing/here.py)"; is "related, with paths the work relies on: exit" "$?" 1
has "related: a merged pull request that changes a file under a named folder" "$o" "^relied-on	o/r#23	merged 2026-12-21T00:00:00Z	eve	lib/deeper/x.py, lib/dep.py	Other 23$"
has "related: a named file matches whole, and a folder only with its slash" "$o" "^relied-on	o/r#25	merged 2026-12-22T00:00:00Z	eve	library.txt	Other 25$"
hasnt "related: one that changes the work's own files is listed for those, not as relied on" "$o" "^relied-on	o/r#24	"
is "related: the work's own files come before what it relies on, and more files before fewer" "$(grep -E '^(touches|relied-on)' <<<"$o" | cut -f1,2 | tr '\t\n' ' ,')" "touches o/r#24,touches o/r#20,relied-on o/r#23,relied-on o/r#25,"
is "related, with paths: verdict" "$(verdict "$o")" "VERDICT: 6 issue(s) or pull request(s) around o/r#7 are news since 2026-12-10T00:00:00Z"
: > "$GH_CANNED/asked"; o="$(ghc related o/r 9 --since "$SINCE")"; is "related, an issue with nothing new around it: exit" "$?" 0
has "related, an issue: the pull request that closed it" "$o" "^also	o/r#30	merged 2026-11-02T00:00:00Z	eve	closes o/r#9	Other 30$"
is "related, an issue: verdict" "$(verdict "$o")" "VERDICT: nothing around o/r#9 is news since 2026-12-10T00:00:00Z"
hasnt "related, an issue with no path: the search is not run" "$(cat "$GH_CANNED/asked")" "^search"
o="$(ghc related o/r 9 lib/dep.py --since "$SINCE")"; is "related, an issue and a path its fix relies on: exit" "$?" 1
has "related, an issue and a path: the merged pull request that changes it" "$o" "^relied-on	o/r#23	merged 2026-12-21T00:00:00Z	eve	lib/dep.py	Other 23$"
hasnt "related, an issue and a path: a file that only starts with the same letters is not it" "$o" "o/r#25"
o="$(ghc related o/r 99 --since "$SINCE" 2>/dev/null)"; is "related, an answer with an error in it: exit" "$?" 3
has "related, an answer with an error in it: GitHub's words" "$(verdict "$o")" "^VERDICT: error \(GitHub answered a query with an error: Could not resolve to an issue or pull request with the number of 99\.\)$"
o="$(ghc related o/r 5 --since "$SINCE" 2>/dev/null)"; is "related, a call gh fails: exit" "$?" 3
ghc related o/r 7 >/dev/null 2>&1; is "related, no --since: exit" "$?" 3

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
