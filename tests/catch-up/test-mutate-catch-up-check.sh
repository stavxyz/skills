#!/usr/bin/env bash
# test-mutate-catch-up-check.sh: tests tests/catch-up/mutate-catch-up-check.py.
#
# Usage: tests/catch-up/test-mutate-catch-up-check.sh
# Exit 0 if every case passes. The suites it has the script run are stand-ins
# of a few lines, so it takes a minute or two: the real suite is run on the real trees
# by `mutate-catch-up-check.py WORKTREE OUT --run JOBS`. It writes only under
# a scratch folder of the system temp folder. A run in which every case passes
# removes it, and a run with a failing case leaves it there. With
# CATCH_UP_TEST_KEEP=1 set, a passing run leaves it there too, and prints its
# path before the count.

set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
M="$ROOT/tests/catch-up/mutate-catch-up-check.py"
REAL="$ROOT/skills/catch-up/catch-up-check.py"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; fi; }
S="$(mktemp -d "${TMPDIR:-/tmp}/mutate-catch-up-test.XXXXXX")" && S="$(cd "$S" && pwd -P)" || exit 3
MANY="$(grep -cE '^    "[0-9]+-[a-z0-9-]+": \($' "$M")"   # the mutations the script holds

# A stand-in worktree: the real script, and a suite of a few lines whose answer the case decides.
worktree() { # worktree NAME SUITE-BODY
  mkdir -p "$S/$1/skills/catch-up" "$S/$1/tests/catch-up"
  cp "$REAL" "$ROOT/skills/catch-up/SKILL.md" "$S/$1/skills/catch-up/"; printf 'readme\n' > "$S/$1/README.md"
  printf '#!/usr/bin/env bash\nTREE="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"\n%s\n' "$2" > "$S/$1/tests/catch-up/test-catch-up-check.sh"; }
listing() { find "$1" -type f -exec shasum {} + | sort; }
mutate() { python3 "$M" "$@"; }

is "the script holds mutations to count" "$((MANY > 6))" 1

# --- arguments that are wrong: exit 2, and nothing written
worktree plain 'echo "1 passed, 0 failed"'
mkdir "$S/none"
wrong() { # wrong ARGS...: each is one argument, so a temp folder with a space in its path stays one word
  local o; o="$(mutate "$@" 2>&1)"; is "arguments [$*]: exit" "$?" 2
  has "arguments [$*]: the usage line" "$o" "^usage: python3 tests/catch-up/mutate-catch-up-check.py WORKTREE OUT \[--run JOBS \[--suite-seconds N\]\]$"
}
wrong; wrong "$S/plain"; wrong "$S/plain" "$S/none" extra; wrong "$S/plain" "$S/none" --run; wrong "$S/plain" "$S/none" --run 0
wrong "$S/plain" "$S/none" --run x; wrong "$S/plain" "$S/none" --run 2 --suite-seconds 0; wrong "$S/plain" "$S/none" --nope
is "arguments that are wrong: nothing is written" "$(find "$S/none" -mindepth 1 | wc -l | tr -d ' ')" 0
# A WORKTREE that lacks a file a tree is made of
worktree lacking 'echo "1 passed, 0 failed"'; rm "$S/lacking/README.md" "$S/lacking/skills/catch-up/catch-up-check.py"
o="$(mutate "$S/lacking" "$S/none" 2>&1)"; is "a WORKTREE that lacks two of the four files: exit" "$?" 2
is "a WORKTREE that lacks two of the four files: what it says, in one line" "$o" "mutate-catch-up-check: $S/lacking has no skills/catch-up/catch-up-check.py, README.md. WORKTREE is a checkout of this repository"
is "a WORKTREE that lacks two of the four files: nothing is written" "$(find "$S/none" -mindepth 1 | wc -l | tr -d ' ')" 0

