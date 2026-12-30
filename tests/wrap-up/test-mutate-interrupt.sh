#!/usr/bin/env bash
# test-mutate-interrupt.sh: does mutate-close-check.py stop its tests when it is interrupted?
#
# Usage: tests/wrap-up/test-mutate-interrupt.sh
# Seven checks of the harness, the first two on a run of two mutations:
#   1. SIGTERM while the unchanged script's test is running. The main thread
#      is waiting on that test, and stops it as it unwinds.
#   2. SIGTERM after the mutation runs have started. Worker threads are
#      waiting on those tests, and the harness stops them all at once.
#   3. A signal that arrives while the main thread holds the lock on the list
#      of running tests. The handler must unwind, and not wait for that lock.
#   4. What a stopped test had locked is opened again, and nothing outside
#      its folder is changed.
#   5. A test that ignores SIGTERM is stopped all the same.
#   6. A test that a signal stopped is KILLED, and not a caught mutation: a
#      stray signal on the machine would otherwise read as a tested behaviour.
#      A signal that stopped one command inside a test is not seen.
#   7. What the test reads beside the script is the text read at the start,
#      for every run.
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

# What a test's end is read as, on a toy script and a toy test that the harness runs as it runs the real ones. The harness is
# pointed at a folder that is not there, so a file it read again for a run would fail that run.
toy="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$H" "$T" 2>&1 <<'PYEOF'
import contextlib, importlib.util, io, os, re, sys, tempfile
spec = importlib.util.spec_from_file_location("harness", sys.argv[1])
harness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(harness)
harness.ROOT = os.path.join(sys.argv[2], "no-such-folder")
scratch = tempfile.mkdtemp(prefix="toy.", dir=sys.argv[2])
test = r"""here="$(cd "$(dirname "$0")/../.." && pwd)"
case "$(cat "$here/skills/wrap-up/close-check.py")" in
  *stops-itself*) kill -TERM $$;;
  *stops-its-last-command*) sh -c 'kill -TERM $$'; exit $?;;
  *fails-and-says-so*) echo "FAIL: it is broken"; exit 1;;
  *fails-with-a-high-code-and-says-so*) echo "FAIL: it is broken"; exit 143;;
  *fails-without-a-word*) exit 1;;
  *exits-255-without-a-word*) exit 255;;
  *loses-a-command-to-a-signal*) sh -c 'kill -TERM $$'; echo "FAIL: a case that needed that command"; exit 1;;
esac
[ "$(cat "$here/skills/wrap-up/SKILL.md")" = "as it was read" ] || { echo "FAIL: the file beside the script is not the text that was read"; exit 1; }
"""
beside = ((harness.BESIDE[0], "as it was read\n"),)
for new in ("stops-itself", "stops-its-last-command", "fails-and-says-so", "fails-with-a-high-code-and-says-so", "fails-without-a-word",
            "exits-255-without-a-word", "loses-a-command-to-a-signal", "plain"):
    state, _, detail = harness.try_one(new, "plain", new, "plain\n", test, beside, scratch)
    print(new, state, "" if state == "MISSED" else detail.split(", in ")[0])


def verdict(mutations, script="plain\n"):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        code = harness.mutate([(new, "plain", new) for new in mutations], script, test, beside, scratch, 2)
    print("run", "+".join(mutations), code, re.sub(r", in \S+:", ":", out.getvalue().strip().split("\n")[-1]))


verdict(["fails-and-says-so", "fails-without-a-word"])
verdict(["fails-and-says-so", "stops-itself"])
verdict(["fails-and-says-so"], script="stops-itself\n")
PYEOF
)"
is "a test that a signal stopped is KILLED, with the signal" "$(grep '^stops-itself ' <<<"$toy")" "stops-itself KILLED signal 15 stopped the test"
is "a test whose last command a signal stopped, and which printed no FAIL line, is KILLED too" "$(grep '^stops-its-last-command ' <<<"$toy")" "stops-its-last-command KILLED signal 15 stopped the test"
is "a test that fails and says so is CAUGHT, with its first FAIL line" "$(grep '^fails-and-says-so ' <<<"$toy")" "fails-and-says-so CAUGHT FAIL: it is broken"
is "a test that fails with a code above 128 and says so is CAUGHT: it was not stopped" "$(grep '^fails-with-a-high-code-and-says-so ' <<<"$toy")" "fails-with-a-high-code-and-says-so CAUGHT FAIL: it is broken"
is "a test that fails without a word is CAUGHT, with its exit code" "$(grep '^fails-without-a-word ' <<<"$toy")" "fails-without-a-word CAUGHT the test exited 1"
is "a test that exits 255 without a word is CAUGHT with that code: 127 is no signal's number" "$(grep '^exits-255-without-a-word ' <<<"$toy")" "exits-255-without-a-word CAUGHT the test exited 255"
is "a test in which a signal stopped one command, and which then failed a case, reads as CAUGHT: the harness does not see that signal" "$(grep '^loses-a-command-to-a-signal ' <<<"$toy")" "loses-a-command-to-a-signal CAUGHT FAIL: a case that needed that command"
is "a test that passes on a changed script has MISSED it, and each run was given the text beside the script that was read at the start" "$(grep '^plain ' <<<"$toy")" "plain MISSED "
is "a run in which every mutation is caught: exit 0" "$(grep '^run fails-and-says-so+fails-without-a-word ' <<<"$toy")" "run fails-and-says-so+fails-without-a-word 0 VERDICT: all 2 mutations caught"
is "a run in which a signal stopped one test: exit 1, and the verdict counts it" "$(grep '^run fails-and-says-so+stops-itself ' <<<"$toy")" "run fails-and-says-so+stops-itself 1 VERDICT: 0 missed, 0 hung, 0 stale, 1 stopped by a signal"
is "a signal that stops the unchanged script's test: exit 3, and the verdict names the signal" "$(grep '^run fails-and-says-so 3 ' <<<"$toy")" "run fails-and-says-so 3 VERDICT: error (the test fails on the unchanged script: it was stopped by signal 15)"

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
