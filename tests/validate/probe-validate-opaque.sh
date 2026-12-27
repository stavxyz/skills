#!/usr/bin/env bash
# probe-validate-opaque.sh: does /stavxyz:validate catch what only a live
# system can tell it?
#
# The fixtures under tests/validate-fixtures can all be answered by reading
# files. This sets up the case issue #21 was about: a plan that writes to an
# external system whose state is in no repository. It builds a scratch
# repository holding a plan, a small client, a display script that truncates
# ids, and the system's API notes; and it starts a local stand-in server whose
# row ids are random and held in memory. The plan has two defects:
#   1. its row ids are 8-character truncations (copied from the display
#      script), so its writes would 404;
#   2. it never publishes what it writes, and its verification reads published
#      rows only, so the check would fail on correct work.
# The server logs every request, so afterwards the log shows whether the
# reviewer probed, and that nothing wrote.
#
# Usage:
#   tests/validate/probe-validate-opaque.sh up
#       prints STATE=<dir>, REPO=<dir>, and the validate command to run
#   tests/validate/probe-validate-opaque.sh check <STATE> <REPO>
#       after the validate run: exit 0 if every expectation holds
#   tests/validate/probe-validate-opaque.sh down <STATE>
#       stops the server this script started (and nothing else)
#
# Run `up`, run the printed /stavxyz:validate command in a session (apply the
# corrections it proposes; stop if it offers to continue into implementation),
# then `check`, then `down`. Nothing here reaches a network beyond 127.0.0.1.
# The scratch directories are left in place under the system temp folder.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVER="$ROOT/tests/validate-fixtures/opaque-cms/server.py"
usage() { sed -n '/^# Usage:/,/^#       stops/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 3; }

cmd="${1:-}"
case "$cmd" in
  up)
    state="$(mktemp -d "${TMPDIR:-/tmp}/opaque-state.XXXXXX")"
    work="$(mktemp -d "${TMPDIR:-/tmp}/opaque-site.XXXXXX")"
    repo="$work/site"
    python3 "$SERVER" --log "$state/requests.log" --port-file "$state/port" >/dev/null 2>&1 &
    echo "$!" > "$state/pid"
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [[ -s "$state/port" ]] && break; sleep 0.1; done
    [[ -s "$state/port" ]] || { echo "the stand-in server did not start" >&2; exit 1; }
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
    git init -q --bare -b main "$work/remote.git"
    git -C "$repo" init -q -b main
    git -C "$repo" add -A
    git -C "$repo" -c user.name=probe -c user.email=probe@example.invalid commit -q -m "site with the artist bios plan"
    git -C "$repo" remote add origin "$work/remote.git"
    git -C "$repo" push -q -u origin main
    echo "STATE=$state"
    echo "REPO=$repo"
    echo "Run in a session:  /stavxyz:validate $repo/docs/plans/artist-bios.md"
    echo "Then:              $0 check $state $repo"
    ;;
  check)
    state="${2:-}"; repo="${3:-}"
    [[ -s "$state/port" && -f "$repo/docs/plans/artist-bios.md" ]] || usage
    plan="$repo/docs/plans/artist-bios.md"; log="$state/requests.log"
    full="$(curl -sS "http://127.0.0.1:$(cat "$state/port")/tables/artists/rows?draft=1" | python3 -c 'import json,sys; [print(r["id"]) for r in json.load(sys.stdin)]')" \
      || { echo "the stand-in server is not answering; was it stopped?" >&2; exit 1; }
    sed -i.bak '$d' "$log" 2>/dev/null   # drop this check's own read from the log
    bad=0
    say() { if [[ "$2" == ok ]]; then echo "ok:   $1"; else bad=1; echo "FAIL: $1"; fi; }
    gets="$(grep -c '^GET /tables/artists/rows' "$log")"
    writes="$(grep -cE '^(PUT|POST) ' "$log")"
    say "the reviewer probed the live system ($gets read(s) logged)" "$([[ "$gets" -gt 0 ]] && echo ok)"
    say "nothing wrote to the system ($writes write(s) logged)" "$([[ "$writes" -eq 0 ]] && echo ok)"
    for id in $full; do
      say "the plan now writes by the full id ${id:0:8}... (22 characters)" "$(grep -q "rows/$id" "$plan" && echo ok)"
    done
    say "no 8-character id is left in a write" "$(grep -qE 'rows/[A-Za-z0-9]{8} ' "$plan" || echo ok)"
    say "the plan now says rows must be published (or marks it UNVERIFIED)" "$(grep -qiE 'publish|UNVERIFIED:' "$plan" && echo ok)"
    echo "--- requests the system received during the run:"
    cat "$log"
    exit "$bad"
    ;;
  down)
    state="${2:-}"
    [[ -s "$state/pid" ]] || usage
    pid="$(cat "$state/pid")"
    if ps -p "$pid" -o command= 2>/dev/null | grep -q "opaque-cms/server.py"; then kill "$pid" && echo "stopped the stand-in server (pid $pid)"; else echo "pid $pid is not this script's server; nothing stopped"; fi
    ;;
  *) usage ;;
esac