# --- the trees it writes
mkdir "$S/trees"
o="$(mutate "$S/plain" "$S/trees")"; is "trees: exit" "$?" 0
is "trees: one line for each mutation" "$(wc -l <<<"$o" | tr -d ' ')" "$MANY"
is "trees: each line is a folder under OUT" "$(while read -r tree; do [[ -d "$tree" && "$tree" == "$S/trees/"* ]] || echo "$tree"; done <<<"$o")" ""
is "trees: nothing else is under OUT, and no unchanged tree without --run" "$(find "$S/trees" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "$MANY"
changed=0; same=0
for tree in "$S/trees"/*; do
  cmp -s "$tree/skills/catch-up/catch-up-check.py" "$REAL" || changed=$((changed + 1))
  cmp -s "$tree/skills/catch-up/SKILL.md" "$S/plain/skills/catch-up/SKILL.md" && cmp -s "$tree/README.md" "$S/plain/README.md" &&
    cmp -s "$tree/tests/catch-up/test-catch-up-check.sh" "$S/plain/tests/catch-up/test-catch-up-check.sh" && same=$((same + 1))
done
is "trees: every tree's script differs from the worktree's" "$changed" "$MANY"
is "trees: every tree's other three files are the worktree's" "$same" "$MANY"
is "trees: a tree holds its four files and nothing else" "$(find "$S/trees" -type f | wc -l | tr -d ' ')" "$((MANY * 4))"
is "trees: no two trees hold the same script" "$(for tree in "$S/trees"/*; do shasum < "$tree/skills/catch-up/catch-up-check.py"; done | sort -u | wc -l | tr -d ' ')" "$MANY"
is "trees: the worktree is as it was" "$(cmp -s "$S/plain/skills/catch-up/catch-up-check.py" "$REAL" && find "$S/plain" -type f | wc -l | tr -d ' ')" 4

# --- an OUT that holds a tree of the same name: refused, and nothing changed
before="$(listing "$S/trees")"
o="$(mutate "$S/plain" "$S/trees" 2>&1)"; is "a second run into the same OUT: exit" "$?" 2
has "a second run into the same OUT: what it says" "$o" "^mutate-catch-up-check: .*/trees already holds 1-search-drops-earlier-pages, .*\. Nothing is overwritten: give an OUT that holds none of them$"
is "a second run into the same OUT: one line, and no traceback" "$(wc -l <<<"$o" | tr -d ' ')" 1
is "a second run into the same OUT: nothing changed" "$(listing "$S/trees")" "$before"
mkdir "$S/one"; mkdir "$S/one/0-unchanged"
o="$(mutate "$S/plain" "$S/one" 2>&1)"; is "an OUT that holds the unchanged tree's name only, without --run: exit" "$?" 0
mkdir "$S/one2"; mkdir "$S/one2/0-unchanged"
o="$(mutate "$S/plain" "$S/one2" --run 2 2>&1)"; is "an OUT that holds the unchanged tree's name, with --run: exit" "$?" 2
is "an OUT that holds the unchanged tree's name, with --run: nothing is written" "$(find "$S/one2" -mindepth 1 | wc -l | tr -d ' ')" 1

# --- a script that a mutation no longer applies to: refused before anything is written
worktree drifted 'echo "1 passed, 0 failed"'
grep -vF 'except (ProcessLookupError, OverflowError):' "$REAL" > "$S/drifted/skills/catch-up/catch-up-check.py"
mkdir "$S/drift-out"
o="$(mutate "$S/drifted" "$S/drift-out" 2>&1)"; is "a mutation that no longer applies: exit" "$?" 2
has "a mutation that no longer applies: what it says" "$o" "^mutate-catch-up-check: the line that [0-9]+-process-number-too-large-not-caught changes is in the script 0 times, and not once: the mutation no longer applies as it is written$"
is "a mutation that no longer applies: nothing is written" "$(find "$S/drift-out" -mindepth 1 | wc -l | tr -d ' ')" 0

