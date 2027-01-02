#!/usr/bin/env bash
# test-scratch-left.sh: tests tests/scratch-left.sh.
#
# Usage: tests/test-scratch-left.sh
# Exit 0 if every case passes. The tests it hands to scratch-left.sh are
# stand-ins it writes under the system temp folder: one that removes what it
# made, one that leaves a folder and a hidden file, one that fails, one that
# prints nothing, one that writes down that it ran, one that shuts its temp
# folder after writing into it, one that removes that folder, and one that
# shuts the folder around it. scratch-left.sh is
# run by the bash that runs this test. A run in which every case passes
# removes its scratch directory. A run with a failing case leaves it there,
# since a FAIL line can name a path in it.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
L="$ROOT/tests/scratch-left.sh"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; fi; }
verdict() { tail -n 1 <<<"$1"; }
entries() { find "$1" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' '; }
S="$(mktemp -d "${TMPDIR:-/tmp}/scratch-left-test.XXXXXX")" && S="$(cd "$S" && pwd -P)" || exit 3

# The stand-ins. Each makes its scratch where a test of this repository does: under TMPDIR.
printf '%s\n' 'd="$(mktemp -d "$TMPDIR/clean.XXXXXX")" || exit 2' 'echo x > "$d/file"; rm -rf "$d"' 'echo "3 passed, 0 failed"' > "$S/clean.sh"
printf '%s\n' 'd="$(mktemp -d "$TMPDIR/leaves.XXXXXX")" || exit 2' 'echo x > "$d/file"; echo y > "$TMPDIR/.hidden"' 'echo "2 passed, 0 failed"' > "$S/leaves.sh"
printf '%s\n' 'd="$(mktemp -d "$TMPDIR/fails.XXXXXX")" || exit 2' 'echo "FAIL: a case (see $d)"; echo "1 passed, 1 failed"; exit 1' > "$S/fails.sh"
printf '%s\n' 'exit 0' > "$S/silent.sh"
printf '%s\n' "echo ran >> \"$S/asked\"" > "$S/mark.sh"
# What a test can do to its temp folder so that it cannot be listed, or cannot be removed though it is empty.
printf '%s\n' 'echo x > "$TMPDIR/file"; chmod 000 "$TMPDIR"' 'echo "1 passed, 0 failed"' > "$S/shuts.sh"
printf '%s\n' 'rmdir "$TMPDIR"' 'echo "1 passed, 0 failed"' > "$S/removes.sh"
printf '%s\n' 'chmod 500 "$(dirname "$TMPDIR")"' 'echo "1 passed, 0 failed"' > "$S/pins.sh"
cp "$S/clean.sh" "$S/-n.sh"   # a name that a shell reads as options, unless it is told that it is a file
# A shell of the caller's choosing: it writes down the last word it was handed, and runs it all under sh.
printf '%s\n' '#!/bin/sh' 'for last in "$@"; do :; done' "echo \"\$last\" >> \"$S/asked\"" 'exec /bin/sh "$@"' > "$S/shell"; chmod +x "$S/shell"
# A file that can be run, and is no shell: it runs nothing it is handed.
printf '%s\n' '#!/bin/sh' 'exit 0' > "$S/noshell"; chmod +x "$S/noshell"
run() { local t="$1"; shift; mkdir "$S/$t"; TMPDIR="$S/$t" "$BASH" "$L" "$@"; }   # run NAME ARGS...: with a temp folder that is this case's own

o="$(run one "$S/clean.sh")"; is "a test that removes what it made: exit" "$?" 0
is "a test that removes what it made: its line" "$(sed -n 1p <<<"$o")" "0 left	exit 0	$S/clean.sh	3 passed, 0 failed"
is "a test that removes what it made: verdict" "$(verdict "$o")" "VERDICT: every test exited 0 and left nothing under the temp folder"
is "a test that removes what it made: two lines are printed" "$(wc -l <<<"$o" | tr -d ' ')" 2
is "a test that removes what it made: the folders made for the run are gone" "$(entries "$S/one")" 0

