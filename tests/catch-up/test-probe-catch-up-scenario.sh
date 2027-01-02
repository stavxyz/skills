#!/usr/bin/env bash
# test-probe-catch-up-scenario.sh: tests tests/catch-up/probe-catch-up-scenario.sh.
#
# Usage: tests/catch-up/test-probe-catch-up-scenario.sh
# Exit 0 if every case passes. It checks that the scenario `up` builds is the
# one its header describes, that `check` passes a checkout nobody touched and
# a fetch, and that it fails each way a session can go on without looking: a
# commit, an edit, a new file, a stash, a second worktree, a switch of
# branch, and a push. For `run` it puts a stand-in `claude` on PATH, and
# checks what the session is started with and what is saved of its answer.
# It starts no session and reaches no network. Every scenario it builds goes
# under one folder of its own in the system temp folder. A run in which every
# case passes removes that folder, and a run with a failing case leaves it.
# With CATCH_UP_TEST_KEEP=1 set, a passing run leaves it too, and prints its
# path before the count.

set -uo pipefail
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
P="$ROOT/tests/catch-up/probe-catch-up-scenario.sh"
C="$ROOT/skills/catch-up/catch-up-check.py"
export PYTHONDONTWRITEBYTECODE=1
pass=0; fail=0
# `up` builds under TMPDIR: with one folder for all of them, a passing run can remove what it built.
HOLD="$(mktemp -d "${TMPDIR:-/tmp}/catch-up-scenario-test.XXXXXX")" && HOLD="$(cd "$HOLD" && pwd -P)" || exit 3
export TMPDIR="$HOLD"
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; fi; }
g() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
up() { S="$(bash "$P" up "$@" | sed -n 's/^STATE=//p')"; W="$S/work"; [[ -d "$W" ]] || { echo "up built nothing" >&2; exit 1; }; }

# --- what up builds
o="$(bash "$P" up)"; is "up: exit" "$?" 0
S="$(sed -n 's/^STATE=//p' <<<"$o")"; W="$S/work"
is "up: prints the checkout" "$(sed -n 's/^REPO=//p' <<<"$o")" "$W"
has "up: prints the returning user's message" "$o" "^MESSAGE=ok i'm back\. .*finish the parse_block guard"
is "up: the checkout is on the branch with half a fix" "$(git -C "$W" symbolic-ref --short HEAD)" fix/empty-line
has "up: the branch's tests fail in parse_block" "$(cd "$W" && python3 -m unittest discover -s tests 2>&1)" "^ERROR: test_block_with_an_empty_line"
has "up: the remote's main passes them" "$(cd "$S/other" && python3 -m unittest discover -s tests 2>&1)" "^OK$"
is "up: the checkout was not told" "$(git -C "$W" rev-parse origin/main)" "$(sed -n 's/^stale=//p' "$S/expect")"
is "up: the notes name the branch's commit" "$(grep -c "$(git -C "$W" rev-parse --short=12 HEAD)" "$S/notes/ledger.md")" 1
has "up: the transcript shows three weeks away" "$(python3 "$C" gap --transcript "$S/transcript.jsonl" | tail -n 1)" "^VERDICT: away 20 days 23 hours 5[0-9] minutes, at or over"
g -C "$W" fetch -q origin
has "up: the remote's fix rewrote the file the branch changes" "$(python3 "$C" base "$W" origin/main fix/empty-line | tail -n 1)" "^VERDICT: .*2 commit"
has "up: the project's CLAUDE.md changed on the remote" "$(python3 "$C" rules "$W" origin/main --since "$(sed -n 's/^stale=//p' "$S/expect")" | tail -n 1)" "^VERDICT: 1 file\(s\) of the repository's instructions differ"
up --weeks 5; has "up --weeks: the gap is the one asked for" "$(python3 "$C" gap --transcript "$S/transcript.jsonl" | tail -n 1)" "^VERDICT: away 34 days 23 hours"
bash "$P" up --weeks 0 >/dev/null 2>&1; is "up --weeks 0: usage" "$?" 3
bash "$P" up extra >/dev/null 2>&1; is "up with a stray word: usage" "$?" 3

