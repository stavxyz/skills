#!/usr/bin/env bash
# scratch-left.sh: does a test script remove what it made under the temp folder?
#
# Usage: tests/scratch-left.sh [--shell PATH] TEST...
#
# It runs each TEST with TMPDIR set to a new folder of its own, under the bash
# on PATH or under the shell at PATH when --shell names one, and prints one
# line for it, with tabs between: how many entries the run left in that
# folder, the test's exit code, the TEST, and the last line the test printed.
# After the line of a test that did not exit 0 comes everything that test
# printed, each line after four spaces, so that its FAIL lines are not lost.
# The last line it prints itself is a VERDICT. A test of this repository that
# removes its scratch folder does so only when every case passes, since a FAIL
# line can name a path there. So:
#   exit 0  every TEST exited 0 and left nothing
#   exit 1  a TEST exited 0 and left something
#   exit 3  a usage error, a TEST that is no file, a --shell that is no shell
#           (it is tried once, and `-c 'exit 7'` must exit 7 under it: a file
#           that can be run and runs no test would read as every test
#           passing), a TEST that exited 0 whose folder could not be listed,
#           or was empty and could not be removed (its line says `? left`:
#           what it left is not known), or a TEST that did not exit 0 where
#           no other left anything: a failing run keeps its folder on
#           purpose, so nothing can be said of it
# It makes one folder under the caller's TMPDIR (/tmp when that is unset) and
# one in it for each TEST, and writes nothing else. It removes only those
# folders, and only when they are empty (rmdir): one that holds what a run
# left, or that could not be listed or removed, is kept, and a `kept` line
# names it while it is there. A TEST is run as a file whatever its name is,
# one that begins with a dash too.
# What it does not do: it sets no time limit, so a TEST that hangs is waited
# for without end. It does not stop what a test started and left running, and
# it waits for such a process as long as that holds the test's output open.
# It does not see what a TEST makes after setting a TMPDIR of its own. Run it
# after changing how a test makes or removes its scratch folder.

set -uo pipefail
usage() { echo "usage: tests/scratch-left.sh [--shell PATH] TEST..." >&2; exit 3; }
shell=""
if [[ "${1:-}" == "--shell" ]]; then
  [[ $# -ge 2 && -x "$2" && ! -d "$2" ]] || usage
  shell="$2"; shift 2
fi
[[ $# -ge 1 ]] || usage
for t in "$@"; do [[ -f "$t" && -r "$t" ]] || usage; done
[[ -n "$shell" ]] || shell="$(command -v bash)" || usage
"$shell" -c 'exit 7' </dev/null >/dev/null 2>&1; [[ $? -eq 7 ]] || usage

hold="$(mktemp -d "${TMPDIR:-/tmp}/scratch-left.XXXXXX")" && hold="$(cd "$hold" && pwd -P)" || exit 3
n=0; leaving=0; failing=0; unsure=0
for t in "$@"; do
  n=$((n + 1)); mkdir "$hold/$n" || exit 3
  out="$(TMPDIR="$hold/$n" "$shell" -- "$t" 2>&1)"; rc=$?
  left="$(find "$hold/$n" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l | tr -d ' ')" || left="?"
  # An empty folder that will not go is not known to be empty: something in the way of rmdir may be in the way of find.
  if [[ "$left" == 0 ]] && ! rmdir "$hold/$n" 2>/dev/null; then left="?"; fi
  printf '%s left\texit %s\t%s\t%s\n' "$left" "$rc" "$t" "$(tail -n 1 <<<"$out")"
  if [[ "$rc" -ne 0 ]]; then
    failing=$((failing + 1))
    if [[ -n "$out" ]]; then sed 's/^/    /' <<<"$out"; fi
  elif [[ "$left" == "?" ]]; then unsure=$((unsure + 1))
  elif [[ "$left" -ne 0 ]]; then leaving=$((leaving + 1))
  fi
  if [[ "$left" != 0 && -e "$hold/$n" ]]; then printf 'kept\t%s\n' "$hold/$n"; fi
done
rmdir "$hold" 2>/dev/null   # it goes only when every folder in it went

if [[ "$leaving" -gt 0 ]]; then
  echo "VERDICT: $leaving test(s) exited 0 and left something under the temp folder"; exit 1
fi
if [[ "$unsure" -gt 0 ]]; then
  echo "VERDICT: could not tell: the folder of $unsure test(s) that exited 0 could not be listed, or was empty and could not be removed"; exit 3
fi
if [[ "$failing" -gt 0 ]]; then
  echo "VERDICT: $failing test(s) did not exit 0, so nothing can be said of what they left"; exit 3
fi
echo "VERDICT: every test exited 0 and left nothing under the temp folder"
