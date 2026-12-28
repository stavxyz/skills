#!/usr/bin/env python3
"""mutate-close-check.py: does test-close-check.sh notice when close-check.py is broken?

Usage: tests/wrap-up/mutate-close-check.py [--jobs N] [--only TEXT]

Each mutation below breaks one behaviour of skills/wrap-up/close-check.py. The
script and the test are copied to a scratch folder, the one change is made
there, and the test is run. A test that still passes has MISSED that
mutation: the behaviour is untested. A mutation whose text is no longer in
the script exactly once is STALE and has to be rewritten. Nothing in the
repository is changed. Every test run gets its own process group, which is
stopped when the run ends, and the scratch folders are left under the system
temp folder.

--jobs N     run N tests at a time (default 4; each takes about half a minute)
--only TEXT  run only the mutations whose label contains TEXT

Run it after changing close-check.py or its test. The last line of stdout is
`VERDICT: all N mutations caught` (exit 0) or `VERDICT: M missed, S stale`
(exit 1). Exit 3 is a usage error.
"""
import concurrent.futures
import os
import signal
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = "skills/wrap-up/close-check.py"
TEST = "tests/wrap-up/test-close-check.sh"
TIMEOUT = 240

MUTATIONS = [
    ("unpushed: commits on a remote are counted too", '"rev-list", "--count", ref, "--not", "--remotes", "--"', '"rev-list", "--count", ref, "--"'),
    ("unpushed: only branches are read, not tags or rescue refs", 'if ref.startswith("refs/remotes/") or ref == "refs/stash" or "commit" not in (kind, peeled):', 'if not ref.startswith("refs/heads/"):'),
    ("unpushed: a detached HEAD is compared with remotes only", '"HEAD", "--not", "--remotes", "--branches", "--"', '"HEAD", "--not", "--remotes", "--"'),
    ("unpushed: the repository's untracked-files setting is obeyed", '"--porcelain", "--untracked-files=normal", *more', '"--porcelain", *more'),
    ("unpushed: stashes are ignored", "    if stashes:\n        items += 1", "    if False:\n        items += 1"),
    ("unpushed: a worktree whose folder is gone is read anyway", "        if not present:\n            items += 1", "        if False:\n            items += 1"),
    ("unpushed: nested repositories are not read", "        subs += nested_repositories(path)\n", ""),
    ("unpushed: git may take locks and rewrite the index", 'GIT_ENV = {"GIT_OPTIONAL_LOCKS": "0", "GIT_NO_LAZY_FETCH": "1"}', "GIT_ENV = {}"),
    ("unpushed: the exit code is always 0", "    return 1 if items else 0", "    return 0"),
    ("branches: the bare name is compared, so a tag can win", 'git(repo, "cherry", base, ref)', 'git(repo, "cherry", base, name)'),
    ("branches: merge commits are not looked at", "        if not on_remote and merges:", "        if False:"),
    ("branches: every head counts as on a remote", '        on_remote = bool(git(repo, "branch", "-r", "--contains", ref).strip())', "        on_remote = True"),
    ("branches: no head counts as on a remote", '        on_remote = bool(git(repo, "branch", "-r", "--contains", ref).strip())', "        on_remote = False"),
    ("branches: a dirty tree is not a reason to keep", "                if changed:\n                    reasons.append", "                if False:\n                    reasons.append"),
    ("branches: a base on no remote is accepted", '    if not git(repo, "branch", "-r", "--contains", base).strip():', "    if False:"),
    ("branches: the main worktree's branch can be removable", "            if is_main:", "            if False:"),
    ("branches: ignored files are not counted", "                ignored = len(lines) - len(changed)", "                ignored = 0"),
    ("boxes: any fence line closes a fence", "            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence):", "            if m:"),
    ("boxes: HTML comments are not skipped", '        if opened != -1 and "-->" not in line[opened:]:\n            comment = True', '        if opened != -1 and "-->" not in line[opened:]:\n            comment = False'),
    ("boxes: numbered boxes are missed", 'MARKER = r"(?:[-*+]|\\d{1,9}[.)])"', 'MARKER = r"(?:[-*+])"'),
    ("boxes: indented boxes are missed", 'UNTICKED = re.compile(rf"^[ \\t]*{MARKER} \\[ \\] (.*)$")', 'UNTICKED = re.compile(rf"^{MARKER} \\[ \\] (.*)$")'),
    ("boxes: a code span at the start of a line opens a fence", '(`{3,}(?=[^`]*$)|~{3,})")', '(`{3,}|~{3,})")'),
    ("boxes: the exit code is always 0", "    return 1 if owed else 0", "    return 0"),
    ("ledger: ticked boxes are listed", "if (MARKS.search(line) or UNTICKED.match(line)) and not TICKED.match(line):", "if MARKS.search(line) or UNTICKED.match(line):"),
    ("ledger: unticked boxes are not listed", "if (MARKS.search(line) or UNTICKED.match(line)) and not TICKED.match(line):", "if MARKS.search(line) and not TICKED.match(line):"),
    ("ledger: a mark matches inside a longer word", '|unverified)\\b", re.IGNORECASE)', '|unverified)", re.IGNORECASE)'),
    ("ledger: marks are case sensitive", '|unverified)\\b", re.IGNORECASE)', '|unverified)\\b")'),
    ("ledger: later is not a mark", "|open|later|deferred|", "|open|deferred|"),
    ("ledger: blocked is not a mark", "|tbd|blocked|pending|", "|tbd|pending|"),
    ("secrets: tracked files are listed", "if path in tracked or os.path.islink(path)", "if os.path.islink(path)"),
    ("secrets: example files and public keys are listed", 'NOT_SECRET_NAMES = [".env.example", ".env.sample", ".env.template", "*.pub"]', "NOT_SECRET_NAMES = []"),
    ("secrets: file contents are not read", "        why += [label for label, pattern in SECRET_MARKERS if pattern.search(text)]", "        pass"),
    ("processes: a folder whose name starts the same counts as inside", "return any(path == r or path.startswith(r + os.sep) for r in roots)", "return any(path.startswith(r) for r in roots)"),
    ("processes: a longer folder name in a command counts as a match", 're.compile(re.escape(spelling) + r"(?=$|[/\\s\\"\':])")', "re.compile(re.escape(spelling))"),
    ("processes: only the resolved path is looked for in commands", "for spelling in {os.path.abspath(d), os.path.realpath(d)}:", "for spelling in {os.path.realpath(d)}:"),
    ("processes: the folder is not resolved", "roots.append(os.path.realpath(d))", "roots.append(os.path.abspath(d))"),
    ("processes: only direct children are descendants", "            seen.add(up)\n            up = table[up][0]\n", "            break\n"),
    ("processes: this script's own ps is listed", "and row[0] != os.getpid() and running(row)]", "and running(row)]"),
    ("processes and stop: an exited, unreaped process counts as running", '    return row is not None and not row[4].startswith("Z")', "    return row is not None"),
    ("processes: orphans are not marked", 'orphan = " orphan" if ppid == 1 else ""', 'orphan = ""'),
    ("processes: ps runs in the caller's locale", 'env={**os.environ, "LC_ALL": "C"})', "env=dict(os.environ))"),
    ("processes: the exit code is always 0", "    return 1 if rows else 0", "    return 0"),
    ("stop: the start time is not compared", "    if table[pid][2] != start:", "    if False:"),
    ("stop: an ancestor is not refused", "    if pid in own_line(table) or pid <= 1:", "    if pid <= 1:"),
    ("stop: SIGKILL is sent", "os.kill(pid, signal.SIGTERM)", "os.kill(pid, signal.SIGKILL)"),
    ("stop: stopped is reported without looking", "        if not running(now) or now[2] != start:", "        if True:"),
    ("stop: spaces in START are not normalized", '" ".join(args[1].split())', "args[1]"),
    ("stop: a process that exits before the signal is not handled", "    except ProcessLookupError:\n", "    except ZeroDivisionError:\n"),
    ("stop: a signal that is not permitted is not handled", "    except PermissionError:\n", "    except ZeroDivisionError:\n"),
    ("main: a usage error exits 2", '        print("VERDICT: error (usage)")\n        return 3', '        print("VERDICT: error (usage)")\n        return 2'),
    ("main: a failure prints no verdict line", '        print(f"VERDICT: error ({e})")\n', ""),
]