o="$(run two "$S/leaves.sh")"; is "a test that leaves a folder and a hidden file: exit" "$?" 1
is "a test that leaves a folder and a hidden file: its line counts both" "$(sed -n 1p <<<"$o")" "2 left	exit 0	$S/leaves.sh	2 passed, 0 failed"
is "a test that leaves a folder and a hidden file: verdict" "$(verdict "$o")" "VERDICT: 1 test(s) exited 0 and left something under the temp folder"
kept="$(sed -n 's/^kept	//p' <<<"$o")"
has "a test that leaves a folder and a hidden file: a line names the folder that is kept, under the caller's temp folder" "$kept" "^$S/two/scratch-left\.[A-Za-z0-9]+/1$"
is "a test that leaves a folder and a hidden file: what it left is still there" "$(find "$kept" -name file | wc -l | tr -d ' ') $(cat "$kept/.hidden" 2>/dev/null)" "1 y"

o="$(run three "$S/fails.sh")"; is "a test that does not exit 0: exit" "$?" 3
has "a test that does not exit 0: its line gives its exit code and its last line" "$o" "^1 left	exit 1	$S/fails.sh	1 passed, 1 failed$"
is "a test that does not exit 0: verdict" "$(verdict "$o")" "VERDICT: 1 test(s) did not exit 0, so nothing can be said of what they left"
has "a test that does not exit 0: the folder it kept is named" "$o" "^kept	$S/three/scratch-left\.[A-Za-z0-9]+/1$"
has "a test that does not exit 0: everything it printed follows its line, after four spaces" "$(sed -n 2,3p <<<"$o" | tr '\n' '|')" "^    FAIL: a case \(see $S/three/scratch-left\.[A-Za-z0-9]+/1/fails\.[A-Za-z0-9]+\)\|    1 passed, 1 failed\|$"

o="$(run four "$S/clean.sh" "$S/fails.sh" "$S/leaves.sh" "$S/silent.sh")"; is "four tests, one that fails and one that leaves something: exit" "$?" 1
is "four tests: a line for each, in the order given" "$(grep -E '^[0-9]+ left	' <<<"$o" | cut -f1-3 | tr '\n' '|')" "0 left	exit 0	$S/clean.sh|1 left	exit 1	$S/fails.sh|2 left	exit 0	$S/leaves.sh|0 left	exit 0	$S/silent.sh|"
is "four tests: the folders of the two that left something are kept, and the others are gone" "$(sed -n 's/^kept	.*\///p' <<<"$o" | tr '\n' ' ')$(find "$S/four" -mindepth 2 -maxdepth 2 | wc -l | tr -d ' ')" "2 3 2"
is "four tests: the verdict is of the one that left something" "$(verdict "$o")" "VERDICT: 1 test(s) exited 0 and left something under the temp folder"
has "a test that prints nothing: its line ends after the test's name" "$o" "^0 left	exit 0	$S/silent.sh	$"

o="$(run five --shell "$S/shell" "$S/clean.sh")"; is "--shell: exit" "$?" 0
is "--shell: the shell named was tried once, and then ran the test" "$(tr '\n' '|' < "$S/asked" 2>/dev/null)" "exit 7|$S/clean.sh|"
is "--shell: verdict" "$(verdict "$o")" "VERDICT: every test exited 0 and left nothing under the temp folder"

# Usage errors: nothing is run, and nothing is made. mark.sh writes down that it ran.
bad() { # bad LABEL ARGS...
  local label="$1" o; shift; mkdir "$S/u"; : > "$S/asked"
  o="$(TMPDIR="$S/u" "$BASH" "$L" "$@" 2>&1)"; is "usage error, $label: exit" "$?" 3
  is "usage error, $label: the usage line, and nothing else" "$o" "usage: tests/scratch-left.sh [--shell PATH] TEST..."
  is "usage error, $label: nothing was run, and nothing was made" "$(wc -c < "$S/asked" | tr -d ' ') $(entries "$S/u")" "0 0"
  rmdir "$S/u"
}
bad "no argument"
bad "--shell with nothing after it" --shell
bad "--shell and no TEST" --shell "$S/shell"
bad "--shell with a path that is no file" --shell "$S/none" "$S/mark.sh"
bad "--shell with a folder" --shell "$S" "$S/mark.sh"
bad "--shell with a file that can be run and is no shell" --shell "$S/noshell" "$S/mark.sh"
bad "a TEST that is no file" "$S/none.sh"
bad "a TEST that is no file, after one that is" "$S/mark.sh" "$S/none.sh"
bad "a TEST that is a folder" "$S"
o="$(run six "$S/mark.sh")"; is "the stand-in that writes down that it ran does so when it is run" "$? $(cat "$S/asked")" "0 ran"

