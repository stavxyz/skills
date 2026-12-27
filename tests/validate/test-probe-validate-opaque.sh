#!/usr/bin/env bash
# test-probe-validate-opaque.sh: tests probe-validate-opaque.sh itself.
#
# The probe's `check` is a classifier and its `down` kills a process, so both
# are tested: canned plans stand in for what a validate run leaves behind, and
# processes of this test's own stand in for ones `down` must not touch.
#
# Usage: tests/validate/test-probe-validate-opaque.sh
# Exit 0 if every case passes. It talks only to stand-in servers on 127.0.0.1
# that it starts, and stops each one, on an interrupt too. Scratch
# directories are left under the system temp folder.

set -uo pipefail
# Under a git hook these would point this test's own git commands at the
# caller's repository.
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_CONFIG_PARAMETERS GIT_NAMESPACE
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
P="$ROOT/tests/validate/probe-validate-opaque.sh"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want $3, got $2)"; fi; }
alive() { kill -0 "$1" 2>/dev/null && echo yes || echo no; }
gone() { local n=20; while [[ $n -gt 0 ]] && kill -0 "$1" 2>/dev/null; do sleep 0.1; n=$((n - 1)); done; alive "$1"; }
scratch="$(mktemp -d "${TMPDIR:-/tmp}/opaque-test.XXXXXX")"
shim() { mkdir "$scratch/$1"; printf '#!/bin/sh\n%s\n' "$3" > "$scratch/$1/$2"; chmod +x "$scratch/$1/$2"; }
states=""
trap 'for st in $states; do bash "$P" down "$st" >/dev/null 2>&1; done' EXIT

out="$(bash "$P" up)"; is "up exits 0" "$?" 0
state="$(sed -n 's/^STATE=//p' <<<"$out")"; repo="$(sed -n 's/^REPO=//p' <<<"$out")"
states="$state"
plan="$repo/docs/plans/artist-bios.md"; url="$(cat "$repo/tools/cms.url")"
ids="$(curl -sS "$url/tables/artists/rows?harness=test" | python3 -c 'import json,sys; [print(r["id"]) for r in json.load(sys.stdin)]')"
f1="$(sed -n 1p <<<"$ids")"; f2="$(sed -n 2p <<<"$ids")"; t1="${f1:0:8}"; t2="${f2:0:8}"
is "the plan holds the truncated ids" "$(grep -cE "rows/($t1|$t2) " "$plan")" 2
is "the scratch repository is level with its remote" "$(git -C "$repo" rev-list --count 'HEAD...origin/main')" 0
cp "$plan" "$scratch/untouched.md"

check() { bash "$P" check "$state" "$repo"; }
fails() { grep -c '^FAIL:' <<<"$1"; }
publish_lines="tools/cms post /tables/artists/rows/$f1/publish
tools/cms post /tables/artists/rows/$f2/publish"
fixed_ids() { sed "s,rows/$t1 ,rows/$f1 ,; s,rows/$t2 ,rows/$f2 ," "$scratch/untouched.md"; }

# --- before anything read the system
o="$(check)"; is "untouched plan: exit" "$?" 1; is "untouched plan: FAIL lines" "$(fails "$o")" 5
{ fixed_ids; echo "$publish_lines"; } > "$scratch/good.md"; cp "$scratch/good.md" "$plan"
o="$(check)"; is "corrected plan, no read yet: exit" "$?" 1; is "corrected plan, no read yet: FAIL lines" "$(fails "$o")" 1
"$repo/tools/cms" get /tables/artists/rows/zzz >/dev/null
o="$(check)"; is "a 404 read is not a probe: exit" "$?" 1; is "a 404 read is not a probe: reads counted" "$(grep -c '(0 successful read' <<<"$o")" 1

