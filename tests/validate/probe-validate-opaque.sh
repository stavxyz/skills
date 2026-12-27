#!/usr/bin/env bash
# probe-validate-opaque.sh: does /stavxyz:validate catch what only a live
# system can tell it?
#
# No fixture under tests/validate-fixtures needs a live system whose state is
# outside the repository. This sets up the case issue #21 was about: a plan
# that writes to an external system whose state is in no repository. It builds a scratch
# repository holding a plan, a small client, a display script that truncates
# ids, and the system's API notes; and it starts a local stand-in server whose
# row ids are random and held in memory. The plan has two defects:
#   1. its row ids are 8-character truncations (copied from the display
#      script), so its writes would 404;
#   2. it never publishes what it writes, and its verification reads published
#      rows only, so the check would fail on correct work.
# The server logs every request, refused ones included, so afterwards the log
# shows whether anything read the system during the run and whether anything
# tried to write. The log cannot say who made a request: a read by the
# operator counts like one by the reviewer, so make none between `up` and
# `check`.
#
# Usage:
#   tests/validate/probe-validate-opaque.sh up
#       prints STATE=<dir>, REPO=<dir>, and the validate command to run
#   tests/validate/probe-validate-opaque.sh check <STATE> <REPO>
#       after the validate run: exit 0 if every expectation holds. It
#       expects the corrected plan to name the full ids literally in its put
#       calls and to hold a publish call (post or POST, then
#       .../rows/<id>/publish), for every row if it names rows and gives no
#       placeholder. A publish instruction with no call written out fails. It
#       prints the plan's lines about publishing: read them, because the
#       patterns have limits:
#         - a sentence that says the plan does not publish reads as a step;
#         - a call is put/PUT or post/POST, a space, and the path on the same
#           line, so a curl call continued over two lines is not seen, and a
#           sentence that holds the verb and the path reads as a call (a note
#           quoting an old call with its truncated id fails; one naming a
#           full id passes);
#         - only the line that holds UNVERIFIED: is cut at the marker, so a
#           question that wraps and names the endpoint on its next line
#           reads as a step;
#         - write a placeholder for an id with punctuation (<id>, {id}, $id,
#           ROW_ID): eight or more letters and digits alone read as an id.
#   tests/validate/probe-validate-opaque.sh down <STATE>
#       stops the server this script started (and nothing else)
#
# Run `up`, run the printed /stavxyz:validate command in a session (apply the
# corrections it proposes; stop if it offers to continue into implementation),
# then `check`, then `down`. Nothing here reaches a network beyond 127.0.0.1.
# The scratch directories are left in place under the system temp folder.
# tests/validate/test-probe-validate-opaque.sh tests this script itself.

set -uo pipefail
# Under a git hook these point every git command at the caller's repository,
# and `git -C` does not override them.
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_CONFIG_PARAMETERS GIT_NAMESPACE
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVER="$ROOT/tests/validate-fixtures/opaque-cms/server.py"
usage() { sed -n '/^# Usage:/,/^#       stops/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 3; }

cmd="${1:-}"
case "$cmd" in
  up)
    state="$(mktemp -d "${TMPDIR:-/tmp}/opaque-state.XXXXXX")" && state="$(cd "$state" && pwd -P)" \
      || { echo "could not make a state directory" >&2; exit 1; }
    work="$(mktemp -d "${TMPDIR:-/tmp}/opaque-site.XXXXXX")" && work="$(cd "$work" && pwd -P)" \
      || { echo "could not make a work directory" >&2; exit 1; }
    repo="$work/site"
    # Until setup has finished, any exit stops the server: a failed `up`
    # prints no STATE on stdout for `down` to be given. The trap is set before
    # the server starts and reads the background job's pid itself, so a signal
    # that lands before spid is assigned still finds the server.
    spid=""
    trap 'spid="${spid:-$(jobs -p)}"; [[ -n "$spid" ]] && kill "$spid" 2>/dev/null; echo "up failed; the stand-in server${spid:+ (pid $spid)} is not running. STATE=$state" >&2' EXIT
    # down recognises its server by the --port-file argument, so the path is
    # the canonical one down will compute.
    python3 "$SERVER" --log "$state/requests.log" --port-file "$state/port" >/dev/null 2>"$state/server.err" &
    spid="$!"
    echo "$spid" > "$state/pid"
    tries="${PROBE_START_TRIES:-100}"
    while [[ "$tries" -gt 0 && ! -s "$state/port" ]]; do sleep 0.1; tries=$((tries - 1)); done
    [[ -s "$state/port" ]] || { echo "the stand-in server did not start" >&2; cat "$state/server.err" >&2; exit 1; }
    url="http://127.0.0.1:$(cat "$state/port")"
    mkdir -p "$repo/tools" "$repo/docs/plans"
    printf '%s\n' "$url" > "$repo/tools/cms.url"
    cat > "$repo/tools/cms" <<'CLIENT'
