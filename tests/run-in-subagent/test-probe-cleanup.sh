#!/usr/bin/env bash
# test-probe-cleanup.sh: probe-handover-live.sh removes every session it
# started and no other, whether it finishes, fails to start one, or is stopped.
#
# Offline: `claude` and `python3` are stand-ins on PATH, so no session starts.
#
# Usage: tests/run-in-subagent/test-probe-cleanup.sh
# Exit:  0 all pass, 1 otherwise.

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
mkdir "$box/bin"
export CALLS="$box/calls" START_FAILS_AT="" RM_REFUSES="" READER="exit 0"
fails=0

cat > "$box/bin/claude" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  --bg)
    n=$(($(grep -c '^start' "$CALLS" 2>/dev/null) + 1))
    echo "start $n" >> "$CALLS"
    [ "$n" != "$START_FAILS_AT" ] || { echo 'Workspace not trusted.'; exit 1; }
    echo "backgrounded · aaaaaaa$n · name" ;;
  rm)
    echo "$*" >> "$CALLS"
    [ "$2" != "$RM_REFUSES" ] || { echo 'it has unpushed commits' >&2; exit 1; } ;;
  *) echo "$*" >> "$CALLS" ;;
esac
STUB
# shellcheck disable=SC2016  # the stand-in expands it
printf '#!/usr/bin/env bash\neval "$READER"\n' > "$box/bin/python3"
chmod +x "$box/bin/claude" "$box/bin/python3"

expect() { # expect <label> <wanted> <got>
  if [ "$2" = "$3" ]; then printf 'ok: %s\n' "$1"; else printf 'FAIL: %s\n  wanted: %s\n  got:    %s\n' "$1" "$2" "$3"; fails=$((fails + 1)); fi
}
probe() { : > "$CALLS"; PATH="$box/bin:$PATH" bash "$HERE/probe-handover-live.sh" "$@" > "$box/out" 2>&1; }
removed() { grep -E '^(stop|rm)' "$CALLS" | paste -sd ' ' -; }

probe land-pr validate
expect 'a finished run exits with the reader'"'"'s status' 0 $?
expect 'a finished run stops and removes both sessions' 'stop aaaaaaa1 rm aaaaaaa1 stop aaaaaaa2 rm aaaaaaa2' "$(removed)"

READER='exit 1' probe land-pr
expect 'a failed case is reported as one' 1 $?
expect 'a failed case still removes its session' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

START_FAILS_AT=2 probe land-pr validate
expect 'a session that does not start exits 3' 3 $?
expect 'the one that did start is removed' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

RM_REFUSES=aaaaaaa1 probe land-pr validate
expect 'a refused removal is printed' 'session aaaaaaa1 was not removed: it has unpushed commits' "$(cat "$box/out")"
expect 'and the next session is still removed' 'stop aaaaaaa1 rm aaaaaaa1 stop aaaaaaa2 rm aaaaaaa2' "$(removed)"

export READER='exec sleep 30'
: > "$CALLS"
PATH="$box/bin:$PATH" bash "$HERE/probe-handover-live.sh" land-pr > "$box/out" 2>&1 &
running=$!
for _ in $(seq 50); do grep -q '^start 1' "$CALLS" && break; sleep 0.1; done
sleep 0.5
kill -TERM "$running"
wait "$running"
expect 'a run that is stopped exits 143' 143 $?
expect 'a run that is stopped removes its session' 'stop aaaaaaa1 rm aaaaaaa1' "$(removed)"

if [ "$fails" -gt 0 ]; then
  printf '%d failed\n' "$fails"
  exit 1
fi
printf 'ALL PASS\n'
