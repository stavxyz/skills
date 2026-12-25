#!/usr/bin/env bash
# test-probe-cleanup.sh: probe-handover-live.sh starts the sessions it says it
# starts, and removes every one of them and no other, whether it finishes,
# fails to start one, or is stopped at any point.
#
# Offline: `claude` and `python3` are stand-ins on PATH, so no session starts.
#
# Usage: tests/run-in-subagent/test-probe-cleanup.sh
# Exit:  0 all pass, 1 otherwise.

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# Without the box the stand-ins below would not exist, and the probe would
# start real sessions.
box=$(mktemp -d) || exit 1
trap 'rm -rf "$box"' EXIT
mkdir "$box/bin" || exit 1
export CALLS="$box/calls" START_FAILS_AT="" START_UNREADABLE_AT="" START_KILLED_AT="" START_TAKES="" START_DIES="" RM_REFUSES="" RM_TAKES="" READER="exit 0"
fails=0

cat > "$box/bin/claude" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  --bg)
    n=$(($(grep -c '^start' "$CALLS" 2>/dev/null) + 1))
    echo "start $n" >> "$CALLS"
    echo "args $*" >> "$CALLS"
    # exec, so that a signal sent to the group ends this stand-in as it would end claude.
    [ -z "$START_TAKES" ] || { [ -z "$START_DIES" ] || exec sleep "$START_TAKES"; sleep "$START_TAKES"; }
    [ "$n" != "$START_FAILS_AT" ] || { echo 'Workspace not trusted.'; exit 1; }
    [ "$n" != "$START_KILLED_AT" ] || kill -KILL $$
    [ "$n" != "$START_UNREADABLE_AT" ] || { echo "Started background session aaaaaaa$n"; exit 0; }
    echo "backgrounded · aaaaaaa$n · name" ;;
  rm)
    echo "$*" >> "$CALLS"
    [ -z "$RM_TAKES" ] || sleep "$RM_TAKES"
    [ "$2" != "$RM_REFUSES" ] || { echo 'it has unpushed commits' >&2; exit 1; } ;;
  *) echo "$*" >> "$CALLS" ;;
esac
STUB
# shellcheck disable=SC2016  # the stand-in expands it
printf '#!/usr/bin/env bash\neval "$READER"\n' > "$box/bin/python3"
chmod +x "$box/bin/claude" "$box/bin/python3" || exit 1
[ "$(PATH="$box/bin:$PATH" command -v claude)" = "$box/bin/claude" ] || { echo 'the stand-in for claude is not first on PATH' >&2; exit 1; }

expect() { # expect <label> <wanted> <got>
  if [ "$2" = "$3" ]; then printf 'ok: %s\n' "$1"; else printf 'FAIL: %s\n  wanted: %s\n  got:    %s\n' "$1" "$2" "$3"; fails=$((fails + 1)); fi
}
expect_in() { # expect_in <label> <wanted text> <got>
  case "$3" in *"$2"*) printf 'ok: %s\n' "$1" ;; *) printf 'FAIL: %s\n  wanted in: %s\n  got:       %s\n' "$1" "$2" "$3"; fails=$((fails + 1)) ;; esac
}
probe() { : > "$CALLS"; PATH="$box/bin:$PATH" bash "$HERE/probe-handover-live.sh" "$@" > "$box/out" 2>&1; }
removed() { grep -E '^(stop|rm)' "$CALLS" | paste -sd ' ' -; }
starts() { grep -c '^start' "$CALLS"; }
seen() { # seen <pattern>: wait up to five seconds for a line in the call log
  local _
  for _ in $(seq 50); do grep -q -- "$1" "$CALLS" && return 0; sleep 0.1; done
  return 1
}

probe --model opus land-pr validate
expect 'a finished run exits with the reader'"'"'s status' 0 $?
expect 'a finished run stops and removes both sessions' 'stop aaaaaaa1 rm aaaaaaa1 stop aaaaaaa2 rm aaaaaaa2' "$(removed)"
expect 'each session is started in the background, named for its case, on the given model, with this checkout and the fixture as plugins, through /subtask' \
  "args --bg --name handover-probe-land-pr --model opus --plugin-dir $ROOT --plugin-dir $HERE/probe-plugin /subtask /stavxyz:land-pr 999999999 --repo stavxyz/skills" \
  "$(grep '^args' "$CALLS" | head -1)"
expect_in 'the second case gets its own directive' '/subtask /stavxyz:validate /nonexistent/handover-probe.md' "$(grep '^args' "$CALLS" | tail -1)"

READER='exit 1' probe land-pr
expect 'a failed case is reported as one' 1 $?
expect 'a failed case still removes its session' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

START_FAILS_AT=2 probe land-pr validate
expect 'a session that does not start exits 3' 3 $?
expect 'the one that did start is removed' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

START_UNREADABLE_AT=2 probe land-pr validate
expect 'a start line this script cannot read exits 3' 3 $?
expect_in 'and says that the session may be running' 'a session named handover-probe-validate may be running' "$(cat "$box/out")"
expect 'and the one whose id is known is removed' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

