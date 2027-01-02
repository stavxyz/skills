#!/usr/bin/env bash
# test-mutate-interrupt.sh: does mutate-close-check.py stop its tests when it is interrupted?
#
# Usage: tests/wrap-up/test-mutate-interrupt.sh
# Eleven checks of the harness, the first two on a run of two mutations:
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
#   8. What a run leaves in the temp folder: nothing where every mutation is
#      caught, the folder of a MISSED or a KILLED mutation and no other, and
#      the one of the unchanged script when its test fails, with a line that
#      says where before the verdict, and nothing after an interrupt. Only
#      the folders the harness made are removed: what a test put beside its
#      folder stays, and is counted. A folder that a test left read-only is
#      removed, and a link that a test put where its temp folder or its own
#      folder was is not followed.
#   9. TERM, INT, and HUP once a MISSED line is printed, with a test running:
#      the test is stopped, and the folder that the line names is kept. A HUP
#      that was ignored when the harness started changes nothing. TERM
#      between the making of a test's folder and the note of it leaves no
#      folder.
#  10. TERM as the verdict is printed changes nothing, and an error of
#      Python's in a run ends in a verdict and exit 3, with its tests stopped,
#      the folder that a line names kept and counted, and a link that a test
#      put where the scratch folder was not followed.
#  11. A reader of the harness's output that goes away after the first line:
#      the harness stops its tests, removes its folders, the one that the
#      unprinted line would have named too, and exits 3. So does a run whose
#      verdict alone names a folder and cannot be printed.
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
  is "$name: no line names a test's folder, and none is left in the temp folder" "$(grep -c '^kept' "$dir.out") $(find "$dir" -maxdepth 1 -name 'mutate-close-check.*' | wc -l | tr -d ' ')" "0 0"
}

a_test_is_running() { python3 "$C" processes "$1" >/dev/null 2>&1; [[ $? -eq 1 ]]; }
# The folder of the unchanged script's run is removed once its test has passed, so two folders are the two mutations'.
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
    state, _, detail, _ = harness.try_one(new, "plain", new, "plain\n", test, beside, scratch)
    print(new, state, "" if state == "MISSED" else detail.split(", in ")[0])


def verdict(mutations, script="plain\n"):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        code, said = harness.mutate([(new, "plain", new) for new in mutations], script, test, beside, scratch, 2)
    print("run", "+".join(mutations), code, re.sub(r", in \S+:", ":", said))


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

# What a run leaves in the temp folder, and how a run ends that is cut short. A toy repository stands for this one. Its test
# always leaves a locked folder in its temp folder, as a test that is stopped does, and then does what its script's text names:
# one text for each behaviour. A text that names none passes, so its mutation is MISSED. Each run is given a temp folder of its
# own. A toy test that waits notes its own pid and the pid of the sleep it waits for in $NOTED, and each sleep ends by itself.
# The `waits` one passes once another test has noted itself and the file $GO is there, so its mutation is MISSED, and its
# line would name its folder.
toyroot="$T/toy-root"; mkdir -p "$toyroot/skills/wrap-up" "$toyroot/tests/wrap-up"
echo plain > "$toyroot/skills/wrap-up/close-check.py"; echo beside > "$toyroot/skills/wrap-up/SKILL.md"; echo beside > "$toyroot/tests/wrap-up/probe-processes-names.py"
cat > "$toyroot/tests/wrap-up/test-close-check.sh" <<'TOYEOF'
here="$(cd "$(dirname "$0")/../.." && pwd)"; text="$(cat "$here/skills/wrap-up/close-check.py")"
mkdir -p "$TMPDIR/made/locked"; echo x > "$TMPDIR/made/locked/file"; chmod 000 "$TMPDIR/made/locked"
case "$text" in
  *slow*) /bin/sleep 300 & echo "$$ $!" >> "$NOTED"; wait $!; echo "FAIL: it is slow"; exit 1;;
  *brief*) /bin/sleep 10 & echo "$$ $!" >> "$NOTED"; wait $!; echo "FAIL: it is brief"; exit 1;;
  *waits*) n=0; while { [ ! -s "$NOTED" ] || [ ! -e "$GO" ]; } && [ $((n += 1)) -le 600 ]; do sleep 0.1; done;;
  *links-scratch*) s="$(dirname "$here")"; mv "$s" "$s.moved"; ln -s "$OUTSIDE" "$s"; printf '\377\n'; exit 1;;
  *not-text*) n=0; while [ ! -s "$NOTED" ] && [ $((n += 1)) -le 300 ]; do sleep 0.1; done; printf '\377\n'; exit 1;;
  *read-only*) mkdir "$TMPDIR/ro"; echo x > "$TMPDIR/ro/file"; chmod 500 "$TMPDIR/ro"; echo "FAIL: it is broken"; exit 1;;
  *links-its-temp*) mv "$TMPDIR" "$TMPDIR.moved"; ln -s "$OUTSIDE" "$TMPDIR"; echo "FAIL: it is broken"; exit 1;;
  *links-itself*) mv "$here" "$here.moved"; ln -s "$OUTSIDE" "$here"; echo "FAIL: it is broken"; exit 1;;
  *stranger*) echo theirs > "$here/../stranger.txt"; mkdir "$here/../mut.stranger"; echo theirs > "$here/../mut.stranger/file"; echo "FAIL: it is broken"; exit 1;;
  *stops-itself*) kill -TERM $$;;
  *broken*) echo "FAIL: it is broken"; exit 1;;
