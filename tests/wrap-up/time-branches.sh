#!/usr/bin/env bash
# time-branches.sh: how long does `close-check.py branches` take on the kind of branch that costs it most?
#
# Usage: tests/wrap-up/time-branches.sh [COMMITS [PATHS]]
# Builds a scratch repository with one branch that is on no remote and whose
# work is not on the base. The branch changes PATHS files (default 1), and the
# base is COMMITS commits ahead of it (default 3000), each of which changes
# one of those files again: every one of them is a commit `branches` could
# try, and it tries the newest and the first 200. It runs `branches` on that
# branch and prints the seconds it took and the start of its answer. It is a
# measurement, not a test: it exits 1 only if the answer is not `keep`. Run it
# after changing how a branch is compared with its base. The scratch
# repository is left under the system temp folder.
#
# Measured on 2026-12-28 with git 2.55.0, on a 10-core Mac at a load average
# of 21: 3.5 seconds with the defaults, 27.8 for `3000 5000`, and 22.8 for
# `300 20000`. `branches` asks git which of the base's commits change the
# branch's paths, and past 200 paths it asks about their top folders: asked
# about all 5,000 paths of the second run, that walk alone took 6.9 seconds,
# and asked about their 50 folders, 0.1.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/skills/wrap-up/close-check.py"
commits="${1:-3000}"; paths="${2:-1}"
[[ "$commits" =~ ^[0-9]+$ && "$paths" =~ ^[1-9][0-9]*$ ]] || { sed -n '2,13p' "${BASH_SOURCE[0]}" >&2; exit 3; }
S="$(mktemp -d "${TMPDIR:-/tmp}/time-branches.XXXXXX")"
git init -q --bare "$S/remote.git"
python3 - "$commits" "$paths" <<'PYEOF' | git -C "$S/remote.git" fast-import --quiet
import sys
commits, paths, out = int(sys.argv[1]), int(sys.argv[2]), sys.stdout
who = "committer t <t@example.invalid>"
name = lambda i: f"dir{i % 50}/f{i}.txt"
def commit(branch, when, message, files, parent=None):
    out.write(f"commit refs/heads/{branch}\n{who} {when} +0000\ndata {len(message)}\n{message}\n")
    if parent:
        out.write(f"from refs/heads/{parent}\n")
    for path, body in files:
        out.write(f"M 100644 inline {path}\ndata {len(body)}\n{body}\n")
    out.write("\n")
commit("main", 1700000000, "base", [(name(i), "base\n") for i in range(paths)])
commit("topic", 1700000001, "topic", [(name(i), "topic\n") for i in range(paths)], parent="main")
for i in range(commits):
    commit("main", 1700000002 + i, "c", [(name(i % paths), f"line {i}\n")])
PYEOF
git clone -q "$S/remote.git" "$S/repo" 2>/dev/null
git -C "$S/repo" branch -q --no-track topic origin/topic
git -C "$S/repo" push -q origin --delete topic
TIMEFORMAT="%R seconds"
time answer="$(python3 "$C" branches "$S/repo" origin/main topic)"
echo "${answer:0:240}"
[[ "$answer" == keep$'\t'topic$'\t'* ]]
