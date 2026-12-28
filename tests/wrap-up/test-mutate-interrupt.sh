#!/usr/bin/env bash
# test-mutate-interrupt.sh: does mutate-close-check.py stop its tests when it is interrupted?
#
# Usage: tests/wrap-up/test-mutate-interrupt.sh
# Starts the harness on two mutations, twice, and sends it SIGTERM: once while
# the unchanged script's test is running, and once after the mutation runs have
# started. Each time the harness must exit 3, end with
# `VERDICT: error (interrupted)`, and leave no process running in, or naming,
# its scratch folder. It signals only the harness it started, which works under
# a temp folder of this script's own. Exit 0 if every case passes. It takes one
# to three minutes, most of it the harness's first test run.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
H="$ROOT/tests/wrap-up/mutate-close-check.py"
C="$ROOT/skills/wrap-up/close-check.py"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
T="$(mktemp -d "${TMPDIR:-/tmp}/mutate-interrupt.XXXXXX")" && T="$(cd "$T" && pwd -P)"
harness=""
# SIGTERM, which the harness answers by stopping its tests; SIGKILL would leave them running.
trap '[[ -n "$harness" ]] && kill -TERM "$harness" 2>/dev/null' EXIT

# interrupt <what the harness is doing> <folder name> <tries> <command that succeeds once it is time to send the signal>
interrupt() {
  local name=$1 dir="$T/$2" tries=$3 rc; shift 3
  mkdir "$dir"
  TMPDIR="$dir" python3 "$H" --jobs 2 --only "stop: SIGKILL is sent" --only "main: a usage error exits 2" > "$dir.out" 2>&1 &
  harness=$!
  for _ in $(seq 1 "$tries"); do "$@" "$dir" && break; kill -0 "$harness" 2>/dev/null || break; sleep 1; done
  "$@" "$dir"; is "$name: the harness had reached that point when the signal was sent" "$?" 0
  kill -TERM "$harness" 2>/dev/null; wait "$harness"; rc=$?; harness=""
  is "$name: exit" "$rc" 3
  is "$name: last line" "$(tail -n 1 "$dir.out")" "VERDICT: error (interrupted)"
  for _ in $(seq 1 20); do python3 "$C" processes "$dir" >/dev/null 2>&1 && break; sleep 0.5; done
  is "$name: no process is left in its scratch folder" "$(python3 "$C" processes "$dir" 2>&1 | tail -n 1)" "VERDICT: clean"
}

a_test_is_running() { python3 "$C" processes "$1" >/dev/null 2>&1; [[ $? -eq 1 ]]; }
# The first folder is the unchanged script's run; a second one is a mutation's.
mutations_have_started() { [[ "$(find "$1" -maxdepth 2 -name 'mut.*' | wc -l)" -ge 2 ]] && a_test_is_running "$1"; }

interrupt "during the unchanged script's test" control 120 a_test_is_running
interrupt "during the mutation runs" mutations 900 mutations_have_started

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
