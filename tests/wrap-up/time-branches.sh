#!/usr/bin/env bash
# time-branches.sh: how long does `close-check.py branches` take against a base far ahead?
#
# Usage: tests/wrap-up/time-branches.sh [COMMITS [LINES]]
# Builds a scratch repository whose base branch is COMMITS commits ahead of one
# unpushed branch (default 3000), each commit adding a file of LINES lines
# (default 1500), runs `branches` on that branch, and prints the seconds it
# took and its answer. It is a measurement, not a test: it exits 1 only if the
# answer is not `keep`. Run it after changing how patches are compared. With
# the defaults, on a loaded Mac on 2026-12-28, it printed 1.7 seconds; the
# version that read every patch of the base took 16.2 on a repository built
# the same way. The scratch repository is left under the system temp folder.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/skills/wrap-up/close-check.py"
commits="${1:-3000}"; lines="${2:-1500}"
[[ "$commits" =~ ^[0-9]+$ && "$lines" =~ ^[0-9]+$ ]] || { sed -n '2,13p' "${BASH_SOURCE[0]}" >&2; exit 3; }
S="$(mktemp -d "${TMPDIR:-/tmp}/time-branches.XXXXXX")"
git init -q --bare "$S/remote.git"
python3 - "$commits" "$lines" <<'PYEOF' | git -C "$S/remote.git" fast-import --quiet
import sys
commits, lines, out = int(sys.argv[1]), int(sys.argv[2]), sys.stdout
who = "committer t <t@example.invalid>"
out.write(f"commit refs/heads/main\n{who} 1700000000 +0000\ndata 5\nbase\n\nM 100644 inline base.txt\ndata 2\na\n\n")
out.write(f"commit refs/heads/topic\n{who} 1700000001 +0000\ndata 6\ntopic\n\nfrom refs/heads/main\nM 100644 inline topic.txt\ndata 2\nt\n\n")
for i in range(commits):
    body = f"line {i}\n" * lines
    out.write(f"commit refs/heads/main\n{who} {1700000002 + i} +0000\ndata 2\nc\nM 100644 inline dir{i % 50}/f{i}.txt\ndata {len(body)}\n{body}\n")
PYEOF
git clone -q "$S/remote.git" "$S/repo" 2>/dev/null
git -C "$S/repo" branch -q --no-track topic origin/topic
git -C "$S/repo" push -q origin --delete topic
TIMEFORMAT="%R seconds"
time answer="$(python3 "$C" branches "$S/repo" origin/main topic)"
echo "$answer"
[[ "$answer" == keep$'\t'topic$'\t'* ]]