esac
TOYEOF
# The same repository with a script on which the test fails as it is.
toyfails="$T/toy-fails"; mkdir -p "$toyfails/skills" "$toyfails/tests"; cp -R "$toyroot/skills/wrap-up" "$toyfails/skills/"; cp -R "$toyroot/tests/wrap-up" "$toyfails/tests/"
echo broken > "$toyfails/skills/wrap-up/close-check.py"
# toy.py HARNESS ROOT TEXT...: a run of the harness on the repository ROOT, with one mutation for each text, which takes the place
# of `plain` in the script. It prints what the run printed, and the run's exit code on a last line where the run came to its end.
# With $TERM_AT_VERDICT set, the harness is sent TERM as it prints its verdict, and with $TERM_AT_MKDTEMP, as it has made the
# folder of its first test and has not yet noted it.
cat > "$T/toy.py" <<'PYEOF'
import builtins, importlib.util, os, signal, sys
spec = importlib.util.spec_from_file_location("harness", sys.argv[1])
harness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(harness)
harness.ROOT = sys.argv[2]
harness.MUTATIONS = [(f"toy: {new}", "plain", new) for new in sys.argv[3:]]
if os.environ.get("TERM_AT_VERDICT"):
    def printing(*args, **more):
        if args and str(args[0]).startswith("VERDICT: "):
            os.kill(os.getpid(), signal.SIGTERM)
            for _ in range(100000):   # the handler runs between two steps of this thread
                pass
        builtins.print(*args, **more)
    harness.print = printing
if os.environ.get("TERM_AT_MKDTEMP"):
    making = harness.tempfile.mkdtemp
    def made(*args, **more):
        d = making(*args, **more)
        if more.get("prefix") == "mut.":
            os.kill(os.getpid(), signal.SIGTERM)
            for _ in range(100000):   # the handler runs between two steps of this thread
                pass
        return d
    harness.tempfile.mkdtemp = made
code = harness.main(["mutate-close-check.py", "--jobs", "2"])
sys.stdout.flush()
print(f"exit {code}")
PYEOF
# ran TMPDIR TEXT...: such a run on the toy repository, or on the one named in $run_root, in a temp folder that is made here.
ran() { mkdir "$1"; TMPDIR="$1" PYTHONDONTWRITEBYTECODE=1 python3 "$T/toy.py" "$H" "${run_root:-$toyroot}" "${@:2}" 2>&1; }
# gone FILE: how many of the processes that toy tests noted in FILE are still there five seconds from now at the latest: a toy
# test by its pid and its script's name, and the sleep it waits for by its pid and its command.
gone() {
  local tries=0 left=1 t s
  while [[ "$left" -gt 0 && $((tries += 1)) -le 25 ]]; do
    left=0
    while read -r t s; do
      if [[ "$(ps -o command= -p "$t" 2>/dev/null)" == *test-close-check.sh* ]]; then left=$((left + 1)); fi
      if [[ "$(ps -o command= -p "$s" 2>/dev/null)" == "/bin/sleep 300" ]]; then left=$((left + 1)); fi
    done < "$1"
    if [[ "$left" -gt 0 ]]; then sleep 0.2; fi
  done
  echo "$left"
}
# A folder that is not the harness's, with two locked folders in it: a toy test puts a link to it where its temp folder or its
# own folder was. `outside` prints what must be as it was afterwards.
mkdir -p "$T/outside/locked" "$T/outside/tmp/locked"; echo theirs > "$T/outside/file"; chmod 000 "$T/outside/locked" "$T/outside/tmp/locked"
outside() { echo "$(ls -ld "$T/outside/locked" | cut -c1-10) $(ls -ld "$T/outside/tmp/locked" | cut -c1-10) $(cat "$T/outside/file") $(find "$T/outside" -mindepth 1 2>/dev/null | wc -l | tr -d ' ')"; }
theirs="$(outside)"

