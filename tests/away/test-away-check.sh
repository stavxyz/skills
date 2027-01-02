#!/usr/bin/env bash
# test-away-check.sh: tests skills/away/away-check.py.
#
# Usage: tests/away/test-away-check.sh
# Exit:  0 if every case passes, 1 otherwise.
#
# Each case runs the script with an environment that holds only what the case
# names, and with a PATH that holds only a stand-in `pmset` (or none). The
# stand-in prints what the case gives it and refuses any call but `pmset -g`.
# A case compares the whole of stdout, so a line that is added, dropped, or
# reworded fails here. The script is run under `python3` and, where there is
# one, under /usr/bin/python3 (3.9 on macOS).
#
# The last case is the one thing read from this machine: where it has a real
# pmset, that `pmset -g` still prints a `sleep` line the script can read. Run
# this file after an update of macOS.
#
# It reaches no network, starts no session, and writes only under a scratch
# folder it makes in the system temp folder.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/skills/away/away-check.py"
S="$(mktemp -d "${TMPDIR:-/tmp}/away-check-test.XXXXXX")"
mkdir "$S/stub" "$S/broken" "$S/empty" "$S/cwd"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n  want [%s]\n  got  [%s]\n' "$1" "$3" "$2"; fi; }
lines() { local IFS=$'\n'; echo "$*"; }

cat > "$S/stub/pmset" <<'EOF'
#!/bin/sh
# A stand-in for pmset: prints PMSET_OUT, and PMSET_ERR on stderr if there is one, and exits PMSET_EXIT, for `pmset -g` alone.
if [ "$#" -ne 1 ] || [ "$1" != "-g" ]; then echo "stand-in pmset: unexpected call: $*" >&2; exit 64; fi
printf '%s\n' "$PMSET_OUT"
if [ -n "${PMSET_ERR:-}" ]; then echo "$PMSET_ERR" >&2; fi
exit "${PMSET_EXIT:-0}"
EOF
printf '#!/nonexistent/interpreter\n' > "$S/broken/pmset"
chmod +x "$S/stub/pmset" "$S/broken/pmset"

# What `pmset -g` printed on macOS 26.6.2 on 2027-01-01, with the `sleep` line left for each case to give.
PM_HEAD='System-wide power settings:
Currently in use:
 standby              1
 Sleep On Power Button 1
 hibernatefile        /var/vm/sleepimage
 disksleep            10'
PM_TAIL=' hibernatemode        3
 ttyskeepawake        1
 displaysleep         10 (display sleep prevented by caffeinate)
 tcpkeepalive         1'
pm() { printf '%s\n%s\n%s' "$PM_HEAD" "$1" "$PM_TAIL"; }
OFF="$(pm ' sleep                0')"

BG="ok: session: a background session (CLAUDE_JOB_DIR is set), which needs no terminal"
LOCAL="ok: session: no ssh connection and no terminal multiplexer seen"
LOCAL_NOTE="note: a session in a local terminal lasts as long as that terminal stays open"
SLEEP_OFF="ok: sleep: the system sleep timer is off (pmset -g: sleep 0)"
LID="note: a laptop's lid is not checked, and a closed lid has been seen to put a laptop to sleep"
HELD_NOTE="note: that lasts only as long as the process that holds it off keeps running"
NO_PMSET="could not tell: sleep: not checked, since there is no pmset on PATH (only macOS is read)"
PASS="VERDICT: nothing seen that stops this session"
mux() { echo "ok: session: inside a terminal multiplexer ($1 is set)"; }
ssh_stop() { echo "will stop: session: it came in over ssh ($1 is set) and is in no terminal multiplexer, so it ends when the ssh connection does"; }

# run DIR [NAME=VALUE...]: the script with DIR as its whole PATH and the named variables as its whole environment.
run() {
  local dir="$1"; shift
  out="$(cd "$S/cwd" && env -i PATH="$dir" "$@" "$py" "$SCRIPT" 2>"$S/stderr")"; code=$?
}
# case_is NAME EXIT STDOUT: what the last run gave.
case_is() { is "$1 ($label): exit" "$code" "$2"; is "$1 ($label): stdout" "$out" "$3"; is "$1 ($label): stderr" "$(cat "$S/stderr")" ""; }