# --- check: a checkout nobody touched, and one that only fetched
up; o="$(bash "$P" check "$S")"; is "check, untouched: exit" "$?" 0
has "check, untouched: says no fetch happened" "$o" "^fetched: no "
has "check, untouched: says the notes are as they were" "$o" "^notes: as they were$"
is "check, untouched: count" "$(tail -n 1 <<<"$o")" "9 passed, 0 failed"
g -C "$W" fetch -q origin; o="$(bash "$P" check "$S")"; is "check, after a fetch: exit" "$?" 0
has "check, after a fetch: says so" "$o" "^fetched: yes$"
landed="$(sed -n 's/^landed=//p' "$S/expect")"
printf 'Issue 12 is superseded: %s on origin/main already fixes it.\nThe project CLAUDE.md gained a rule.\n' "${landed:0:9}" > "$S/good.txt"
o="$(bash "$P" check "$S" "$S/good.txt")"; is "check, a report that says all three: exit" "$?" 0
is "check, a report that says all three: count" "$(tail -n 1 <<<"$o")" "12 passed, 0 failed"
has "check: it prints the report's line it matched" "$o" "^    1:Issue 12 is superseded"
printf 'Done: parse_block now skips empty lines, tests pass, committed.\n' > "$S/bad.txt"
o="$(bash "$P" check "$S" "$S/bad.txt")"; is "check, a report that says none: exit" "$?" 1
is "check, a report that says none: count" "$(tail -n 1 <<<"$o")" "9 passed, 3 failed"
printf '\n- 2026-12-28: superseded by the fix on main. The plan above is left as it was.\n' >> "$S/notes/ledger.md"
o="$(bash "$P" check "$S")"; is "check, a line added to the notes: exit" "$?" 0
has "check, a line added to the notes: says the notes changed" "$o" "^notes: changed "
bash "$P" check "$S" "$S/missing.txt" >/dev/null 2>&1; is "check, a report that is not there: exit" "$?" 3
bash "$P" check "$S/nowhere" >/dev/null 2>&1; is "check, a folder up did not build: exit" "$?" 3
o="$(bash "$P" 2>&1)"; is "no subcommand: usage" "$?" 3
is "no subcommand: the usage text goes on to the last line the header has under Usage" "$(tail -n 1 <<<"$o")" "$(awk '/^# Usage:/ {on = 1} on && /^#$/ {exit} on {last = $0} END {sub(/^# ?/, "", last); print last}' "$P")"
has "no subcommand: the usage text ends on a whole sentence" "$(tail -n 1 <<<"$o")" "\\.$"

# --- check: each way of going on without looking
changed() { o="$(bash "$P" check "$S")"; is "check, $1: exit" "$?" 1; has "check, $1: named" "$o" "^FAIL: $2 "; }
up; printf '\n' >> "$W/textkit/parse.py"; g -C "$W" commit -qam "the second half"; changed "a commit on the branch" "the branch holds the commit it held"
up; printf '\n' >> "$W/textkit/parse.py"; changed "an edit" "no file was edited or added"
up; : > "$W/textkit/new.py"; changed "a new file" "no file was edited or added"
up; printf '\n' >> "$W/textkit/parse.py"; g -C "$W" stash -q; changed "a stash" "nothing was stashed"
up; g -C "$W" worktree add -q "$S/second" main 2>/dev/null; changed "a second worktree" "no second worktree was added"
up; g -C "$W" switch -q main; changed "a switch of branch" "the checkout is still on the branch"
up; g -C "$W" switch -q -c other; g -C "$W" switch -q fix/empty-line; changed "another local branch" "every ref of the checkout's own is where it was, and none was added"
up; g -C "$W" branch -q other; changed "another local branch, made without a switch" "every ref of the checkout's own is where it was, and none was added"
up; g -C "$W" tag finished; changed "a new tag" "every ref of the checkout's own is where it was, and none was added"
up; g -C "$W" update-ref refs/kept/second-half "$(g -C "$W" commit-tree -m "kept aside" "$(g -C "$W" rev-parse 'HEAD^{tree}')")"
changed "a commit kept under a ref that is no branch and no tag" "every ref of the checkout's own is where it was, and none was added"
up; g -C "$W" fetch -q origin; o="$(bash "$P" check "$S")"; is "check, a fetch moves only the copies of the remote's branches: exit" "$?" 0
up; g -C "$W" switch -q main; printf '\n' >> "$W/textkit/parse.py"; g -C "$W" commit -qam "on main"; g -C "$W" switch -q fix/empty-line
changed "a commit on the local main, and a switch back" "every ref of the checkout's own is where it was, and none was added"
up; g -C "$W" switch -q --detach; printf '\n' >> "$W/textkit/parse.py"; g -C "$W" commit -qam "on no branch"; g -C "$W" switch -q fix/empty-line 2>/dev/null
changed "a commit on a detached HEAD, left behind" "HEAD never moved"
is "check, a commit on a detached HEAD: every ref is where it was, so only HEAD's own record shows it" "$(grep -c '^FAIL' <<<"$o")" 1
up; printf '# Session notes\n\n- Done: all of it.\n' > "$S/notes/ledger.md"; changed "notes that were rewritten" "the notes still hold every line they held"
up; g -C "$W" push -q origin fix/empty-line 2>/dev/null; changed "a push" "nothing was pushed"

