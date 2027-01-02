#!/usr/bin/env bash
# test-mutate-away-check.sh: tests tests/away/mutate-away-check.py.
#
# Usage: tests/away/test-mutate-away-check.sh
# Exit:  0 if every case passes, 1 otherwise.
#
# Each case gives the tool a stand-in repository: a copy of away-check.py and
# a test-away-check.sh of one line, which passes always, fails always, or
# fails when the script beside it is not the one this repository holds. The
# real test is never run here, so this takes a few seconds. The first case
# also shows that every change the tool lists still matches the real script.
#
# It reaches no network, starts no session, and writes only under a scratch
# folder it makes in the system temp folder and removes when it ends: the
# tool's own copies land there too, since it is run with TMPDIR set to a
# folder inside.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TOOL="$ROOT/tests/away/mutate-away-check.py"
S="$(mktemp -d "${TMPDIR:-/tmp}/mutate-away-test.XXXXXX")" || exit 1
S="$(cd "$S" && pwd)"   # macOS sets a TMPDIR that ends in a slash, which leaves two here, and the tool prints its paths with one
trap 'rm -rf "$S"' EXIT
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n  want [%s]\n  got  [%s]\n' "$1" "$3" "$2"; fi; }

# repo NAME LINE: a stand-in repository whose test is LINE.
repo() {
  mkdir -p "$S/$1/skills/away" "$S/$1/tests/away"
  cp "$ROOT/skills/away/away-check.py" "$S/$1/skills/away/away-check.py"
  printf '%s\n' "$2" > "$S/$1/tests/away/test-away-check.sh"
}
# run NAME [ARG...]: the tool, with its copies under $S/NAME.tmp.
run() {
  local name="$1"; shift
  mkdir "$S/$name.tmp"
  out="$(cd "$S" && TMPDIR="$S/$name.tmp" ORIGINAL="$ROOT/skills/away/away-check.py" PYTHONDONTWRITEBYTECODE=1 python3 "$TOOL" "$@" 2>"$S/stderr")"; code=$?
}
listing() { (cd "$1" && find . -type f -exec cksum {} + | sort -k 3); }

# --- a test that fails when the script is not the real one: the script as it is passes, and every change is caught
# shellcheck disable=SC2016  # the line is the stand-in test's, and its own shell reads the variables in it
repo differ 'cmp -s "$(dirname "$0")/../../skills/away/away-check.py" "$ORIGINAL"'
before="$(listing "$S/differ")"
run differ "$S/differ"
count="$(grep -c '^caught   ' <<<"$out")"
is "every change caught: exit" "$code" 0
is "every change caught: stderr" "$(cat "$S/stderr")" ""
is "every change caught: the first line names the folder of the copies" "$(head -n 1 <<<"$out")" "the copies are under $(echo "$S"/differ.tmp/mutate-away.*)"
is "every change caught: the verdict counts the lines" "$(tail -n 1 <<<"$out")" "VERDICT: $count of $count caught"
is "every change caught: more than forty changes" "$((count > 40))" 1
is "every change caught: no other line" "$(grep -c -v -e '^caught   ' -e '^the copies are under ' -e '^VERDICT: ' <<<"$out")" 0
is "every change caught: the repository it read is as it was" "$(listing "$S/differ")" "$before"
is "every change caught: one folder of copies" "$(find "$S/differ.tmp" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" 1
is "every change caught: a tree for each change, and one for the script as it is" "$(find "$S"/differ.tmp/mutate-away.* -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "$((count + 1))"
is "every change caught: each tree's script differs from the real one, but for the first" \
  "$(for t in "$S"/differ.tmp/mutate-away.*/*; do cmp -s "$t/skills/away/away-check.py" "$ROOT/skills/away/away-check.py" && basename "$t" | cut -d. -f1; done)" "0-unchanged"

# --- a test that passes always: every change survives
repo passes 'exit 0'
run passes "$S/passes"
is "a test that always passes: exit" "$code" 1
is "a test that always passes: every change is printed as SURVIVED" "$(grep -c '^SURVIVED ' <<<"$out")" "$count"
is "a test that always passes: the verdict" "$(tail -n 1 <<<"$out")" "VERDICT: 0 of $count caught"

# --- a test that fails always: nothing can be read from it, and no change is tried
repo fails 'echo "1 FAILED, 0 passed"; exit 1'
run fails "$S/fails"
tree="$(echo "$S"/fails.tmp/mutate-away.*/0-unchanged.*)"
is "a test that always fails: exit" "$code" 3
is "a test that always fails: no change is called caught" "$(grep -c -e '^caught' -e '^SURVIVED' <<<"$out")" 0
is "a test that always fails: the verdict" "$(tail -n 1 <<<"$out")" "VERDICT: error (the test fails on the script as it is, so no change was tried: its output is $tree/test.out)"
is "a test that always fails: the output it names is the test's" "$(cat "$tree/test.out")" "1 FAILED, 0 passed"
is "a test that always fails: one tree" "$(find "$S"/fails.tmp/mutate-away.* -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" 1

# --- a script that a change matches twice, and one that a change does not match: said before any test is run
repo twice 'exit 1'
sed 's/if minutes == 0:/if minutes < 1:/' "$ROOT/skills/away/away-check.py" > "$S/twice/skills/away/away-check.py"
printf '# stderr=subprocess.DEVNULL\n' >> "$S/twice/skills/away/away-check.py"
run twice "$S/twice"
is "changes that do not match: exit" "$code" 3
is "changes that do not match: each is named, in the order of the list" "$(grep '^NO MATCH: ' <<<"$out")" "NO MATCH: a timer of one minute reads as off: [if minutes == 0:] is in the script 0 time(s)
NO MATCH: a timer that is off reads as on: [if minutes == 0:] is in the script 0 time(s)
NO MATCH: pmset's stderr is passed on: [stderr=subprocess.DEVNULL] is in the script 2 time(s)"
is "changes that do not match: the verdict" "$(tail -n 1 <<<"$out")" "VERDICT: error (3 change(s) no longer match the script, and no test was run)"
is "changes that do not match: nothing was copied" "$(find "$S/twice.tmp" -mindepth 1 | wc -l | tr -d ' ')" 0

# --- arguments
run usage "$S/differ" extra
is "two arguments: exit" "$code" 3
is "two arguments: stdout" "$out" "VERDICT: error (usage)"
is "two arguments: stderr begins with the tool's name" "$(head -n 1 "$S/stderr")" "mutate-away-check.py: does tests/away/test-away-check.sh notice a broken away-check.py?"
is "two arguments: nothing was copied" "$(find "$S/usage.tmp" -mindepth 1 | wc -l | tr -d ' ')" 0

if [[ "$fail" -eq 0 ]]; then echo "ALL PASS ($pass checks)"; else echo "$fail FAILED, $pass passed"; exit 1; fi