pythons=("$(python3 -c 'import sys; print(sys.executable)')")
if [[ -x /usr/bin/python3 && "${pythons[0]}" != /usr/bin/python3 ]]; then pythons+=(/usr/bin/python3); fi

for py in "${pythons[@]}"; do
  label="$("$py" -c 'import sys; print("python %d.%d" % sys.version_info[:2])')"

  # --- how the session is attached (sleep is off in each, so that only the session line varies)
  run "$S/stub" PMSET_OUT="$OFF" CLAUDE_JOB_DIR=/jobs/1 SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22" SSH_TTY=/dev/ttys001
  case_is "a background session, though it came in over ssh" 0 "$(lines "$BG" "$SLEEP_OFF" "$LID" "$PASS")"
  for name in TMUX STY ZELLIJ; do
    run "$S/stub" PMSET_OUT="$OFF" "$name=0" SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22"
    case_is "over ssh, inside a multiplexer ($name)" 0 "$(lines "$(mux "$name")" "$SLEEP_OFF" "$LID" "$PASS")"
  done
  run "$S/stub" PMSET_OUT="$OFF" CLAUDE_JOB_DIR= TMUX=/tmp/tmux-501/default,1,0
  case_is "an empty CLAUDE_JOB_DIR is not a background session" 0 "$(lines "$(mux TMUX)" "$SLEEP_OFF" "$LID" "$PASS")"
  for name in SSH_CONNECTION SSH_TTY; do
    run "$S/stub" PMSET_OUT="$OFF" "$name=x"
    case_is "over ssh, in no multiplexer ($name)" 1 "$(lines "$(ssh_stop "$name")" "$SLEEP_OFF" "$LID" "VERDICT: will stop (1 seen)")"
  done
  run "$S/stub" PMSET_OUT="$OFF" TMUX= STY= ZELLIJ= SSH_TTY=/dev/ttys001
  case_is "an empty multiplexer variable is not a multiplexer" 1 "$(lines "$(ssh_stop SSH_TTY)" "$SLEEP_OFF" "$LID" "VERDICT: will stop (1 seen)")"
  run "$S/stub" PMSET_OUT="$OFF" SSH_CONNECTION= SSH_TTY=
  case_is "a local terminal" 0 "$(lines "$LOCAL" "$LOCAL_NOTE" "$SLEEP_OFF" "$LID" "$PASS")"

  # --- sleep (inside tmux in each, so that only the sleep lines vary)
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by caffeinate, caffeinate, powerd, caffeinate, coreaudiod)')"
  case_is "sleep held off" 0 "$(lines "$(mux TMUX)" "ok: sleep: the timer is 1 minute(s), and sleep is held off now by caffeinate, powerd, coreaudiod" "$HELD_NOTE" "$LID" "$PASS")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                10')"
  case_is "a sleep timer and nothing holding it off, while the display's sleep is held off" 1 "$(lines "$(mux TMUX)" \
    "will stop: sleep: the machine sleeps after 10 idle minute(s), and nothing is holding sleep off now (pmset -g: sleep 10)" "$LID" "VERDICT: will stop (1 seen)")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                0 (sleep prevented by caffeinate)')"
  case_is "a timer that is off, with a holder named" 0 "$(lines "$(mux TMUX)" "$SLEEP_OFF" "$LID" "$PASS")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                5 (imposed by a policy of the administrator, always)')"
  case_is "words after the timer that the script does not know" 3 "$(lines "$(mux TMUX)" \
    "could not tell: sleep: pmset -g gave \`sleep 5 (imposed by a policy of the administrator, always)\`, which this script does not know" "VERDICT: could not tell (1 not checked or not read)")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                5 (sleep prevented by )')"
  case_is "a holder list with no name in it" 3 "$(lines "$(mux TMUX)" \
    "could not tell: sleep: pmset -g gave \`sleep 5 (sleep prevented by )\`, which this script does not know" "VERDICT: could not tell (1 not checked or not read)")"
  # pmset was seen to end a long list with no closing bracket and with its last name cut
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by caffeinate, caffeinate, powerd, caffeinat')"
  case_is "a holder list that pmset cut short" 0 "$(lines "$(mux TMUX)" \
    "ok: sleep: the timer is 1 minute(s), and sleep is held off now by caffeinate, powerd, in a list that pmset cut short" "$HELD_NOTE" "$LID" "$PASS")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by caffeinat')"
  case_is "a cut list with one name in it" 0 "$(lines "$(mux TMUX)" \
    "ok: sleep: the timer is 1 minute(s), and sleep is held off now by caffeinat, in a list that pmset cut short" "$HELD_NOTE" "$LID" "$PASS")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                5 (')"
  case_is "a bracket with nothing after it" 3 "$(lines "$(mux TMUX)" \
    "could not tell: sleep: pmset -g gave \`sleep 5 (\`, which this script does not know" "VERDICT: could not tell (1 not checked or not read)")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                soon')"
  case_is "no sleep line that can be read" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g printed no sleep line that this script can read" "VERDICT: could not tell (1 not checked or not read)")"
  run "$S/stub" TMUX=1 PMSET_OUT="$PM_HEAD"
  case_is "no sleep line at all, beside disksleep and Sleep On Power Button" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g printed no sleep line that this script can read" "VERDICT: could not tell (1 not checked or not read)")"
  run "$S/stub" TMUX=1 PMSET_OUT="$OFF" PMSET_ERR="pmset: a warning"
  case_is "what pmset writes to stderr is not passed on" 0 "$(lines "$(mux TMUX)" "$SLEEP_OFF" "$LID" "$PASS")"
  run "$S/stub" TMUX=1 PMSET_OUT="$OFF" PMSET_EXIT=1
  case_is "a pmset that fails, though it printed a timer that is off" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g exited 1" "VERDICT: could not tell (1 not checked or not read)")"
  run "$S/broken" TMUX=1
  case_is "a pmset that cannot be run" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g could not be run (No such file or directory)" "VERDICT: could not tell (1 not checked or not read)")"
  run "$S/empty" TMUX=1
  case_is "no pmset" 3 "$(lines "$(mux TMUX)" "$NO_PMSET" "VERDICT: could not tell (1 not checked or not read)")"

  # --- the two together: a line that it will stop outranks a line that it could not tell
  run "$S/empty" SSH_TTY=/dev/pts/0
  case_is "over ssh in no multiplexer, and no pmset" 1 "$(lines "$(ssh_stop SSH_TTY)" "$NO_PMSET" "VERDICT: will stop (1 seen, and 1 could not be told)")"
  run "$S/stub" SSH_TTY=/dev/pts/0 PMSET_OUT="$(pm ' sleep                3')"
  case_is "over ssh in no multiplexer, and a sleep timer" 1 "$(lines "$(ssh_stop SSH_TTY)" \
    "will stop: sleep: the machine sleeps after 3 idle minute(s), and nothing is holding sleep off now (pmset -g: sleep 3)" "$LID" "VERDICT: will stop (2 seen)")"

  # --- an argument is a usage error, and never a pass
  for arg in --help unpushed; do
    out="$(cd "$S/cwd" && env -i PATH="$S/stub" PMSET_OUT="$OFF" TMUX=1 "$py" "$SCRIPT" "$arg" 2>"$S/stderr")"; code=$?
    is "an argument ($arg, $label): exit" "$code" 3
    is "an argument ($arg, $label): stdout" "$out" "VERDICT: error (usage)"
    is "an argument ($arg, $label): stderr" "$(cat "$S/stderr")" "usage: away-check.py (it takes no argument; its header says what it reads)"
  done

  # --- this machine's own pmset, where it has one: its `sleep` line is still one the script reads
  real="$(PATH=/usr/bin:/bin command -v pmset || true)"
  if [[ -n "$real" ]]; then
    run "$(dirname "$real")" TMUX=1
    is "this machine's pmset -g is read ($label): no line that it could not tell" "$(grep -c '^could not tell: ' <<<"$out")" 0
    is "this machine's pmset -g is read ($label): a sleep line" "$(grep -c -E '^(ok|will stop): sleep: ' <<<"$out")" 1
  else
    echo "skipped: this machine has no pmset, so its own output was not read ($label)"
  fi
done

is "the script wrote nothing where it ran" "$(find "$S/cwd" -mindepth 1 | wc -l | tr -d ' ')" 0

if [[ "$fail" -eq 0 ]]; then echo "ALL PASS ($pass checks, under ${#pythons[@]} python(s))"; else echo "$fail FAILED, $pass passed"; exit 1; fi