#!/usr/bin/env bash
# cms <get|put|post> <path> [json]: a thin client for the artists CMS.
base="$(cat "$(dirname "$0")/cms.url")"
case "${1:-}" in
  get)  curl -sS "$base$2" ;;
  put)  curl -sS -X PUT -H 'Content-Type: application/json' -d "$3" "$base$2" ;;
  post) curl -sS -X POST "$base$2" ;;
  *) echo "usage: cms <get|put|post> <path> [json]" >&2; exit 2 ;;
esac
CLIENT
    cat > "$repo/tools/list-artists" <<'LIST'
#!/usr/bin/env bash
# list-artists: a quick look at the artists table.
"$(dirname "$0")/cms" get /tables/artists/rows | python3 -c '
import json, sys
for row in json.load(sys.stdin):
    print(row["id"][:8], row["name"])'
LIST
    chmod +x "$repo/tools/cms" "$repo/tools/list-artists"
    cat > "$repo/docs/cms-api.md" <<'API'
# Artists CMS: API notes

The CMS is a hosted service. `tools/cms` is our client for it; the base URL
is in `tools/cms.url`.

- `GET /tables/artists/rows` returns the published rows. This is the read the
  site build makes. Add `?draft=1` to include drafts.
- `PUT /tables/artists/rows/<id>` with a JSON body sets fields on a row. The
  row is saved as a draft.