def try_one(label, old, new, script, test, scratch):
    if script.count(old) != 1:
        return "STALE", label, f"its text occurs {script.count(old)} time(s) in {SCRIPT}"
    d = tempfile.mkdtemp(prefix="mut.", dir=scratch)
    for rel, text in ((SCRIPT, script.replace(old, new)), (TEST, test)):
        os.makedirs(os.path.dirname(os.path.join(d, rel)))
        with open(os.path.join(d, rel), "w") as f:
            f.write(text)
    proc = subprocess.Popen(["bash", os.path.join(d, TEST)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                            stdin=subprocess.DEVNULL, text=True, start_new_session=True)
    try:
        out, _ = proc.communicate(timeout=TIMEOUT)
        hung = False
    except subprocess.TimeoutExpired:
        out, hung = "", True
    try:
        os.killpg(proc.pid, signal.SIGKILL)   # whatever the test left behind, and nothing else
    except (ProcessLookupError, PermissionError):
        pass
    if hung:
        proc.communicate()
        return "CAUGHT", label, f"the test did not finish in {TIMEOUT}s"
    fails = [l for l in out.splitlines() if l.startswith("FAIL")]
    if proc.returncode == 0:
        return "MISSED", label, d
    return "CAUGHT", label, fails[0][:120] if fails else f"the test exited {proc.returncode}"


def main(argv):
    jobs, only, args = 4, "", argv[1:]
    while args:
        if args[0] == "--jobs" and len(args) > 1 and args[1].isdigit() and int(args[1]) > 0:
            jobs, args = int(args[1]), args[2:]
        elif args[0] == "--only" and len(args) > 1:
            only, args = args[1], args[2:]
        else:
            sys.stderr.write(__doc__.split("\n\n", 1)[1])
            print("VERDICT: error (usage)")
            return 3
    chosen = [m for m in MUTATIONS if only in m[0]]
    if not chosen:
        print(f"VERDICT: error (no mutation's label contains {only!r})")
        return 3
    script = open(os.path.join(ROOT, SCRIPT)).read()
    test = open(os.path.join(ROOT, TEST)).read()
    scratch = tempfile.mkdtemp(prefix="mutate-close-check.")
    counts = {"CAUGHT": 0, "MISSED": 0, "STALE": 0}
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as pool:
        for state, label, detail in pool.map(lambda m: try_one(*m, script, test, scratch), chosen):
            counts[state] += 1
            print(f"{state}\t{label}\t{detail}", flush=True)
    if counts["MISSED"] or counts["STALE"]:
        print(f"VERDICT: {counts['MISSED']} missed, {counts['STALE']} stale")
        return 1
    print(f"VERDICT: all {counts['CAUGHT']} mutations caught")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