caught="$(ran "$T/tmp-caught" broken-one broken-two)"
is "a run in which every mutation is caught: the verdict is the last line it prints, and no line says that something is kept" "$(tail -n 2 <<<"$caught" | tr '\n' '|') $(grep -c '^kept' <<<"$caught")" "VERDICT: all 2 mutations caught|exit 0| 0"
is "a run in which every mutation is caught leaves nothing in the temp folder" "$(find "$T/tmp-caught" -mindepth 1 | wc -l | tr -d ' ')" 0
missed="$(ran "$T/tmp-missed" broken-one unseen broken-two)"
named="$(awk -F'\t' '$1 == "MISSED" {print $3}' <<<"$missed")"
is "a run with a MISSED mutation: a line before the verdict says where its folder is kept" "$(tail -n 3 <<<"$missed" | tr '\n' '|')" "kept"$'\t'"$(dirname "$named")"$'\t'"1 folder(s) named in this output|VERDICT: 1 missed, 0 hung, 0 stale, 0 stopped by a signal|exit 1|"
is "the folder kept is the one that the MISSED line names, and the only one" "$(find "$T/tmp-missed" -mindepth 2 -maxdepth 2) $(find "$T/tmp-missed" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "$named 1"
is "what its test had locked in that folder can be read" "$(cat "$named/tmp/made/locked/file" 2>&1)" x
# A mutation whose test a signal stopped: its folder is named on the KILLED line, and kept as a MISSED one is.
killed="$(ran "$T/tmp-killed" broken-one stops-itself broken-two)"
named="$(sed -n 's/^KILLED	toy: stops-itself	signal 15 stopped the test, in //p' <<<"$killed")"
is "a run with a KILLED mutation: a line before the verdict says where its folder is kept" "$(tail -n 3 <<<"$killed" | tr '\n' '|')" "kept"$'\t'"$(dirname "$named")"$'\t'"1 folder(s) named in this output|VERDICT: 0 missed, 0 hung, 0 stale, 1 stopped by a signal|exit 1|"
is "the folder kept is the one that the KILLED line names, and the only one" "$(find "$T/tmp-killed" -mindepth 2 -maxdepth 2) $(find "$T/tmp-killed" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "$named 1"
# A test that fails on the script as it is: the one line that names its folder is the verdict, which comes after the line that
# says the folder is kept. That line counts what this output names, and does not say `above`.
fails="$(run_root="$toyfails" ran "$T/tmp-fails" other)"
named="$(find "$T/tmp-fails" -mindepth 2 -maxdepth 2)"
is "a run whose test fails on the unchanged script: its folder is kept, and counted as named before the verdict names it" "$(tail -n 3 <<<"$fails" | tr '\n' '|')" "kept"$'\t'"$(dirname "$named")"$'\t'"1 folder(s) named in this output|VERDICT: error (the test fails on the unchanged script, in $named: it exited 1: FAIL: it is broken)|exit 3|"
# A test that leaves a folder it can read and cannot write in: the folder is opened and removed with the rest.
readonly_run="$(ran "$T/tmp-read-only" read-only)"
is "a run whose test leaves a folder that cannot be written in: nothing is kept, and nothing is left in the temp folder" "$(tail -n 2 <<<"$readonly_run" | tr '\n' '|') $(grep -c '^kept' <<<"$readonly_run") $(find "$T/tmp-read-only" -mindepth 1 | wc -l | tr -d ' ')" "VERDICT: all 1 mutations caught|exit 0| 0 0"
# A test that puts a link to a folder outside where its temp folder was: the link is not followed, so what is locked outside
# stays locked, and the test's folder is removed with the link in it.
linked="$(OUTSIDE="$T/outside" ran "$T/tmp-links-temp" links-its-temp)"
is "a run whose test puts a link where its temp folder was: the folder outside is as it was, and nothing is left in the temp folder" "$(tail -n 2 <<<"$linked" | tr '\n' '|') $(outside) $(find "$T/tmp-links-temp" -mindepth 1 | wc -l | tr -d ' ')" "VERDICT: all 1 mutations caught|exit 0| $theirs 0"
# A test that puts a link where its own folder was, and its folder beside it: the link is not followed and stays, as a folder
# that could not be removed, and the moved folder is one this run did not make, which stays as well.
linked="$(OUTSIDE="$T/outside" ran "$T/tmp-links-itself" links-itself)"
scratch="$(find "$T/tmp-links-itself" -mindepth 1 -maxdepth 1)"
is "a run whose test puts a link where its own folder was: the line says what could not be removed and what the run did not make" "$(tail -n 3 <<<"$linked" | tr '\n' '|')" "kept"$'\t'"$scratch"$'\t'"0 folder(s) named in this output, 1 that could not be removed, and 1 that this run did not make|VERDICT: all 1 mutations caught|exit 0|"
is "the folder outside is as it was, and the link and the moved folder are left" "$(outside) $(find "$scratch" -mindepth 1 -maxdepth 1 -type l | wc -l | tr -d ' ') $(find "$scratch" -mindepth 1 -maxdepth 1 -type d -name 'mut.*.moved' | wc -l | tr -d ' ') $(find "$scratch" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "$theirs 1 1 2"
# A test that puts a file and a folder named `mut.stranger` beside its own folder: the harness removes the folders it made, and
# does not go by a name, so both are still there, and the line counts them as what the run did not make.
stranger="$(ran "$T/tmp-stranger" stranger)"
scratch="$(find "$T/tmp-stranger" -mindepth 1 -maxdepth 1)"
is "a run whose test puts a folder with the name of a test's folder beside its own: the line counts what the run did not make" "$(tail -n 3 <<<"$stranger" | tr '\n' '|')" "kept"$'\t'"$scratch"$'\t'"0 folder(s) named in this output, and 2 that this run did not make|VERDICT: all 1 mutations caught|exit 0|"
is "what the test put there is still there, and the test's own folder is gone" "$(cat "$scratch/stranger.txt" "$scratch/mut.stranger/file" 2>&1 | tr '\n' ' ')$(find "$scratch" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "theirs theirs 2"