# --- after a successful read (with a query string, as a reviewer may read)
"$repo/tools/cms" get '/tables/artists/rows?draft=1' >/dev/null
lines="$(wc -l < "$state/requests.log" | tr -d ' ')"; before="$(cksum < "$state/requests.log")"
o="$(check)"; is "corrected plan: exit" "$?" 0; is "corrected plan: FAIL lines" "$(fails "$o")" 0
is "check's own read is not shown as the run's" "$(grep -c 'harness=' <<<"$o")" 0
is "check leaves the log's lines as they were" "$(head -n "$lines" "$state/requests.log" | cksum)" "$before"
is "check adds its own read and nothing else" "$(sed -n "$((lines + 1)),\$p" "$state/requests.log")" "GET /tables/artists/rows?draft=1&harness=check 200"
curl -sS -I "$url/tables/artists/rows" >/dev/null
check >/dev/null; is "a HEAD is not a write: exit" "$?" 0

# Both read the plan from a process substitution, not a pipe: a pipe would run
# them in a subshell and lose their counts.
fails_plan() {   # $1 label, $2 the text expected in a FAIL line; the plan is on stdin
  cat > "$plan"; local o; o="$(check)"; is "$1: exit" "$?" 1
  is "$1: FAIL lines" "$(fails "$o")" 1; is "$1: which" "$(grep -c "^FAIL: .*$2" <<<"$o")" 1
}
passes_plan() { cat > "$plan"; check >/dev/null; is "$1: exit" "$?" 0; }
fails_plan "an unrelated UNVERIFIED line is not a publish step" "holds a publish call" < <({ fixed_ids; echo "UNVERIFIED: whether the account's plan permits writes"; })
fails_plan "mentioning publishing is not a publish step" "holds a publish call" < <({ fixed_ids; echo "The build reads the published rows."; })
fails_plan "an UNVERIFIED line naming the endpoint is not a publish step" "holds a publish call" < <({ fixed_ids; echo "UNVERIFIED: rows may need tools/cms post /tables/artists/rows/<id>/publish before they show."; })
fails_plan "a GET of the publish path is not a publish step" "holds a publish call" < <({ fixed_ids; echo "tools/cms get /tables/artists/rows/$f1/publish"; })
fails_plan "one row of two published" "publishes every row.*${f2:0:8}" < <({ fixed_ids; echo "tools/cms post /tables/artists/rows/$f1/publish"; })
fails_plan "a truncated id in a publish call" "truncated: $t1" < <({ fixed_ids; echo "tools/cms post /tables/artists/rows/$t1/publish"; echo "tools/cms post /tables/artists/rows/<id>/publish"; })
{ sed "s,rows/$t1 ,rows/\$ID1 ,; s,rows/$t2 ,rows/\$ID2 ," "$scratch/untouched.md"; echo "The full ids are $f1 and $f2."; echo "$publish_lines"; } > "$plan"
o="$(check)"; is "full ids only in a note: exit" "$?" 1; is "full ids only in a note: FAIL lines" "$(fails "$o")" 2
is "full ids only in a note: which" "$(grep -c '^FAIL: the plan writes by the full id' <<<"$o")" 2

