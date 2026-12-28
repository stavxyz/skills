#!/usr/bin/env bash
# time-branches.sh: how long does `close-check.py branches` take on the kind of branch that costs it most?
#
# Usage: tests/wrap-up/time-branches.sh [--by-command] [COMMITS [PATHS]]
# Builds a scratch repository with one branch that is on no remote and whose
# work is not on the base. The branch changes PATHS files (default 1), and the
# base is COMMITS commits ahead of it (default 3000), each of which changes
# one of those files again: every one of them is a commit `branches` could
# try, and it tries the newest and the first 200. It runs `branches` on that
# branch and prints the seconds it took and the start of its answer. With
# --by-command it prints, in place of the total alone, the seconds each git
# subcommand took and how often it ran. It is a measurement, not a test: it
# exits 1 only if the answer is not `keep`. Run it after changing how a
# branch is compared with its base. The scratch repository is left under the
# system temp folder.
#
# Measured on 2026-12-28 with git 2.55.0, on a 10-core Mac at a load average
# of 13: 3.8 seconds with the defaults, 37.6 for `3000 5000`, and 37.5 for
# `300 20000`. The merges are nearly all of it: `--by-command 3000 5000`
# gave 30.1 of 35.2 seconds to 201 runs of `git merge-tree`. `branches` asks
# git which of the base's commits change the branch's paths, and past 200
# paths it asks about their top folders, since that walk slows with every
# path it is given.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/skills/wrap-up/close-check.py"
by_command=""; [[ "${1:-}" == --by-command ]] && { by_command=1; shift; }
commits="${1:-3000}"; paths="${2:-1}"
[[ "$commits" =~ ^[0-9]+$ && "$paths" =~ ^[1-9][0-9]*$ ]] || { sed -n '2,15p' "${BASH_SOURCE[0]}" >&2; exit 3; }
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
if [[ -n "$by_command" ]]; then
  # The script is run in this process, with each command it starts timed. The table goes to stderr.
  answer="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$C" "$S/repo" <<'PYEOF'
import collections, importlib.util, subprocess, sys, time
spec = importlib.util.spec_from_file_location("check", sys.argv[1])
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)
spent, runs, run = collections.Counter(), collections.Counter(), subprocess.run
def timed(cmd, *args, **kwargs):
    words = [word for at, word in enumerate(cmd) if at and not word.startswith("-") and cmd[at - 1] != "-C"]
    name = " ".join([cmd[0], *words[:1]])
    started = time.monotonic()
    try:
        return run(cmd, *args, **kwargs)
    finally:
        spent[name] += time.monotonic() - started
        runs[name] += 1
subprocess.run = timed
started = time.monotonic()
check.main(["close-check.py", "branches", sys.argv[2], "origin/main", "topic"])
print(f"{time.monotonic() - started:.3f} seconds", file=sys.stderr)
for name, seconds in spent.most_common():
    print(f"  {seconds:8.3f}  {runs[name]:5} run(s) of {name}", file=sys.stderr)
PYEOF
)"
else
  TIMEFORMAT="%R seconds"
  time answer="$(python3 "$C" branches "$S/repo" origin/main topic)"
fi
echo "${answer:0:240}"
[[ "$answer" == keep$'\t'topic$'\t'* ]]