# TERM, INT, and HUP once a MISSED line is printed, with a test of another mutation running: that test and its sleep are stopped,
# the exit is 3, and the folder the MISSED line names is kept, and no other. A harness started with `&` in a script has INT
# ignored when it starts, and sets its own handler all the same.
for sig in TERM INT HUP; do
  mkdir "$T/tmp-sig-$sig"; : > "$T/noted-$sig"
  TMPDIR="$T/tmp-sig-$sig" NOTED="$T/noted-$sig" PYTHONDONTWRITEBYTECODE=1 python3 "$T/toy.py" "$H" "$toyroot" unseen slow > "$T/sig-$sig.out" 2>&1 &
  harness=$!
  tries=0; while { ! grep -q '^MISSED' "$T/sig-$sig.out" || [[ ! -s "$T/noted-$sig" ]]; } && kill -0 "$harness" 2>/dev/null && [[ $((tries += 1)) -le 600 ]]; do sleep 0.1; done
  is "$sig after a MISSED line: the line was printed, and a test was running, when the signal was sent" "$(grep -c '^MISSED' "$T/sig-$sig.out") $([[ -s "$T/noted-$sig" ]] && echo running)" "1 running"
  kill "-$sig" "$harness" 2>/dev/null; wait "$harness"; rc=$?; harness=""
  named="$(awk -F'\t' '$1 == "MISSED" {print $3}' "$T/sig-$sig.out")"
  is "$sig after a MISSED line: exit 3, and the line that says what is kept comes before the verdict" "$rc $(tail -n 2 "$T/sig-$sig.out" | tr '\n' '|')" "3 kept"$'\t'"$(dirname "$named")"$'\t'"1 folder(s) named in this output|VERDICT: error (interrupted)|"
  is "$sig after a MISSED line: the test that was running and its sleep are stopped" "$(gone "$T/noted-$sig")" 0
  is "$sig after a MISSED line: the folder kept is the one that the line names, and the only one" "$(find "$T/tmp-sig-$sig" -mindepth 2 -maxdepth 2) $(find "$T/tmp-sig-$sig" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "$named 1"