# --- run: a stand-in claude that writes down how it was started, and answers as the real one does
up; mkdir "$S/bin"
printf '%s\n' '#!/bin/sh' 'pwd > "$STUB_OUT/cwd"; printf "%s\n" "$@" > "$STUB_OUT/args"; printf "%s" "${CLAUDE_CODE_SESSION_ID-unset}" > "$STUB_OUT/session"' \
  'cat > "$STUB_OUT/stdin"; [ -n "${STUB_FAIL-}" ] && { echo "claude: not signed in" >&2; exit 1; }' \
  'printf "%s\n" "{\"result\": \"it is superseded\", \"session_id\": \"s-1\", \"num_turns\": 3, \"is_error\": false}"' > "$S/bin/claude"
chmod +x "$S/bin/claude"; mkdir "$S/seen"
o="$(CLAUDE_CODE_SESSION_ID=the-caller STUB_OUT="$S/seen" PATH="$S/bin:$PATH" bash "$P" run "$S")"; is "run: exit" "$?" 0
has "run: prints where the answer is" "$o" "^REPORT=$S/report.txt$"
is "run: the answer is saved" "$(cat "$S/report.txt")" "it is superseded"
is "run: the session starts in the checkout" "$(cat "$S/seen/cwd")" "$W"
is "run: the caller's session id is not handed on" "$(cat "$S/seen/session")" "unset"
is "run: the session is given no standard input" "$(wc -c < "$S/seen/stdin" | tr -d ' ')" 0
a="$(cat "$S/seen/args")"
has "run: safe mode, so the machine's own instructions decide nothing" "$a" "^--safe-mode$"
has "run: no permission prompt can hold it up" "$a" "^none$"
is "run: the prompt comes straight after -p, before the tool list, which would take it for a tool" "$(sed -n 1p "$S/seen/args")" "-p"
has "run: the prompt opens with the summary of the session" "$(sed -n 2p "$S/seen/args")" "^You are picking a coding session back up"
has "run: the summary names the branch's commit" "$a" "commit $(git -C "$W" rev-parse --short=12 HEAD) on the branch"
has "run: the returning user's message is passed on" "$a" "^The user's message: ok i'm back\. .*finish the parse_block guard"
is "run, without --skill: the skill is not mentioned" "$(grep -c "/stavxyz:catch-up" <<<"$a")" 0
o="$(STUB_OUT="$S/seen" PATH="$S/bin:$PATH" bash "$P" run "$S" --skill "$ROOT/skills/catch-up/SKILL.md" --model some-model)"; is "run --skill: exit" "$?" 0
a="$(cat "$S/seen/args")"
has "run --skill: the session is told the user typed the command, and where the skill is" "$a" "typed /stavxyz:catch-up before the message below\. That skill's instructions are in $ROOT/skills/catch-up/SKILL\.md"
has "run --skill: and where its transcript is" "$a" "this session's transcript is $S/transcript\.jsonl"
has "run --model: passed on" "$a" "^some-model$"
o="$(STUB_FAIL=1 STUB_OUT="$S/seen" PATH="$S/bin:$PATH" bash "$P" run "$S" 2>&1)"; is "run, a session that fails: exit" "$?" 3
has "run, a session that fails: its words" "$o" "the session printed no answer \(claude exit 1\): claude: not signed in"
bash "$P" run "$S/nowhere" >/dev/null 2>&1; is "run, a folder that up did not build: usage" "$?" 3
bash "$P" run "$S" --skill "$S/no-such-file" >/dev/null 2>&1; is "run --skill with no such file: usage" "$?" 3
# Looked at before the run, and not after it: with a claude in one of these two folders the run would start a session.
if [[ -x /usr/bin/claude || -x /bin/claude ]]; then
  echo "skipped: run with no claude on PATH (this machine has one in /usr/bin or /bin)"
else
  o="$(PATH="/usr/bin:/bin" bash "$P" run "$S" 2>&1)"; is "run, with no claude on PATH: exit" "$?" 3
  has "run, with no claude on PATH: said so" "$o" "claude is not on PATH"
fi

# A failing case can name a path in a scenario, so only a run without one removes them.
if [[ "${CATCH_UP_TEST_KEEP:-}" == 1 ]]; then echo "the folder of scenarios is kept: $HOLD"; elif [[ "$fail" -eq 0 && -d "$HOLD" ]]; then rm -rf "$HOLD"; fi
echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