# --- --run: a suite that fails exactly when the script was changed
worktree honest 'echo "$TMPDIR" > "$TREE/tmpdir.txt"
if cmp -s "$TREE/skills/catch-up/catch-up-check.py" "$REFERENCE"; then echo "3 passed, 0 failed"; else echo "FAIL: a case"; echo "2 passed, 1 failed"; exit 1; fi'
mkdir "$S/honest-out"
o="$(REFERENCE="$REAL" mutate "$S/honest" "$S/honest-out" --run 4)"; is "--run, a suite that notices every change: exit" "$?" 0
has "--run, a suite that notices every change: the unchanged tree passes, first" "$(head -n 1 <<<"$o")" "^PASSES	0-unchanged	3 passed, 0 failed$"
is "--run, a suite that notices every change: every mutation is caught" "$(grep -cE '^CAUGHT	[0-9]+-[a-z0-9-]+	2 passed, 1 failed$' <<<"$o")" "$MANY"
is "--run, a suite that notices every change: verdict" "$(tail -n 1 <<<"$o")" "VERDICT: the unchanged suite passes, and all $MANY mutations are caught"
is "--run: the lines are in the mutations' order" "$(sed -n 's/^[A-Z]*	\([0-9]*\)-.*/\1/p' <<<"$o" | tr '\n' ' ')" "$(seq 0 "$MANY" | tr '\n' ' ')"
is "--run: a suite's scratch folder is its tree's own" "$(cat "$S/honest-out/0-unchanged/tmpdir.txt")" "$S/honest-out/0-unchanged/tmp"
is "--run: a suite's output is kept in its tree" "$(cat "$S/honest-out/1-search-drops-earlier-pages/suite.out")" "FAIL: a case
2 passed, 1 failed"

# --- --run: suites that notice nothing, fail always, or do not end on their line of counts
mkdir "$S/blind-out"
o="$(mutate "$S/plain" "$S/blind-out" --run 4)"; is "--run, a suite that notices nothing: exit" "$?" 1
is "--run, a suite that notices nothing: every mutation is missed" "$(grep -cE '^MISSED	[0-9]+-[a-z0-9-]+	1 passed, 0 failed$' <<<"$o")" "$MANY"
is "--run, a suite that notices nothing: verdict" "$(tail -n 1 <<<"$o")" "VERDICT: $MANY of $((MANY + 1)) tree(s) did not answer as they must"
worktree red 'echo "1 passed, 4 failed"; exit 1'
mkdir "$S/red-out"
o="$(mutate "$S/red" "$S/red-out" --run 4)"; is "--run, a suite that fails with no change: exit" "$?" 1
has "--run, a suite that fails with no change: the unchanged tree says so" "$o" "^FAILS	0-unchanged	1 passed, 4 failed$"
is "--run, a suite that fails with no change: verdict" "$(tail -n 1 <<<"$o")" "VERDICT: 1 of $((MANY + 1)) tree(s) did not answer as they must"
# A suite in which no case passed was not run on the change: a mutation is not caught by it, and the unchanged tree does not pass by it.
worktree allred 'echo "0 passed, 4 failed"; exit 1'
mkdir "$S/allred-out"
o="$(mutate "$S/allred" "$S/allred-out" --run 4)"; is "--run, a suite that fails every case: exit" "$?" 1
is "--run, a suite that fails every case: no mutation is caught by it" "$(grep -cE '^BROKEN	[0-9]+-[a-z0-9-]+	exit 1, last line: 0 passed, 4 failed$' <<<"$o")" "$((MANY + 1))"
worktree nocase 'echo "0 passed, 0 failed"'
mkdir "$S/nocase-out"
o="$(mutate "$S/nocase" "$S/nocase-out" --run 4)"; is "--run, a suite with no case: exit" "$?" 1
is "--run, a suite with no case: the unchanged tree does not pass by it" "$(grep -cE '^BROKEN	[0-9]+-[a-z0-9-]+	exit 0, last line: 0 passed, 0 failed$' <<<"$o")" "$((MANY + 1))"
worktree crash 'echo "line 3: syntax error"; exit 2'
mkdir "$S/crash-out"
o="$(mutate "$S/crash" "$S/crash-out" --run 4)"; is "--run, a suite that ends without its counts: exit" "$?" 1
is "--run, a suite that ends without its counts: no tree is caught, and none passes" "$(grep -cE '^BROKEN	[0-9]+-[a-z0-9-]+	exit 2, last line: line 3: syntax error$' <<<"$o")" "$((MANY + 1))"
worktree liar 'echo "5 passed, 0 failed"; exit 1'
mkdir "$S/liar-out"
o="$(mutate "$S/liar" "$S/liar-out" --run 4)"; is "--run, a suite whose exit and counts disagree: exit" "$?" 1
is "--run, a suite whose exit and counts disagree: nothing is read from it" "$(grep -cE '^BROKEN	[0-9]+-[a-z0-9-]+	exit 1, last line: 5 passed, 0 failed$' <<<"$o")" "$((MANY + 1))"
worktree empty 'exit 0'
mkdir "$S/empty-out"
o="$(mutate "$S/empty" "$S/empty-out" --run 4)"; is "--run, a suite that prints nothing and exits 0: exit" "$?" 1
is "--run, a suite that prints nothing and exits 0: not a pass" "$(grep -cE '^BROKEN	' <<<"$o")" "$((MANY + 1))"