done
# A harness started where HUP is ignored, as under nohup: a HUP sent while a test is running changes nothing, and the run goes
# on to its verdict. The test's sleep, of ten seconds, must be running just before the HUP is sent, and the harness when it is:
# a HUP that came after the run had ended would show nothing, and the case fails then, which is a false alarm and no false pass.
mkdir "$T/tmp-nohup"; : > "$T/noted-nohup"
(trap '' HUP; TMPDIR="$T/tmp-nohup" NOTED="$T/noted-nohup" PYTHONDONTWRITEBYTECODE=1 exec python3 "$T/toy.py" "$H" "$toyroot" brief > "$T/nohup.out" 2>&1) &
harness=$!
tries=0; while [[ ! -s "$T/noted-nohup" ]] && kill -0 "$harness" 2>/dev/null && [[ $((tries += 1)) -le 600 ]]; do sleep 0.1; done
slept="$(awk '{print $2}' "$T/noted-nohup" 2>/dev/null)"; during="$([[ "$(ps -o command= -p "${slept:-0}" 2>/dev/null)" == "/bin/sleep 10" ]] && echo running || echo ended)"
kill -HUP "$harness" 2>/dev/null; sent=$?; wait "$harness"; rc=$?; harness=""
is "HUP to a harness that was started with HUP ignored: the HUP reached a harness whose test was running, and the run goes on to its verdict" "$during $sent $rc $(tail -n 2 "$T/nohup.out" | tr '\n' '|') $(find "$T/tmp-nohup" -mindepth 1 | wc -l | tr -d ' ')" "running 0 0 VERDICT: all 1 mutations caught|exit 0| 0"
# TERM between the making of the first test's folder and the note of it: the harness does not unwind there, so the folder is
# one it knows, and it is removed with the rest. A harness that unwound there would leave it, and count it as not its own.
early="$(TERM_AT_MKDTEMP=1 ran "$T/tmp-at-mkdtemp" broken-one)"; rc=$?
is "TERM as a test's folder has been made and not yet noted: exit 3, no line says that something is kept, and nothing is left in the temp folder" "$rc $(tail -n 1 <<<"$early") $(grep -c '^kept' <<<"$early") $(find "$T/tmp-at-mkdtemp" -mindepth 1 | wc -l | tr -d ' ')" "3 VERDICT: error (interrupted) 0 0"
# TERM as the verdict is printed, once the last test has ended and the folders are removed: the verdict stands, with its own exit.
late="$(TERM_AT_VERDICT=1 ran "$T/tmp-at-verdict" broken-one)"
is "TERM as the verdict is printed: the verdict is printed all the same, with its exit, and no traceback" "$(tail -n 2 <<<"$late" | tr '\n' '|') $(grep -c '^Traceback\|interrupted' <<<"$late") $(find "$T/tmp-at-verdict" -mindepth 1 | wc -l | tr -d ' ')" "VERDICT: all 1 mutations caught|exit 0| 0 0"
# An error of Python's in a run, here a test that prints a byte that is no UTF-8 while the test of another mutation is running:
# the run ends with exit 3 and a verdict that names the error, behind its traceback, with that other test stopped and nothing
# left in the temp folder.
: > "$T/noted-error"
errored="$(NOTED="$T/noted-error" ran "$T/tmp-error" not-text slow)"; rc=$?
is "an error of Python's in a run: exit 3, and the last line is a verdict that names it" "$rc $(grep -c '^Traceback' <<<"$errored") $(tail -n 1 <<<"$errored" | sed 's/(UnicodeDecodeError: .*)$/(UnicodeDecodeError: ...)/')" "3 1 VERDICT: error (UnicodeDecodeError: ...)"
is "an error of Python's in a run: the test that was running and its sleep are stopped, and nothing is left in the temp folder" "$([[ -s "$T/noted-error" ]] && echo running) $(gone "$T/noted-error") $(find "$T/tmp-error" -mindepth 1 | wc -l | tr -d ' ')" "running 0 0"
# The same error once a MISSED line is printed: the line that says what is kept comes before the verdict on this path too, and
# the folder it counts is the one that the MISSED line names.
: > "$T/noted-error-kept"
errored="$(NOTED="$T/noted-error-kept" ran "$T/tmp-error-kept" unseen not-text slow)"; rc=$?
named="$(awk -F'\t' '$1 == "MISSED" {print $3}' <<<"$errored")"
is "an error of Python's after a MISSED line: exit 3, and the line that says what is kept comes before the verdict" "$rc $(tail -n 2 <<<"$errored" | sed 's/(UnicodeDecodeError: .*)$/(UnicodeDecodeError: ...)/' | tr '\n' '|')" "3 kept"$'\t'"$(dirname "$named")"$'\t'"1 folder(s) named in this output|VERDICT: error (UnicodeDecodeError: ...)|"
is "an error of Python's after a MISSED line: the folder kept is the one that the line names, and the only one, and the test that was running is stopped" "$(find "$T/tmp-error-kept" -mindepth 2 -maxdepth 2) $(find "$T/tmp-error-kept" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ') $(gone "$T/noted-error-kept")" "$named 1 0"
# A test that puts a link to a folder outside where the harness's scratch folder was, and then ends the run with that error:
# the end of such a run opens what a stopped test had locked in the scratch folder, and does not follow the link, so what is
# locked outside stays locked. The line counts the three things the link shows as what the run did not make.
linked="$(OUTSIDE="$T/outside" ran "$T/tmp-links-scratch" links-scratch)"; rc=$?
scratch="$(find "$T/tmp-links-scratch" -mindepth 1 -maxdepth 1 -type l)"
is "an error of Python's in a run whose test put a link where the scratch folder was: the link is not followed, and the folder outside is as it was" "$rc $(tail -n 2 <<<"$linked" | sed 's/(UnicodeDecodeError: .*)$/(UnicodeDecodeError: ...)/' | tr '\n' '|') $(outside)" "3 kept"$'\t'"$scratch"$'\t'"0 folder(s) named in this output, and 3 that this run did not make|VERDICT: error (UnicodeDecodeError: ...)| $theirs"
# The reader of the harness's output goes away after the first line, as `head -n 1` does, while a test is running: the next
# line cannot be printed, and the harness ends as with any error of Python's. It stops its tests before it tries to print a
# traceback, which cannot be printed either, removes its folders, and exits 3. The line that cannot be printed is that of a
# MISSED mutation, which would have named the test's folder: no line names it now, so it goes with the rest. A harness that
# printed first would leave its tests running to their end and answer no TERM: one that has not ended after thirty seconds
# is sent KILL here, and its tests then end by themselves.
mkdir "$T/tmp-gone"; : > "$T/noted-gone"; mkfifo "$T/gone.fifo"
head -n 1 < "$T/gone.fifo" > "$T/gone.out" & reader=$!
TMPDIR="$T/tmp-gone" NOTED="$T/noted-gone" GO="$T/go-gone" PYTHONDONTWRITEBYTECODE=1 python3 "$T/toy.py" "$H" "$toyroot" broken-one waits slow > "$T/gone.fifo" 2>&1 &
harness=$!
wait "$reader"   # it has read the first line, and gone
tries=0; while [[ ! -s "$T/noted-gone" ]] && kill -0 "$harness" 2>/dev/null && [[ $((tries += 1)) -le 600 ]]; do sleep 0.1; done
during="$([[ -s "$T/noted-gone" ]] && echo running)"; : > "$T/go-gone"
tries=0; while kill -0 "$harness" 2>/dev/null && [[ $((tries += 1)) -le 300 ]]; do sleep 0.1; done
if kill -0 "$harness" 2>/dev/null; then ended="not ended"; kill -KILL "$harness" 2>/dev/null; else ended=ended; fi
wait "$harness"; rc=$?; harness=""
is "a reader of the output that goes away after the first line, with a test running: the harness ends with exit 3, its test and the sleep are stopped, and nothing is left in the temp folder" "$(cut -f1 "$T/gone.out") $during $ended $rc $(gone "$T/noted-gone") $(find "$T/tmp-gone" -mindepth 1 | wc -l | tr -d ' ')" "CAUGHT running ended 3 0 0"
# A test that fails on the script as it is, with a reader that has gone before a line is printed: the verdict alone would have
# named the test's folder, and it cannot be printed, so the folder goes with the rest.
mkdir "$T/tmp-gone-fails"; mkfifo "$T/gone-fails.fifo"
: < "$T/gone-fails.fifo" & reader=$!
TMPDIR="$T/tmp-gone-fails" PYTHONDONTWRITEBYTECODE=1 python3 "$T/toy.py" "$H" "$toyfails" other > "$T/gone-fails.fifo" 2>&1; rc=$?
wait "$reader"
is "a reader of the output that has gone before the verdict of a run whose test fails on the unchanged script: exit 3, and nothing is left in the temp folder" "$rc $(find "$T/tmp-gone-fails" -mindepth 1 | wc -l | tr -d ' ')" "3 0"
chmod 700 "$T/outside/locked" "$T/outside/tmp/locked"

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
