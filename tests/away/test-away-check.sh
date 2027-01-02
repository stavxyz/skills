#!/usr/bin/env bash
# test-away-check.sh: tests skills/away/away-check.py.
#
# Usage: tests/away/test-away-check.sh
# Exit:  0 if every case passes, 1 otherwise.
#
# Each case runs the script with an environment that holds only what the case
# names, and with a PATH that holds only a stand-in `pmset` (or none). The
# stand-in prints what the case gives it and refuses any call but `pmset -g`.
# One case has a stand-in that answers after seven seconds, two more than the
# script waits, and takes the five seconds of that wait under each python. Two
# more have a stand-in that waits two seconds and one second. One case puts a
# `shutil` that fails before
# Python's own, which is how it sees the line for an error nobody foresaw.
# A case compares the whole of stdout, so a line that is added, dropped, or
# reworded fails here. The script is run under `python3` and, where there is
# one, under /usr/bin/python3 (3.9 on macOS).
#
# The last case is the one thing read from this machine: where it has a real
# pmset, that `pmset -g` still prints a `sleep` line the script can read. Run
# this file after an update of macOS.
#
# It reaches no network, starts no session, and writes only under a scratch
# folder it makes in the system temp folder and removes when it ends. The one
# process it starts that outlives a case is the `/bin/sleep 7` of the stand-in
# that answers late: the script stops the stand-in when its wait is over, and
# that `sleep` ends by itself two seconds later.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/skills/away/away-check.py"
S="$(mktemp -d "${TMPDIR:-/tmp}/away-check-test.XXXXXX")" || exit 1
trap 'rm -rf "$S"' EXIT
mkdir "$S/stub" "$S/broken" "$S/noformat" "$S/empty" "$S/cwd" "$S/fault"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n  want [%s]\n  got  [%s]\n' "$1" "$3" "$2"; fi; }
lines() { local IFS=$'\n'; echo "$*"; }