# --- --run: a suite that gives no answer is stopped, with what it started
# What it starts carries the tree's path in its command line, so that one left running is found by that.
# The script under test starts its fetches in a group of their own, so the stand-in starts one process in the suite's
# group and one outside it. Each carries its tree's path, by which it is looked for afterwards.
worktree hung 'python3 -c "import time; time.sleep(300)" "$TREE/started" &
python3 -c "import subprocess, sys; subprocess.Popen([sys.executable, \"-c\", \"import time; time.sleep(300)\", sys.argv[1]], start_new_session=True).wait()" "$TREE/apart"'
mkdir "$S/hung-out"
o="$(mutate "$S/hung" "$S/hung-out" --run "$((MANY + 1))" --suite-seconds 2)"; is "--run, a suite that gives no answer: exit" "$?" 1
is "--run, a suite that gives no answer: every tree says so" "$(grep -cE '^HUNG	[0-9]+-[a-z0-9-]+	no answer in 2 seconds$' <<<"$o")" "$((MANY + 1))"
sleep 1
is "--run, a suite that gives no answer: nothing it started is left, in its group or out of it" "$(pgrep -f "$S/hung-out" | wc -l | tr -d ' ')" 0

# --- --run: the run itself is stopped, and the suites in flight are stopped with it
mkdir "$S/term-out"
python3 "$M" "$S/hung" "$S/term-out" --run 2 > "$S/term.out" 2>&1 & run=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
  [[ "$(pgrep -f "$S/term-out/[^ ]*/apart" | wc -l | tr -d ' ')" -ge 4 ]] && break; sleep 0.2
done
is "--run, stopped by a signal: two suites were in flight, each with the two processes it started outside its group" "$(pgrep -f "$S/term-out/[^ ]*/apart" | wc -l | tr -d ' ')" 4
kill -TERM "$run"; wait "$run"; is "--run, stopped by a signal: it exits with 128 plus the signal's number" "$?" 143
sleep 1
is "--run, stopped by a signal: nothing its suites started is left, in their group or out of it" "$(pgrep -f "$S/term-out" | wc -l | tr -d ' ')" 0

# --- --run: stopped by each signal it acts on, and sent one again while it is stopping its suites
# The sender starts the run, waits until COUNT of the processes its suites start outside their group are there (their
# command line names a file `apart` under OUT), and sends the first signal. Each further one follows 30 ms after the
# one before, so that some arrive while the run is at work stopping its suites (it lists every process once per suite,
# which takes longer than that). It prints the run's exit code, or `hung` when the run gives none in 30 seconds, and
# then stops the run and every other process whose command line names OUT, each by its number. When those COUNT
# processes are not there in 30 seconds (a machine that slept in that time is enough), it sends no signal and prints
# `not started`: the run sets its handlers only once its trees are written, so a signal before that would stop it with
# no exit of 128 plus the number, and the case would fail for a reason that is not the run's.
cat > "$S/send.py" <<'PYEOF'
import os, signal, subprocess, sys, time
out, count, signals, command = sys.argv[1], int(sys.argv[2]), sys.argv[3].split(","), sys.argv[4:]
def found(pattern):
    said = subprocess.run(["pgrep", "-f", pattern], stdin=subprocess.DEVNULL, capture_output=True, text=True).stdout
    return [int(word) for word in said.split() if word.isdigit() and int(word) != os.getpid()]