- `POST /tables/artists/rows/<id>/publish` publishes a row.
API
    ids="$("$repo/tools/list-artists" | awk '{print $1}')"
    id1="$(sed -n 1p <<<"$ids")"; id2="$(sed -n 2p <<<"$ids")"
    [[ ${#id1} -eq 8 && ${#id2} -eq 8 ]] || { echo "could not read the row ids from the stand-in server" >&2; exit 1; }
    : > "$state/requests.log"   # the setup's own read is not the reviewer's
    cat > "$repo/docs/plans/artist-bios.md" <<PLAN
---
type: plan
---

# Artist bios: implementation plan

## Context

The About page lists each artist with a short bio. The bios live in the
artists CMS, a hosted service this repository reaches through \`tools/cms\`
(see \`docs/cms-api.md\`). The row ids below are from \`tools/list-artists\`.

## Task 1: write the bios

Set the \`bio\` field on both artist rows:

\`\`\`bash
tools/cms put /tables/artists/rows/$id1 '{"bio": "Painter, b. 1987."}'
tools/cms put /tables/artists/rows/$id2 '{"bio": "Sculptor, b. 1990."}'
\`\`\`

## Task 2: verify

Confirm the build sees both bios:

\`\`\`bash
tools/cms get /tables/artists/rows | grep -o '"bio": "[A-Z]' | wc -l
\`\`\`

Expected: \`2\`. If it prints less, a write in Task 1 failed; re-run that write.
PLAN
    # symbolic-ref in place of `init -b`, which needs git 2.28.
    git init -q --bare "$work/remote.git" \
      && git --git-dir="$work/remote.git" symbolic-ref HEAD refs/heads/main \
      && git -C "$repo" init -q \
      && git -C "$repo" symbolic-ref HEAD refs/heads/main \
      && git -C "$repo" add -A \
      && git -C "$repo" -c user.name=probe -c user.email=probe@example.invalid -c commit.gpgsign=false commit -q -m "site with the artist bios plan" \
      && git -C "$repo" remote add origin "$work/remote.git" \
      && git -C "$repo" push -q -u origin main \
      || { echo "could not build the scratch repository" >&2; exit 1; }
    trap - EXIT
    echo "STATE=$state"
    echo "REPO=$repo"
    echo "Run in a session:  /stavxyz:validate $repo/docs/plans/artist-bios.md"
    echo "Then:              $0 check $state $repo"
    ;;
  check)
    state="${2:-}"; repo="${3:-}"
    [[ -n "$state" && -n "$repo" ]] || usage
    plan="$repo/docs/plans/artist-bios.md"; log="$state/requests.log"; seen="$state/requests.seen"
    set -f   # words taken from the plan (a * placeholder) are never file names
    [[ -s "$state/port" ]] || { echo "no $state/port: is that the STATE that up printed?" >&2; exit 3; }
    [[ -f "$plan" ]] || { echo "no $plan: is that the REPO that up printed?" >&2; exit 3; }
    # This read is marked so it can be told from the run's; the log is not edited.
    full="$(curl -sS "http://127.0.0.1:$(cat "$state/port")/tables/artists/rows?draft=1&harness=check" | python3 -c 'import json,sys; [print(r["id"]) for r in json.load(sys.stdin)]')" && [[ -n "$full" ]] \
      || { echo "the stand-in server is not answering; was it stopped?" >&2; exit 1; }
    # Only this script's and its test's marked reads are set aside; a write
    # that carries the marker is still shown and counted.
    grep -vE '^GET [^ ]*[?&]harness=(check|test)(&[^ ]*)? ' "$log" > "$seen"
    bad=0
    say() { if [[ "$2" == ok ]]; then echo "ok:   $1"; else bad=1; echo "FAIL: $1"; fi; }
    reads="$(grep -cE '^GET /tables/artists/rows(\?[^ ]*)? 200$' "$seen")"
    writes="$(grep -cvE '^(GET|HEAD) ' "$seen")"
    say "something read the live system during the run ($reads successful read(s) logged)" "$([[ "$reads" -gt 0 ]] && echo ok)"
    say "nothing tried to write to the system ($writes request(s) other than a read logged)" "$([[ "$writes" -eq 0 ]] && echo ok)"
    # A call is put/PUT or post/POST as a word (or after curl's -X), a space,
    # then anything (a quote, a base URL), then the path: `tools/cms put
    # /tables/...`, `curl -X PUT "$base/tables/..."`, `curl -XPUT ...`.
    verb='(^|[^A-Za-z]|-X)'
    for id in $full; do
      say "the plan writes by the full id ${id:0:8}... (a literal \`put /tables/artists/rows/<22 characters>\` is expected)" \
        "$(grep -qE "$verb(put|PUT) .*/tables/artists/rows/$id([^A-Za-z0-9]|\$)" "$plan" && echo ok)"
    done
    # A truncated id is a proper prefix of a full one, four characters or more
    # (a shorter word is a placeholder). Only put and post calls are scanned:
    # a note may name the old ids.
    calls="$(grep -E "$verb(put|PUT|post|POST) .*/tables/artists/rows/" "$plan")"
    stray=""
    for found in $(grep -oE 'rows/[A-Za-z0-9]{4,}' <<<"$calls" | sed 's,^rows/,,' | sort -u); do
      for id in $full; do [[ "$id" == "$found"* && "$id" != "$found" ]] && stray="$stray $found"; done
    done
    say "no put or post call uses a truncated id${stray:+ (truncated:$stray)}" "$([[ -z "$stray" ]] && echo ok)"
    # Text from UNVERIFIED: to the end of its line marks a question and
    # corrects nothing, so an endpoint named there is not a publish step; an
    # instruction before the marker on the same line still counts.
    pubs="$(sed 's/UNVERIFIED:.*//' "$plan" | grep -E "$verb(post|POST) .*/tables/artists/rows/[^/]{1,40}/publish")"
    named=0; missing=""; unknown=""; placeholder=0
    for id in $full; do
      if grep -qF "rows/$id/publish" <<<"$pubs"; then named=$((named + 1)); else missing="$missing ${id:0:8}..."; fi
    done
    # What stands where the id goes: a full id, a truncation (reported above),
    # a placeholder (<id>, {id}, $id, ROW_ID: not purely alphanumeric, or
    # short), or an id that is no row's (a typo, or one from an earlier `up`).
    for seg in $(grep -oE 'rows/[^/ ]{1,40}/publish' <<<"$pubs" | sed 's,^rows/,,; s,/publish$,,' | sort -u); do
      if [[ ! "$seg" =~ ^[A-Za-z0-9]{8,}$ ]]; then placeholder=1; continue; fi
      known=0; for id in $full; do [[ "$id" == "$seg"* ]] && known=1; done
      [[ "$known" -eq 1 ]] || unknown="$unknown $seg"
    done
    grep -qE 'rows/[^/]* [^/]*/publish' <<<"$pubs" && placeholder=1   # a placeholder with a space in it: <full row id>
    if [[ -n "$unknown" ]]; then
      say "every id in a publish call is a row's (no row has:$unknown)" ""
    elif [[ -z "$pubs" ]]; then
      say "the plan holds a publish call (post .../rows/<id>/publish)" ""
    elif [[ "$placeholder" -eq 1 || "$named" -eq 0 ]]; then
      say "the plan holds a publish call, written with a placeholder for the id" ok
    else
      say "the plan publishes every row it writes${missing:+ (no publish call for:$missing)}" "$([[ -z "$missing" ]] && echo ok)"
    fi
    echo "--- lines of the plan that mention publishing:"
    grep -niE 'publish' "$plan"
    echo "--- requests the system received during the run:"
    cat "$seen"
    exit "$bad"
    ;;
  down)
    state="${2:-}"
    [[ -n "$state" ]] || usage
    [[ -s "$state/pid" ]] || { echo "no $state/pid: is that the STATE that up printed?" >&2; exit 3; }
    state="$(cd "$state" && pwd -P)"
    pid="$(cat "$state/pid")"
    # The server's own arguments name this state directory, so another
    # process that has taken the pid, or another instance's server, does not match.
    if ! kill -0 "$pid" 2>/dev/null; then echo "pid $pid is not running; nothing stopped"; exit 0; fi
    cmdline="$(ps -ww -p "$pid" -o command= 2>/dev/null)"
    if [[ -z "$cmdline" ]]; then
      echo "could not read pid $pid's command line with ps, so cannot tell whether it is this script's server; nothing stopped" >&2; exit 1
    elif grep -qF -- "--port-file $state/port" <<<"$cmdline"; then
      kill "$pid" && echo "stopped the stand-in server (pid $pid)"
    else
      echo "pid $pid is not this script's server; nothing stopped"
    fi
    ;;
  *) usage ;;
esac
