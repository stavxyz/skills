#!/usr/bin/env bash
# test-mutate-interrupt.sh: does mutate-close-check.py stop its tests when it is interrupted?
#
# Usage: tests/wrap-up/test-mutate-interrupt.sh
# Three checks of the harness, the first two on a run of two mutations:
#   1. SIGTERM while the unchanged script's test is running. The main thread
#      is waiting on that test, and stops it as it unwinds.
#   2. SIGTERM after the mutation runs have started. Worker threads are
#      waiting on those tests, and the harness stops them all at once.
#   3. A signal that arrives while the main thread holds the lock on the list
#      of running tests. The handler must unwind, and not wait for that lock.
# In 1 and 2 the harness must exit 3 and end with
# `VERDICT: error (interrupted)`, and the processes of its tests that were
# listed just before the signal must be gone five seconds after it exits.
# Five seconds is a small part of what a test run takes, so a test the
# harness left running is still there to be seen; a wait as long as a test
# run would let it finish by itself and pass. The harness is given an hour
# for each test, so a slow machine does not read as a hung test. This script
# signals only the harness it started, which works under a temp folder of
# this script's own. Exit 0 if every case passes. On 2026-12-28 it took 54
# seconds on a 10-core Mac at a load average of 13.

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

# still_running <lines of "pid<TAB>start time">: the lines whose process is the same one still,
# and has not exited unreaped. The start time tells a pid that was given to another process.
still_running() {
  local pid start now
  while IFS=$'\t' read -r pid start; do
    [[ -n "$pid" ]] || continue
    now="$(LC_ALL=C ps -o stat=,lstart= -p "$pid" 2>/dev/null | xargs)"
    [[ -n "$now" && "$now" != Z* && "${now#* }" == "$start" ]] && printf '%s\t%s\n' "$pid" "$start"
  done <<<"$1"
  return 0
}

# interrupt <what the harness is doing> <folder name> <tries> <command that succeeds once it is time to send the signal>
interrupt() {
  local name=$1 dir="$T/$2" tries=$3 rc noted left deadline; shift 3
  mkdir "$dir"
  TMPDIR="$dir" python3 "$H" --jobs 2 --timeout 3600 --only "stop: SIGKILL is sent" --only "main: a usage error exits 2" > "$dir.out" 2>&1 &
  harness=$!
  for _ in $(seq 1 "$tries"); do "$@" "$dir" && break; kill -0 "$harness" 2>/dev/null || break; sleep 1; done
  "$@" "$dir"; is "$name: the harness had reached that point when the signal was sent" "$?" 0
  noted="$(python3 "$C" processes "$dir" 2>/dev/null | awk -F'\t' '$1 ~ /^[0-9]+$/ {print $1 "\t" $2}')"
  is "$name: the tests' processes were listed before the signal" "$([[ -n "$(still_running "$noted")" ]] && echo yes || echo no)" yes
  kill -TERM "$harness" 2>/dev/null; wait "$harness"; rc=$?; harness=""
  deadline=$((SECONDS + 5)); left="$(still_running "$noted")"
  while [[ -n "$left" && "$SECONDS" -lt "$deadline" ]]; do sleep 0.2; left="$(still_running "$noted")"; done
  is "$name: exit" "$rc" 3
  is "$name: last line" "$(tail -n 1 "$dir.out")" "VERDICT: error (interrupted)"
  is "$name: the processes listed before the signal were gone five seconds after the harness" "$left" ""
  is "$name: no process is left in its scratch folder" "$(python3 "$C" processes "$dir" 2>&1 | tail -n 1)" "VERDICT: clean"
}

a_test_is_running() { python3 "$C" processes "$1" >/dev/null 2>&1; [[ $? -eq 1 ]]; }
# The first folder is the unchanged script's run; a second one is a mutation's.
mutations_have_started() { [[ "$(find "$1" -maxdepth 2 -name 'mut.*' | wc -l)" -ge 2 ]] && a_test_is_running "$1"; }

interrupt "during the unchanged script's test" control 120 a_test_is_running
interrupt "during the mutation runs" mutations 3600 mutations_have_started

# The alarm ends a handler that waits for the lock, which would otherwise never return.
held="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$H" 2>/dev/null <<'PYEOF'
import importlib.util, os, signal, sys
spec = importlib.util.spec_from_file_location("harness", sys.argv[1])
harness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(harness)
signal.signal(signal.SIGTERM, harness.interrupted)
signal.alarm(20)
try:
    with harness.LIVE_LOCK:
        os.kill(os.getpid(), signal.SIGTERM)
        for _ in range(100000):   # the handler runs between two steps of this thread
            pass
    print("the signal was not answered")
except harness.Interrupted:
    print("unwound")
PYEOF
)"
is "a signal that arrives while the main thread holds the lock on the running tests" "$held" unwound

# What a stopped test had locked is opened again, and nothing outside the folder is changed.
u="$(mktemp -d "${TMPDIR:-/tmp}/mutate-unlock.XXXXXX")"
mkdir -p "$u/in/locked/deep" "$u/out"; echo x > "$u/in/locked/deep/file"; echo y > "$u/in/secret"; echo z > "$u/out/theirs"
echo w > "$u/out/also-theirs"; ln "$u/out/also-theirs" "$u/in/second-name"
ln -s "$u/out/theirs" "$u/in/link"; ln -s "$u/in/gone" "$u/in/dangling"
chmod 644 "$u/in/locked/deep/file"; chmod 000 "$u/in/secret" "$u/out/theirs" "$u/out/also-theirs"; chmod 400 "$u/in/locked/deep"; chmod 000 "$u/in/locked"
modes="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$H" "$u" 2>&1 <<'PYEOF'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("harness", sys.argv[1])
harness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(harness)
harness.unlock(os.path.join(sys.argv[2], "in"))
harness.unlock(os.path.join(sys.argv[2], "nowhere"))   # a folder that is not there is not an error
print(" ".join(oct(os.stat(os.path.join(sys.argv[2], name)).st_mode & 0o777)
               for name in ("in/locked", "in/locked/deep", "in/locked/deep/file", "in/secret", "out/theirs", "out/also-theirs")))
PYEOF
)"
is "unlock opens a locked folder, a folder that could be listed and not entered, and a locked file, and leaves alone a file it can read, one that a link points at outside, and one that has a second name outside" "$modes" "0o700 0o700 0o644 0o600 0o0 0o0"
chmod 600 "$u/out/theirs" "$u/out/also-theirs"

# A test is stopped with a signal it cannot ignore.
deaf="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$H" 2>&1 <<'PYEOF'
import importlib.util, subprocess, sys
spec = importlib.util.spec_from_file_location("harness", sys.argv[1])
harness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(harness)
ignores = "import signal, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); print('ready', flush=True); time.sleep(600)"
test = subprocess.Popen([sys.executable, "-c", ignores], stdout=subprocess.PIPE, text=True, start_new_session=True)
test.stdout.readline()   # from here on it ignores SIGTERM
harness.stop_group(test.pid)
try:
    print("ended by signal", -test.wait(timeout=30))
except subprocess.TimeoutExpired:
    test.kill()
    print("still running")
PYEOF
)"
is "a test that ignores SIGTERM is stopped all the same" "$deaf" "ended by signal 9"

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