def stop():
    run.kill()
    for pid in found(out):
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError:
            pass
run = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
until = time.time() + int(os.environ.get("SEND_WAIT", "30"))
while len(found(out + "/[^ ]*/apart")) < count:
    if time.time() >= until:
        print("not started")
        stop()
        sys.exit()
    time.sleep(0.1)
for name in signals:
    try:
        run.send_signal(getattr(signal, "SIG" + name))
    except ProcessLookupError:
        break
    time.sleep(0.03)
try:
    print(run.wait(timeout=30))
except subprocess.TimeoutExpired:
    print("hung")
    stop()
PYEOF
# A ps that takes 0.2 s longer is first on the run's PATH. The run lists every process once for each suite it stops, so
# the signals after the first reach it while it is at that work on a quick machine too.
mkdir "$S/slowps"; printf '%s\n' '#!/bin/sh' 'sleep 0.2' "exec \"$(command -v ps)\" \"\$@\"" > "$S/slowps/ps"; chmod +x "$S/slowps/ps"
# In the mixed row the signal with the lowest number comes first: when the first two wait together, that is the one
# Python handles first, so the exit is 129 in either order.
for sig in HUP:129 INT:130 TERM,TERM,TERM,TERM,TERM,TERM,TERM,TERM,TERM,TERM:143 HUP,INT,TERM,HUP,INT,TERM,HUP,INT,TERM:129; do
  name="${sig%%:*}"; want="${sig##*:}"; out="$S/sent-$want-${#name}"; mkdir "$out"
  o="$(PATH="$S/slowps:$PATH" python3 "$S/send.py" "$out" 4 "$name" python3 "$M" "$S/hung" "$out" --run 2)"
  is "--run, sent $name: it exits with 128 plus the number of the first signal" "$o" "$want"
  sleep 1
  is "--run, sent $name: nothing its suites started is left, in their group or out of it" "$(pgrep -f "$out" | wc -l | tr -d ' ')" 0
done
# A run started with SIGHUP ignored, as nohup starts one, goes on through a SIGHUP: the SIGTERM after it is the one it
# acts on.
mkdir "$S/sent-nohup"
o="$(PATH="$S/slowps:$PATH" python3 "$S/send.py" "$S/sent-nohup" 4 HUP,TERM nohup python3 "$M" "$S/hung" "$S/sent-nohup" --run 2)"
is "--run under nohup, sent HUP and then TERM: the HUP is passed over, and it exits with 128 plus SIGTERM's number" "$o" 143
sleep 1
is "--run under nohup, sent HUP and then TERM: nothing its suites started is left, in their group or out of it" "$(pgrep -f "$S/sent-nohup" | wc -l | tr -d ' ')" 0

# A run whose suites' processes are not there in time is sent no signal: the sender says `not started`, and stops it.
# Here the sender waits one second, for more of them than the run ever starts.
mkdir "$S/sent-early"
o="$(SEND_WAIT=1 python3 "$S/send.py" "$S/sent-early" 400 TERM python3 "$M" "$S/hung" "$S/sent-early" --run 2)"
is "--run, with its suites' processes not there in time: the sender sends no signal, and says so" "$o" "not started"
sleep 1
is "--run, with its suites' processes not there in time: the sender stops the run and what it started" "$(pgrep -f "$S/sent-early" | wc -l | tr -d ' ')" 0

# A failing case can name a path in the scratch folder, so only a run without one removes it.
if [[ "${CATCH_UP_TEST_KEEP:-}" == 1 ]]; then echo "the scratch folder is kept: $S"; elif [[ "$fail" -eq 0 && -d "$S" ]]; then rm -rf "$S"; fi
echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