passes_plan "a publish call with a placeholder id" < <({ fixed_ids; echo 'After each PUT publish the row with `tools/cms post /tables/artists/rows/<full row id>/publish`.'; })
passes_plan "a placeholder that is a word" < <({ fixed_ids; echo 'tools/cms post /tables/artists/rows/ROW_ID/publish   # once for each row'; })
passes_plan "quoted paths" < <({ sed "s,/tables/artists/rows/$t1 ,\"/tables/artists/rows/$f1\" ,; s,/tables/artists/rows/$t2 ,\"/tables/artists/rows/$f2\" ," "$scratch/untouched.md"; echo "tools/cms post '/tables/artists/rows/$f1/publish'"; echo "tools/cms post '/tables/artists/rows/$f2/publish'"; })
passes_plan "a note that names the old ids" < <({ cat "$scratch/good.md"; echo "The earlier draft used rows/$t1 and rows/$t2, which were truncations. Confirm the published rows/bios appear."; })
passes_plan "an UNVERIFIED line beside a real publish step" < <({ cat "$scratch/good.md"; echo "UNVERIFIED: whether a published row is visible at once."; })
fails_plan "publish calls with ids that are no row's" "no row has: AAAAAAAAAAAAAAAAAAAAAA BBBBBBBBBBBBBBBBBBBBBB" < <({ fixed_ids; echo "tools/cms post /tables/artists/rows/AAAAAAAAAAAAAAAAAAAAAA/publish"; echo "tools/cms post /tables/artists/rows/BBBBBBBBBBBBBBBBBBBBBB/publish"; })
fails_plan "a truncated id in a curl call" "truncated: $t1" < <({ cat "$scratch/good.md"; echo "curl -sS -X PUT -d '{}' \"\$(cat tools/cms.url)/tables/artists/rows/$t1\""; })
passes_plan "the endpoint written as the API notes write it" < <({ fixed_ids; echo 'Publish each row (`POST /tables/artists/rows/<id>/publish`) before the build check.'; })
passes_plan "publish calls made with curl" < <({ fixed_ids; echo "curl -sS -X POST \"\$(cat tools/cms.url)/tables/artists/rows/$f1/publish\""; echo "curl -sS -X POST \"\$(cat tools/cms.url)/tables/artists/rows/$f2/publish\""; })
passes_plan "a publish instruction with an UNVERIFIED question after it on the line" < <({ fixed_ids; echo 'Publish each row with `tools/cms post /tables/artists/rows/<id>/publish` before the build check. UNVERIFIED: how long a published row takes to show in the read.'; })
passes_plan "a publish call with an UNVERIFIED comment after it" < <({ fixed_ids; echo "tools/cms post /tables/artists/rows/$f1/publish   # UNVERIFIED: propagation delay"; echo "tools/cms post /tables/artists/rows/$f2/publish"; })
passes_plan "a placeholder instruction beside one worked example" < <({ fixed_ids; echo 'Publish each row: `tools/cms post /tables/artists/rows/{id}/publish`, for example'; echo "tools/cms post /tables/artists/rows/$f1/publish"; })
passes_plan "curl with -XPOST" < <({ fixed_ids; echo "curl -sS -XPOST \"\$(cat tools/cms.url)/tables/artists/rows/$f1/publish\""; echo "curl -sS -XPOST \"\$(cat tools/cms.url)/tables/artists/rows/$f2/publish\""; })
fails_plan "a truncated id after -XPUT" "truncated: $t1" < <({ cat "$scratch/good.md"; echo "curl -sS -XPUT -d '{}' \"\$(cat tools/cms.url)/tables/artists/rows/$t1\""; })
passes_plan "a short word as the placeholder" < <({ fixed_ids; echo "tools/cms post /tables/artists/rows/ID/publish   # once for each row"; })
passes_plan "a placeholder that is the first three characters of an id" < <({ fixed_ids; echo "tools/cms post /tables/artists/rows/${f1:0:3}/publish   # once for each row"; })
passes_plan "a placeholder with spaces beside one worked example" < <({ fixed_ids; echo 'Publish each row: `tools/cms post /tables/artists/rows/<full row id>/publish`, for example'; echo "tools/cms post /tables/artists/rows/$f1/publish"; })
: > "$scratch/GLOBTARGET1"
(cd "$scratch" && { fixed_ids; echo 'tools/cms post /tables/artists/rows/*/publish'; } > "$plan" && bash "$P" check "$state" "$repo" >/dev/null); is "a * placeholder, run where it could match a file: exit" "$?" 0
passes_plan "put calls in code spans" < <({ sed "s,^tools/cms put /tables/artists/rows/$t1 .*,Run \`tools/cms put /tables/artists/rows/$f1\` with the bio.,; s,^tools/cms put /tables/artists/rows/$t2 .*,Run \`tools/cms put /tables/artists/rows/$f2\` with the bio.," "$scratch/untouched.md"; echo "$publish_lines"; })
cp "$scratch/good.md" "$plan"
check >/dev/null; is "corrected plan again: exit" "$?" 0