# A TEST whose name begins with a dash is run as a file, and not read as the shell's options.
o="$(cd "$S" && run seven -n.sh)"; is "a TEST whose name begins with a dash: exit" "$?" 0
is "a TEST whose name begins with a dash: it was run, and its line names it" "$(sed -n 1p <<<"$o")" "0 left	exit 0	-n.sh	3 passed, 0 failed"

# A folder that cannot be listed, or that is empty and will not go: what the test left is not known, and that is said.
o="$(run eight "$S/removes.sh")"; is "a test that removes its temp folder: exit" "$?" 3
is "a test that removes its temp folder: its line says that what it left is not known, and no folder is said to be kept" "$o" "? left	exit 0	$S/removes.sh	1 passed, 0 failed
VERDICT: could not tell: the folder of 1 test(s) that exited 0 could not be listed, or was empty and could not be removed"
o="$(run nine "$S/removes.sh" "$S/leaves.sh")"; is "a test whose folder cannot be listed, and one that leaves something: exit" "$?" 1
is "a test whose folder cannot be listed, and one that leaves something: the verdict is of the one that left something" "$(verdict "$o")" "VERDICT: 1 test(s) exited 0 and left something under the temp folder"
o="$(run ten "$S/removes.sh" "$S/fails.sh")"; is "a test whose folder cannot be listed, and one that fails: exit" "$?" 3
is "a test whose folder cannot be listed, and one that fails: the verdict is of the one that could not be told" "$(verdict "$o")" "VERDICT: could not tell: the folder of 1 test(s) that exited 0 could not be listed, or was empty and could not be removed"
# The two below want a user that a folder's mode keeps out, which root is not.
if [[ "$(id -u)" -ne 0 ]]; then
  o="$(run eleven "$S/shuts.sh")"; is "a test that shuts its temp folder after writing into it: exit" "$?" 3
  kept="$(sed -n 's/^kept	//p' <<<"$o")"; chmod 700 "$kept"
  is "a test that shuts its temp folder after writing into it: its line says that what it left is not known" "$(sed -n 1p <<<"$o")" "? left	exit 0	$S/shuts.sh	1 passed, 0 failed"
  is "a test that shuts its temp folder after writing into it: verdict" "$(verdict "$o")" "VERDICT: could not tell: the folder of 1 test(s) that exited 0 could not be listed, or was empty and could not be removed"
  has "a test that shuts its temp folder after writing into it: the folder is kept and named" "$kept" "^$S/eleven/scratch-left\.[A-Za-z0-9]+/1$"
  is "a test that shuts its temp folder after writing into it: what it left is still there" "$(cat "$kept/file" 2>/dev/null)" x
  o="$(run twelve "$S/pins.sh")"; is "a test whose empty temp folder cannot be removed: exit" "$?" 3
  kept="$(sed -n 's/^kept	//p' <<<"$o")"; chmod 700 "$(dirname "$kept")"
  is "a test whose empty temp folder cannot be removed: its line says that what it left is not known" "$(sed -n 1p <<<"$o")" "? left	exit 0	$S/pins.sh	1 passed, 0 failed"
  is "a test whose empty temp folder cannot be removed: verdict" "$(verdict "$o")" "VERDICT: could not tell: the folder of 1 test(s) that exited 0 could not be listed, or was empty and could not be removed"
  is "a test whose empty temp folder cannot be removed: the folder is kept, named, and empty" "$kept $(entries "$kept")" "$(echo "$S"/twelve/scratch-left.*)/1 0"
fi

# A failing case can name a path in the scratch directory, so only a run without one removes it.
if [[ "$fail" -eq 0 && -d "$S" ]]; then rm -rf "$S"; fi
echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