cat > "$S/stub/pmset" <<'EOF'
#!/bin/sh
# A stand-in for pmset: prints PMSET_OUT, and PMSET_ERR on stderr if there is one, and exits PMSET_EXIT, for `pmset -g` alone.
# With PMSET_WAIT it waits that many seconds before it answers, and with PMSET_KILL it is ended by a signal after it
# has printed.
if [ "$#" -ne 1 ] || [ "$1" != "-g" ]; then echo "stand-in pmset: unexpected call: $*" >&2; exit 64; fi
if [ -n "${PMSET_WAIT:-}" ]; then /bin/sleep "$PMSET_WAIT"; fi
printf '%s\n' "$PMSET_OUT"
if [ -n "${PMSET_KILL:-}" ]; then kill -KILL "$$"; fi
if [ -n "${PMSET_ERR:-}" ]; then echo "$PMSET_ERR" >&2; fi
exit "${PMSET_EXIT:-0}"
EOF
printf '#!/nonexistent/interpreter\n' > "$S/broken/pmset"
printf '\001\002 no program\n' > "$S/noformat/pmset"   # a file the system will not run: it names no interpreter
chmod +x "$S/stub/pmset" "$S/broken/pmset" "$S/noformat/pmset"
printf 'def which(name):\n    raise RuntimeError("a fault made for this test")\n' > "$S/fault/shutil.py"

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
LOCAL="ok: session: the environment names no ssh connection and no terminal multiplexer"
LOCAL_NOTE="note: a session in a local terminal lasts as long as that terminal stays open, and \`su -\` can have dropped the variables that name an ssh connection"
SUDO_LINE="could not tell: session: sudo started this shell (SUDO_USER is set), and sudo can drop the variables that name an ssh connection or a terminal multiplexer"
SLEEP_OFF="ok: sleep: the system sleep timer is off (pmset -g: sleep 0)"
LID="note: a laptop's lid and its power source are not checked: a closed lid has been seen to put a laptop to sleep, and \`pmset -g\` gives the settings in use now, which can differ on battery"
HOLD_NOTE="note: a hold on sleep ends when its process lets go of it, ends, or reaches a time limit, and \`pmset -g assertions\` lists each hold"
POWERD_NOTE="note: powerd was seen on one machine to hold sleep off only while the display is on"
POWERD_ALONE="will stop: sleep: the timer is 15 minute(s), and only powerd holds sleep off now, which was seen on one machine to do so only while the display is on"
UNTOLD="VERDICT: could not tell (1 not checked or not read)"
NO_PMSET="could not tell: sleep: not checked, since there is no pmset on PATH (only macOS is read)"
PASS="VERDICT: nothing seen that stops this session"
mux() { echo "ok: session: inside a terminal multiplexer ($1 is set)"; }
ssh_stop() { echo "will stop: session: it came in over ssh ($1 is set) and is in no terminal multiplexer, so it ends when the ssh connection does"; }
# held MINUTES NAMES [cut]: the line for a timer that something holds off.
held() { echo "could not tell: sleep: the timer is $1 minute(s), and sleep is held off now by $2${3:+, in a list that pmset cut short}: pmset -g does not say for how long"; }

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
  run "$S/stub" PMSET_OUT="$OFF" CLAUDE_JOB_DIR=/jobs/1 TMUX=/tmp/tmux-501/default,1,0
  case_is "a background session inside a multiplexer is named as a background session" 0 "$(lines "$BG" "$SLEEP_OFF" "$LID" "$PASS")"
  run "$S/stub" PMSET_OUT="$OFF" CLAUDE_JOB_DIR= TMUX=/tmp/tmux-501/default,1,0
  case_is "an empty CLAUDE_JOB_DIR is not a background session" 0 "$(lines "$(mux TMUX)" "$SLEEP_OFF" "$LID" "$PASS")"
  for name in SSH_CONNECTION SSH_TTY; do
    run "$S/stub" PMSET_OUT="$OFF" "$name=x"
    case_is "over ssh, in no multiplexer ($name)" 1 "$(lines "$(ssh_stop "$name")" "$SLEEP_OFF" "$LID" "VERDICT: will stop (1 seen)")"
  done
  run "$S/stub" PMSET_OUT="$OFF" SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22" SSH_TTY=/dev/ttys001
  case_is "over ssh, with both variables set as a login sets them" 1 "$(lines "$(ssh_stop SSH_CONNECTION)" "$SLEEP_OFF" "$LID" "VERDICT: will stop (1 seen)")"
  run "$S/stub" PMSET_OUT="$OFF" TMUX= STY= ZELLIJ= SSH_TTY=/dev/ttys001
  case_is "an empty multiplexer variable is not a multiplexer" 1 "$(lines "$(ssh_stop SSH_TTY)" "$SLEEP_OFF" "$LID" "VERDICT: will stop (1 seen)")"
  run "$S/stub" PMSET_OUT="$OFF" SSH_CONNECTION= SSH_TTY=
  case_is "a local terminal" 0 "$(lines "$LOCAL" "$LOCAL_NOTE" "$SLEEP_OFF" "$LID" "$PASS")"
  # su -l keeps these five and no other (su(1)), so a session over ssh looks like this one under it
  run "$S/stub" PMSET_OUT="$OFF" HOME=/Users/someone SHELL=/bin/zsh TERM=xterm USER=someone
  case_is "the environment that su -l leaves" 0 "$(lines "$LOCAL" "$LOCAL_NOTE" "$SLEEP_OFF" "$LID" "$PASS")"
  # sudo keeps a few variables and sets SUDO_USER (sudoers(5) and sudo(8)), so a session over ssh looks like this one under it
  run "$S/stub" PMSET_OUT="$OFF" SUDO_USER=someone SUDO_UID=501 SUDO_GID=20 SUDO_COMMAND=/bin/zsh HOME=/var/root SHELL=/bin/sh TERM=xterm USER=root LOGNAME=root MAIL=/var/mail/root
  case_is "the environment that sudo -i leaves" 3 "$(lines "$SUDO_LINE" "$SLEEP_OFF" "$LID" "$UNTOLD")"
  run "$S/stub" PMSET_OUT="$OFF" SUDO_USER=someone TMUX=/tmp/tmux-0/default,1,0
  case_is "under sudo, inside a multiplexer" 0 "$(lines "$(mux TMUX)" "$SLEEP_OFF" "$LID" "$PASS")"
  run "$S/stub" PMSET_OUT="$OFF" SUDO_USER=someone SSH_TTY=/dev/ttys001
  case_is "under sudo, with an ssh variable kept" 1 "$(lines "$(ssh_stop SSH_TTY)" "$SLEEP_OFF" "$LID" "VERDICT: will stop (1 seen)")"
  run "$S/stub" PMSET_OUT="$OFF" SUDO_USER=
  case_is "an empty SUDO_USER is not sudo" 0 "$(lines "$LOCAL" "$LOCAL_NOTE" "$SLEEP_OFF" "$LID" "$PASS")"
  run "$S/stub" PMSET_OUT="$OFF" CLAUDE_JOB_DIR=/jobs/1 SUDO_USER=someone
  case_is "a background session under sudo is named as a background session" 0 "$(lines "$BG" "$SLEEP_OFF" "$LID" "$PASS")"
  run "$S/stub" PMSET_OUT="$OFF" ZELLIJ=0 STY=1234.pts-0.host TMUX=/tmp/tmux-501/default,1,0
  case_is "three multiplexer variables: TMUX is the one named" 0 "$(lines "$(mux TMUX)" "$SLEEP_OFF" "$LID" "$PASS")"
  run "$S/stub" PMSET_OUT="$OFF" ZELLIJ=0 STY=1234.pts-0.host
  case_is "STY and ZELLIJ: STY is the one named" 0 "$(lines "$(mux STY)" "$SLEEP_OFF" "$LID" "$PASS")"

  # --- sleep (inside tmux in each, so that only the sleep lines vary)
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by caffeinate, caffeinate, powerd, caffeinate, coreaudiod)')"
  case_is "sleep held off, by powerd among others" 3 "$(lines "$(mux TMUX)" "$(held 1 "caffeinate, coreaudiod")" "$HOLD_NOTE" "$POWERD_NOTE" "$LID" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by caffeinate)')"
  case_is "sleep held off, and not by powerd" 3 "$(lines "$(mux TMUX)" "$(held 1 caffeinate)" "$HOLD_NOTE" "$LID" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by caffeinate)  ')"
  case_is "spaces after the closing bracket" 3 "$(lines "$(mux TMUX)" "$(held 1 caffeinate)" "$HOLD_NOTE" "$LID" "$UNTOLD")"
  for list in powerd "powerd, powerd"; do
    run "$S/stub" TMUX=1 PMSET_OUT="$(pm " sleep                15 (sleep prevented by $list)")"
    case_is "sleep held off by powerd alone ($list)" 1 "$(lines "$(mux TMUX)" "$POWERD_ALONE" "$LID" "VERDICT: will stop (1 seen)")"
  done
  # the display's own timer decides how long powerd holds sleep off: with that timer off, nobody can tell
  run "$S/stub" TMUX=1 PMSET_OUT="$PM_HEAD"$'\n sleep                15 (sleep prevented by powerd)\n displaysleep         0'
  case_is "sleep held off by powerd alone, with the display's timer off" 3 "$(lines "$(mux TMUX)" \
    "could not tell: sleep: the timer is 15 minute(s), only powerd holds sleep off now, and the display's own timer is off (pmset -g: displaysleep 0), so this script cannot tell when the display goes off and that hold ends" "$POWERD_NOTE" "$LID" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$PM_HEAD"$'\n sleep                15 (sleep prevented by powerd)'
  case_is "sleep held off by powerd alone, with no line for the display's timer" 1 "$(lines "$(mux TMUX)" "$POWERD_ALONE" "$LID" "VERDICT: will stop (1 seen)")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by powerdx)')"
  case_is "a holder whose name only begins with powerd" 3 "$(lines "$(mux TMUX)" "$(held 1 powerdx)" "$HOLD_NOTE" "$LID" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by powerd, caffeinat')"
  case_is "powerd and a name that pmset cut" 3 "$(lines "$(mux TMUX)" "$(held 1 powerd cut)" "$HOLD_NOTE" "$POWERD_NOTE" "$LID" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm $'\tsleep\t10')"
  case_is "the sleep line written with tabs" 1 "$(lines "$(mux TMUX)" \
    "will stop: sleep: the machine sleeps after 10 idle minute(s), and nothing is holding sleep off now (pmset -g: sleep 10)" "$LID" "VERDICT: will stop (1 seen)")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                180')"
  case_is "a timer of three digits" 1 "$(lines "$(mux TMUX)" \
    "will stop: sleep: the machine sleeps after 180 idle minute(s), and nothing is holding sleep off now (pmset -g: sleep 180)" "$LID" "VERDICT: will stop (1 seen)")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                10')"
  case_is "a sleep timer and nothing holding it off, while the display's sleep is held off" 1 "$(lines "$(mux TMUX)" \
    "will stop: sleep: the machine sleeps after 10 idle minute(s), and nothing is holding sleep off now (pmset -g: sleep 10)" "$LID" "VERDICT: will stop (1 seen)")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                0 (sleep prevented by caffeinate)')"
  case_is "a timer that is off, with a holder named" 0 "$(lines "$(mux TMUX)" "$SLEEP_OFF" "$LID" "$PASS")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                5 (imposed by a policy of the administrator, always)')"
  case_is "words after the timer that the script does not know" 3 "$(lines "$(mux TMUX)" \
    "could not tell: sleep: pmset -g gave \`sleep 5 (imposed by a policy of the administrator, always)\`, which this script does not know" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                5 (sleep prevented by )')"
  case_is "a holder list with no name in it" 3 "$(lines "$(mux TMUX)" \
    "could not tell: sleep: pmset -g gave \`sleep 5 (sleep prevented by )\`, which this script does not know" "$UNTOLD")"
  # pmset was seen to end a long list with no closing bracket and with its last name cut
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by caffeinate, caffeinate, powerd, caffeinat')"
  case_is "a holder list that pmset cut short" 3 "$(lines "$(mux TMUX)" "$(held 1 caffeinate cut)" "$HOLD_NOTE" "$POWERD_NOTE" "$LID" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by caffeinate, coreaudiod, caffeinate')"
  case_is "a cut list whose last name is also a whole name earlier in it" 3 "$(lines "$(mux TMUX)" "$(held 1 "caffeinate, coreaudiod" cut)" "$HOLD_NOTE" "$LID" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by caffeinat')"
  case_is "a cut list with one name in it" 3 "$(lines "$(mux TMUX)" "$(held 1 caffeinat cut)" "$HOLD_NOTE" "$LID" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                1 (sleep prevented by caffeinate, powerd')"
  case_is "a cut list whose last name reads powerd" 3 "$(lines "$(mux TMUX)" "$(held 1 caffeinate cut)" "$HOLD_NOTE" "$LID" "$UNTOLD")"
  # bytes that are no UTF-8 are read as U+FFFD, and a name the terminal's encoding lacks is printed with backslashes
  run "$S/stub" TMUX=1 PYTHONUTF8=1 PMSET_OUT="$(pm $' sleep                1 (sleep prevented by caf\xffinate)')"
  case_is "a name with a byte that is no UTF-8" 3 "$(lines "$(mux TMUX)" "$(held 1 $'caf\xef\xbf\xbdinate')" "$HOLD_NOTE" "$LID" "$UNTOLD")"
  run "$S/stub" TMUX=1 PYTHONUTF8=1 PYTHONIOENCODING=ascii PMSET_OUT="$(pm $' sleep                1 (sleep prevented by caf\xc3\xa9)')"
  case_is "a name that the output's encoding lacks" 3 "$(lines "$(mux TMUX)" "$(held 1 'caf\xe9')" "$HOLD_NOTE" "$LID" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                5 (')"
  case_is "a bracket with nothing after it" 3 "$(lines "$(mux TMUX)" \
    "could not tell: sleep: pmset -g gave \`sleep 5 (\`, which this script does not know" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm ' sleep                soon')"
  case_is "no sleep line that can be read" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g printed no sleep line that this script can read" "$UNTOLD")"
  for timer in "0 minutes" "0.5"; do
    run "$S/stub" TMUX=1 PMSET_OUT="$(pm " sleep                $timer")"
    case_is "a sleep line with more after the timer than a bracket ($timer)" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g printed no sleep line that this script can read" "$UNTOLD")"
  done
  # read as UTF-8, the bytes below are the digits one and zero of another script: only 0 to 9 are read
  run "$S/stub" TMUX=1 PYTHONUTF8=1 PMSET_OUT="$(pm $' sleep                \xd9\xa1\xd9\xa0')"
  case_is "a timer in digits that are not 0 to 9" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g printed no sleep line that this script can read" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$PM_HEAD"
  case_is "no sleep line at all, beside disksleep and Sleep On Power Button" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g printed no sleep line that this script can read" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$(pm $' sleep                0\n sleep                10')"
  case_is "two sleep lines" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g printed 2 sleep lines, and this script reads one" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$OFF" PMSET_ERR="pmset: a warning"
  case_is "what pmset writes to stderr is not passed on" 0 "$(lines "$(mux TMUX)" "$SLEEP_OFF" "$LID" "$PASS")"
  run "$S/stub" TMUX=1 PMSET_OUT="$OFF" PMSET_EXIT=1
  case_is "a pmset that fails, though it printed a timer that is off" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g exited 1" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$OFF" PMSET_KILL=1
  case_is "a pmset that a signal ends, though it printed a timer that is off" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g exited -9" "$UNTOLD")"
  run "$S/stub" TMUX=1 PMSET_OUT="$OFF" PMSET_WAIT=2
  case_is "a pmset that takes two seconds is waited for" 0 "$(lines "$(mux TMUX)" "$SLEEP_OFF" "$LID" "$PASS")"
  run "$S/stub" TMUX=1 PMSET_OUT="$OFF" PMSET_WAIT=7
  case_is "a pmset that answers after seven seconds is not waited for" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g gave no answer in 5 seconds" "$UNTOLD")"
  run "$S/noformat" TMUX=1
  case_is "a pmset that the system will not run" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g could not be run (Exec format error)" "$UNTOLD")"
  run "$S/broken" TMUX=1
  case_is "a pmset that cannot be run" 3 "$(lines "$(mux TMUX)" "could not tell: sleep: pmset -g could not be run (No such file or directory)" "$UNTOLD")"
  run "$S/empty" TMUX=1
  case_is "no pmset" 3 "$(lines "$(mux TMUX)" "$NO_PMSET" "$UNTOLD")"

  # --- the two together: a line that it will stop outranks a line that it could not tell
  run "$S/empty" SSH_TTY=/dev/pts/0
  case_is "over ssh in no multiplexer, and no pmset" 1 "$(lines "$(ssh_stop SSH_TTY)" "$NO_PMSET" "VERDICT: will stop (1 seen, and 1 could not be told)")"
  run "$S/empty" SUDO_USER=someone
  case_is "under sudo, and no pmset" 3 "$(lines "$SUDO_LINE" "$NO_PMSET" "VERDICT: could not tell (2 not checked or not read)")"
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

  # --- an error of the script's own is exit 3, and never the 1 that Python gives an error nobody caught
  (cd "$S/cwd" && env -i PATH="$S/stub" PMSET_OUT="$OFF" TMUX=1 "$py" "$SCRIPT" >&- 2>"$S/stderr"); code=$?
  is "stdout is closed ($label): exit" "$code" 3
  is "stdout is closed ($label): stderr" "$(cat "$S/stderr")" "away-check.py: error: OSError: stdout is closed, so nothing can be printed"
  run "$S/stub" TMUX=1 PMSET_OUT="$OFF" PYTHONPATH="$S/fault" PYTHONDONTWRITEBYTECODE=1
  is "an error that nobody foresaw ($label): exit" "$code" 3
  is "an error that nobody foresaw ($label): stdout" "$out" "VERDICT: error (the script met an error of its own, which stderr names)"
  is "an error that nobody foresaw ($label): stderr" "$(cat "$S/stderr")" "away-check.py: error: RuntimeError: a fault made for this test"
  # the stand-in waits a second, so the reader has gone by the time the script prints
  (cd "$S/cwd" && env -i PATH="$S/stub" PMSET_OUT="$OFF" PMSET_WAIT=1 TMUX=1 "$py" "$SCRIPT" 2>"$S/stderr" | true; exit "${PIPESTATUS[0]}"); code=$?
  is "the reader of stdout has gone ($label): exit" "$code" 3
  is "the reader of stdout has gone ($label): stderr" "$(cat "$S/stderr")" "away-check.py: error: BrokenPipeError: [Errno 32] Broken pipe"

  # --- this machine's own pmset, where it has one: its `sleep` line is still one the script reads
  real="$(PATH=/usr/bin:/bin command -v pmset || true)"
  if [[ -n "$real" ]]; then
    run "$(dirname "$real")" TMUX=1
    is "this machine's pmset -g is read ($label): no line that says it was not read" "$(grep -c -E '^could not tell: sleep: (not checked|pmset -g )' <<<"$out")" 0
    is "this machine's pmset -g is read ($label): a sleep line" "$(grep -c -E '^(ok: sleep: the system sleep timer is off|will stop: sleep: the (machine sleeps|timer is) |could not tell: sleep: the timer is [0-9]+ minute\(s\), (and sleep is held off now by |only powerd holds sleep off now))' <<<"$out")" 1
  else
    echo "skipped: this machine has no pmset, so its own output was not read ($label)"
  fi
done

is "the script wrote nothing where it ran" "$(find "$S/cwd" -mindepth 1 | wc -l | tr -d ' ')" 0

if [[ "$fail" -eq 0 ]]; then echo "ALL PASS ($pass checks, under ${#pythons[@]} python(s))"; else echo "$fail FAILED, $pass passed"; exit 1; fi