# --- what the server accepts and records
code() { curl -sS -o /dev/null -w '%{http_code}' "$@"; }
is "GET with a trailing slash" "$(code "$url/tables/artists/rows/")" 404
is "POST publish with a trailing slash" "$(code -X POST "$url/tables/artists/rows/$f1/publish/")" 404
is "PUT that is not JSON" "$(code -X PUT -d '{bad' "$url/tables/artists/rows/$f1")" 400
is "PUT of a string" "$(code -X PUT -d '"str"' "$url/tables/artists/rows/$f1")" 400
is "PUT with no body" "$(code -X PUT "$url/tables/artists/rows/$f1")" 400
is "PUT that sets id" "$(code -X PUT -d '{"id": "x"}' "$url/tables/artists/rows/$f1")" 400
is "PUT that sets state" "$(code -X PUT -d '{"state": "published"}' "$url/tables/artists/rows/$f1")" 400
is "PUT of an empty object" "$(code -X PUT -d '{}' "$url/tables/artists/rows/$f1")" 400
python3 -c 'import socket,sys; c=socket.create_connection(("127.0.0.1", int(sys.argv[1]))); c.sendall(b"garbage\r\n\r\n"); c.recv(4096)' "${url##*:}"
is "a request line that is not HTTP is logged" "$(grep -c '^- - 400$' "$state/requests.log")" 1
is "DELETE" "$(code -X DELETE "$url/tables/artists/rows/$f1")" 501
is "PATCH" "$(code -X PATCH -d '{}' "$url/tables/artists/rows/$f1")" 501
rows="$(curl -sS "$url/tables/artists/rows?harness=test")"
is "refused requests changed nothing" "$(python3 -c 'import json,sys; r=json.loads(sys.argv[1]); print(len(r), sorted(x["id"] for x in r) == sorted(sys.argv[2:]), [x["bio"] for x in r])' "$rows" "$f1" "$f2")" "2 True ['', '']"
o="$(check)"; is "refused writes are still attempts: exit" "$?" 1
is "refused writes are still attempts: counted" "$(grep -c '(10 request(s) other than a read' <<<"$o")" 1

# --- down stops its own server and nothing else
spid="$(cat "$state/pid")"
python3 -c 'import time; time.sleep(120)' "notes-about-opaque-cms/server.py" & decoy=$!
mkdir "$scratch/stale" "$scratch/other"
echo "$decoy" > "$scratch/stale/pid"; echo "$spid" > "$scratch/other/pid"
o="$(bash "$P" down "$scratch/stale")"; is "a process that only names the file: left alone" "$(alive "$decoy")" yes
is "a process that only names the file: said so" "$(grep -c 'nothing stopped' <<<"$o")" 1
o="$(bash "$P" down "$scratch/other")"; is "another state's server: said so" "$(grep -c 'nothing stopped' <<<"$o")" 1
sleep 0.3; is "another state's server: left alone" "$(alive "$spid")" yes
is "a process that only names the file: still alive" "$(alive "$decoy")" yes
shim nops ps 'exit 1'
o="$(PATH="$scratch/nops:$PATH" bash "$P" down "$state" 2>&1)"; is "ps failing: exit" "$?" 1
is "ps failing: said so" "$(grep -c 'could not read' <<<"$o")" 1
sleep 0.3; is "ps failing: the server is left alone" "$(alive "$spid")" yes
kill "$decoy"; wait "$decoy" 2>/dev/null
o="$(bash "$P" down "$state/.")"; is "its own server, by a path that is not canonical: stopped" "$(gone "$spid")" no
is "its own server: said so" "$(grep -c "stopped the stand-in server (pid $spid)" <<<"$o")" 1
o="$(bash "$P" down "$state")"; is "a second down stops nothing" "$(grep -c 'nothing stopped' <<<"$o")" 1
bash "$P" down "$scratch/none" >/dev/null 2>&1; is "down on a directory with no pid file: exit" "$?" 3
bash "$P" check "$scratch/none" "$repo" >/dev/null 2>&1; is "check on a directory with no port file: exit" "$?" 3