START_KILLED_AT=2 probe land-pr validate
expect 'a start that was killed, with no signal to this script, exits 3' 3 $?
expect_in 'and says that the session may be running' 'a session named handover-probe-validate may be running' "$(cat "$box/out")"
expect 'and the one whose id is known is removed' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

START_FAILS_AT=1 probe land-pr
expect_in 'a start that was refused says so too, since the session may have been made first' 'a session named handover-probe-land-pr may be running' "$(cat "$box/out")"

probe land-pr validate land-pr
expect 'a case named twice exits 3' 3 $?
expect 'and starts nothing' 0 "$(starts)"

probe --plugin "$box/no-such-plugin" land-pr
expect 'a plugin folder that is not one exits 3' 3 $?
expect 'and starts nothing' 0 "$(starts)"

RM_REFUSES=aaaaaaa1 probe land-pr validate
expect 'a refused removal is printed' 'session aaaaaaa1 was not removed: it has unpushed commits' "$(cat "$box/out")"
expect 'and the next session is still removed' 'stop aaaaaaa1 rm aaaaaaa1 stop aaaaaaa2 rm aaaaaaa2' "$(removed)"

# shellcheck disable=SC2016  # the stand-in expands it
export READER='echo $$ > "$CALLS.reader"; exec sleep 30'
: > "$CALLS"
PATH="$box/bin:$PATH" bash "$HERE/probe-handover-live.sh" land-pr > "$box/out" 2>&1 &
running=$!
for _ in $(seq 50); do [ -s "$CALLS.reader" ] && break; sleep 0.1; done
kill -TERM "$running"
wait "$running"
expect 'a run that is stopped exits 143' 143 $?
expect 'a run that is stopped removes its session' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"
sleep 0.2
[ -s "$CALLS.reader" ] && ! kill -0 "$(cat "$CALLS.reader")" 2>/dev/null
expect 'a run that is stopped stops the reader it started' 0 $?

# A shell without job control starts a background command with INT ignored,
# and bash cannot trap a signal it inherited as ignored. perl restores it.
: > "$CALLS"
rm -f "$CALLS.reader"
PATH="$box/bin:$PATH" perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash "$HERE/probe-handover-live.sh" land-pr > "$box/out" 2>&1 &
running=$!
for _ in $(seq 50); do [ -s "$CALLS.reader" ] && break; sleep 0.1; done
kill -INT "$running"
wait "$running"
expect 'a run that is interrupted exits 130' 130 $?
expect 'a run that is interrupted removes its session' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

# The session exists before the probe has read its id.
export READER='exit 0'
: > "$CALLS"
START_TAKES=1 PATH="$box/bin:$PATH" bash "$HERE/probe-handover-live.sh" land-pr validate > "$box/out" 2>&1 &
running=$!
seen '^start 1'
kill -TERM "$running"
wait "$running"
expect 'a run stopped while a session is starting exits 143' 143 $?
expect 'and removes that session, and starts no other' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

: > "$CALLS"
START_TAKES=1 PATH="$box/bin:$PATH" perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash "$HERE/probe-handover-live.sh" land-pr validate > "$box/out" 2>&1 &
running=$!
seen '^start 1'
kill -INT "$running"
wait "$running"
expect 'a run interrupted while a session is starting exits 130' 130 $?
expect 'and removes that session, and starts no other' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

: > "$CALLS"
START_TAKES=1 PATH="$box/bin:$PATH" bash "$HERE/probe-handover-live.sh" land-pr validate > "$box/out" 2>&1 &
running=$!
seen '^start 1'
kill -HUP "$running"
wait "$running"
expect 'a run hung up on while a session is starting exits 129' 129 $?
expect 'and removes that session, and starts no other' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

# A Ctrl-C at a terminal goes to the whole process group, so `claude --bg`
# dies with it and prints no id. perl gives the probe a group of its own.
: > "$CALLS"
START_TAKES=5 START_DIES=1 PATH="$box/bin:$PATH" perl -e 'setpgrp(0, 0); $SIG{INT} = "DEFAULT"; exec @ARGV' bash "$HERE/probe-handover-live.sh" land-pr validate > "$box/out" 2>&1 &
running=$!
seen '^start 1'
sleep 0.3
kill -INT -- "-$running"
wait "$running"
expect 'a Ctrl-C that also ends the session being started exits 130' 130 $?
expect_in 'and says that the session may be running' 'a session named handover-probe-land-pr may be running' "$(cat "$box/out")"
expect 'and starts no other' 1 "$(starts)"

: > "$CALLS"
RM_TAKES=1 PATH="$box/bin:$PATH" bash "$HERE/probe-handover-live.sh" land-pr validate > "$box/out" 2>&1 &
running=$!
seen '^rm aaaaaaa1'
kill -TERM "$running"
wait "$running"
expect 'a signal during the removal leaves the exit status the reader'"'"'s' 0 $?
expect 'a signal during the removal does not end it early' 'stop aaaaaaa1 rm aaaaaaa1 stop aaaaaaa2 rm aaaaaaa2' "$(removed)"

if [ "$fails" -gt 0 ]; then
  printf '%d failed\n' "$fails"
  exit 1
fi
printf 'ALL PASS\n'