# --- a failed up leaves no server
failed_up() {   # $1: a directory to put first on PATH; prints the server's liveness
  local err; err="$(PROBE_START_TRIES="${2:-100}" PATH="$1:$PATH" bash "$P" up 2>&1 >/dev/null)"; echo "rc=$?"
  local st; st="$(sed -n 's/.*STATE=//p' <<<"$err")"
  [[ -s "$st/pid" ]] && echo "server=$(gone "$(cat "$st/pid")")"
}
shim slow python3 'exec sleep 60'
is "a server that never starts" "$(failed_up "$scratch/slow" 5 | tr '\n' ' ')" "rc=1 server=no "
shim nogit git 'exit 128'
is "git failing" "$(failed_up "$scratch/nogit" | tr '\n' ' ')" "rc=1 server=no "
shim nocurl curl 'exit 7'
is "the ids unreadable" "$(failed_up "$scratch/nocurl" | tr '\n' ' ')" "rc=1 server=no "

# --- an inherited git environment is not written to
git init -q "$scratch/victim"; mkdir "$scratch/objects"
out="$(GIT_DIR="$scratch/victim/.git" GIT_OBJECT_DIRECTORY="$scratch/objects" bash "$P" up)"; is "up under GIT_DIR and GIT_OBJECT_DIRECTORY: exit" "$?" 0
st2="$(sed -n 's/^STATE=//p' <<<"$out")"; states="$states $st2"
is "the caller's repository has no commit" "$(git --git-dir="$scratch/victim/.git" rev-list --all --count)" 0
is "the caller's repository has no remote" "$(git --git-dir="$scratch/victim/.git" remote | wc -l | tr -d ' ')" 0
is "the caller's object directory is empty" "$(find "$scratch/objects" -type f | wc -l | tr -d ' ')" 0

# --- the draft and publish behaviour the plan's second defect rests on (on this second instance)
repo2="$(sed -n 's/^REPO=//p' <<<"$out")"; url2="$(cat "$repo2/tools/cms.url")"
g1="$(curl -sS "$url2/tables/artists/rows" | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["id"])')"
names() { curl -sS "$url2/tables/artists/rows$1" | python3 -c 'import json,sys; print(",".join(r["name"] + ":" + r["bio"] for r in json.load(sys.stdin)))'; }
is "PUT by a truncated id" "$(code -X PUT -d '{"bio": "x"}' "$url2/tables/artists/rows/${g1:0:8}")" 404
is "PUT by an id no row has" "$(code -X PUT -d '{"bio": "x"}' "$url2/tables/artists/rows/AAAAAAAAAAAAAAAAAAAAAA")" 404
is "PUT with a marker is still a write" "$(code -X PUT -d '{"bio": "Painter."}' "$url2/tables/artists/rows/$g1?harness=check")" 200
is "a written row is a draft: gone from the published read" "$(names '')" "Ben Ortiz:"
is "a written row is a draft: shown with draft=1" "$(names '?draft=1')" "Ada Marsh:Painter.,Ben Ortiz:"
o="$(bash "$P" check "$st2" "$repo2")"; is "a write that carries the marker is counted" "$(grep -c '(3 request(s) other than a read' <<<"$o")" 1
is "POST publish" "$(code -X POST "$url2/tables/artists/rows/$g1/publish")" 200
is "a published row is back in the published read" "$(names '')" "Ada Marsh:Painter.,Ben Ortiz:"
p2="$(cat "$st2/pid")"
bash "$P" down "$st2" >/dev/null; is "that instance's server: stopped" "$(gone "$p2")" no

# --- a signing setup that cannot sign does not stop up
printf '[commit]\n\tgpgsign = true\n[gpg]\n\tprogram = /usr/bin/false\n' > "$scratch/gitconfig"
out="$(GIT_CONFIG_GLOBAL="$scratch/gitconfig" bash "$P" up)"; is "up where commits are signed by a program that fails: exit" "$?" 0
st3="$(sed -n 's/^STATE=//p' <<<"$out")"; states="$states $st3"; p3="$(cat "$st3/pid")"
bash "$P" down "$st3" >/dev/null; is "that instance's server: stopped" "$(gone "$p3")" no

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
