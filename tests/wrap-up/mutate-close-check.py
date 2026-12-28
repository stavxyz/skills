#!/usr/bin/env python3
"""mutate-close-check.py: does test-close-check.sh notice when close-check.py is broken?

Usage: tests/wrap-up/mutate-close-check.py [--jobs N] [--timeout SECONDS] [--only TEXT]...

Each mutation below breaks one behaviour of skills/wrap-up/close-check.py. The
script and the test are copied to a scratch folder, the one change is made
there, and the test is run. A test that still passes has MISSED that
mutation: the behaviour is untested. A test that does not finish is HUNG,
which proves nothing. A mutation whose text is no longer in the script
exactly once is STALE and has to be rewritten. The unchanged script is run
first: if its test fails, no mutation's result would mean anything, and the
run stops. Nothing in the repository is changed. Every test run gets its own
process group, which is stopped when the run ends or when this script is
interrupted, and its own temp folder inside the scratch folder, which is left
under the system temp folder. A test that is stopped cannot make readable
again a folder it had locked, so this script does that for it.

--jobs N     run N tests at a time (default 4). The whole run is one run of
             the test for each mutation, and the test alone took 71 seconds
             on 2026-12-28, on a 10-core Mac at a load average of 18: start
             it in the background
--timeout SECONDS
             how long one test may run before it is HUNG (default 240); raise
             it on a loaded machine, where a slow test reads as a hung one
--only TEXT  run only the mutations whose label contains TEXT; given more than
             once, those whose label contains any of them

Run it after changing close-check.py or its test, as an ordinary user: as root
the test skips its two cases about files a user may not read, and their
mutations read as MISSED. The last line of stdout is
`VERDICT: all N mutations caught` (exit 0) or `VERDICT: M missed, H hung,
S stale` (exit 1). Exit 3 is a usage error, or a test that fails on the
unchanged script.
"""
import concurrent.futures
import os
import signal
import subprocess
import sys
import tempfile
import threading

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = "skills/wrap-up/close-check.py"
TEST = "tests/wrap-up/test-close-check.sh"
TIMEOUT = 240

MUTATIONS = [
    ("unpushed: commits on a remote are counted too", '"rev-list", "--count", commit, "--not", "--remotes", "--"', '"rev-list", "--count", commit, "--"'),
    ("unpushed: every tip counts as ahead of the remotes", "        ahead = set(out.split())", "        ahead = {c for _, c in refs}"),
    ("unpushed: only branches are read, not tags or rescue refs", 'if ref.startswith(("refs/remotes/", "refs/prefetch/")) or ref == "refs/stash":', 'if not ref.startswith("refs/heads/"):'),
    ("unpushed: git maintenance's prefetch refs are read as local work", '("refs/remotes/", "refs/prefetch/")', '("refs/remotes/",)'),
    ("unpushed: a repository given twice is read twice", "    if key in seen:\n        return []", "    if False:\n        return []"),
    ("unpushed: a submodule's main worktree is taken to be its git folder", "                if first and present:", "                if False:"),
    ("unpushed: a tag's line does not say what it cannot tell", 'lines.append(f"unpushed\\t{top}\\t{ref}\\t{counted[commit]} commit(s) on no remote branch{note}; "', 'lines.append(f"unpushed\\t{top}\\t{ref}\\t{counted[commit]} commit(s) on no remote{note}"'),
    ("unpushed: a detached HEAD is compared with remotes only", '"HEAD", "--not", "--remotes", "--branches", "--"', '"HEAD", "--not", "--remotes", "--"'),
    ("unpushed: the repository's untracked-files setting is obeyed", '"--porcelain", "--untracked-files=normal", *more', '"--porcelain", *more'),
    ("unpushed: stashes are ignored", "    if stashes:\n        lines.append", "    if False:\n        lines.append"),
    ("unpushed: a worktree whose folder is gone is read anyway", "        if not present:\n            lines.append", "        if False:\n            lines.append"),
    ("unpushed: nested repositories are not read", "        subs += nested_repositories(path)\n", ""),
    ("unpushed: git may take locks and rewrite the index", 'GIT_ENV = {"GIT_OPTIONAL_LOCKS": "0", "GIT_NO_LAZY_FETCH": "1"}', "GIT_ENV = {}"),
    ("unpushed: the exit code is always 0", "    return 1 if lines else 0", "    return 0"),
    ("branches: paths are read from the folder that was given, not from the top of the checkout", "top = out.strip() if code == 0 and out.strip() else repo", "top = repo"),
    ("branches: a path that holds a newline is sent as two paths", 'return [] if any(b"\\n" in path or path.endswith(b"\\r") for path in paths) else paths', "return paths"),
    ("unpushed: a repository whose git folder is kept elsewhere stops the run", "if code != 0 and in_main_worktree(repo):", "if False:"),
    ("secrets: a marker that lies across two chunks is missed", "tail = text[-READ_OVERLAP:]", 'tail = ""'),
    ("branches: nested repositories in the worktree are not read", "                for sub in nested_repositories(path):", "                for sub in []:"),
    ("branches: merge commits are not looked at", "        if not on_remote and merges:", "        if False:"),
    ("branches: every head counts as on a remote", '        on_remote = bool(git(repo, "branch", "-r", "--contains", ref).strip())', "        on_remote = True"),
    ("branches: no head counts as on a remote", '        on_remote = bool(git(repo, "branch", "-r", "--contains", ref).strip())', "        on_remote = False"),
    ("branches: a dirty tree is not a reason to keep", "                if changed:\n                    reasons.append", "                if False:\n                    reasons.append"),
    ("branches: a base on no remote is accepted", '    if not git(repo, "branch", "-r", "--contains", base).strip():', "    if False:"),
    ("branches: the main worktree's branch can be removable", "            if is_main:", "            if False:"),
    ("branches: ignored files are not counted", "                ignored = len(lines) - len(changed)", "                ignored = 0"),
    ("boxes: any fence line closes a fence", "            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence):", "            if m:"),
    ("boxes: HTML comments are not skipped", '        if m and "-->" not in line[m.end():]:\n            comment = True', '        if m and "-->" not in line[m.end():]:\n            comment = False'),
    ("boxes: a comment marker anywhere in a line opens a comment", 'COMMENT_OPEN = re.compile(r"^[ \\t]*<!--")', 'COMMENT_OPEN = re.compile(r"^.*<!--")'),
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
    ("secrets: tracked files are listed", "if path in tracked_in[here] or os.path.islink(path)", "if os.path.islink(path)"),
    ("secrets: a subfolder of a repository forgets what is tracked", "tracked_in[here] = tracked_in.get(os.path.dirname(here), set())", "tracked_in[here] = set()"),
    ("secrets: only the first chunk of a file is read", 'for chunk in iter(lambda: f.read(READ_CHUNK), b""):', "for chunk in [f.read(READ_CHUNK)]:"),
    ("secrets: a folder that cannot be listed is skipped silently", "os.walk(root, onerror=unreadable)", "os.walk(root)"),
    ("secrets: symbolic links are followed", " or os.path.islink(path) or not", " or not"),
    ("secrets: a file that cannot be read is not said", 'why.append("it could not be read")', "pass"),
    ("branches: a branch stopped in a rebase or a bisect reads as checked out nowhere", "        if name in midway:", "        if False:"),
    ("branches: a bisect is not looked for", ', ("bisect", "BISECT_START")):', "):"),
    ("secrets: names are matched with their case", "why, lowered = [], name.lower()", "why, lowered = [], name"),
    ("secrets: example files and public keys are listed", 'NOT_SECRET_NAMES = [".env.example", ".env.sample", ".env.template", "*.pub"]', "NOT_SECRET_NAMES = []"),
    ("secrets: file contents are not read", "                why += [label for label, _ in SECRET_MARKERS if label in seen]", "                pass"),
    ("processes: a folder whose name starts the same counts as inside", "return any(path == r or path.startswith(r + os.sep) for r in roots)", "return any(path.startswith(r) for r in roots)"),
    ("processes: a longer folder name in a command counts as a match", 're.escape(spelling) + r"(?![\\w.-])", command', "re.escape(spelling), command"),
    ("processes: the pid is read only when it comes first", 'if rest[0] == "--descendants-of":', 'if rest[0] == "--descendants-of" and not folders:'),
    ("boxes: an indented comment is not seen", 'COMMENT_OPEN = re.compile(r"^[ \\t]*<!--")', 'COMMENT_OPEN = re.compile(r"^<!--")'),
    ("processes: a folder is named only before a slash, a space, or the end", ' + r"(?![\\w.-])", command', ' + r"(?=$|[/\\s])", command'),
    ("processes: an lsof that fails reads as no working directories", "    if os.getpid() not in dirs:", "    if False:"),
    ("processes: this process's ancestors are listed", "if p not in mine and row[0] != os.getpid()", "if p != os.getpid() and row[0] != os.getpid()"),
    ("processes: only the resolved path is looked for in commands", "spellings.update({os.path.abspath(d), os.path.realpath(d)})", "spellings.update({os.path.realpath(d)})"),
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
    ("branches: the bare name is compared, so a tag can win", "holder(repo, base, ref, ahead, scan) if ahead", "holder(repo, base, name, ahead, scan) if ahead"),
    ("branches: the merges are made in the repository itself, under its settings", "            made, env = apart(repo, folder)\n", "            made, env = repo, {**os.environ, **GIT_ENV}\n"),
    ("branches: settings given in the environment reach the merges", "    env = {name: value for name, value in os.environ.items() if not name.startswith(\"GIT_\") or name == \"GIT_EXEC_PATH\"}\n", "    env = dict(os.environ)\n"),
    ("branches: the user's .gitconfig reaches the merges", "env.update(GIT_ENV, HOME=folder, ", "env.update(GIT_ENV, "),
    ("branches: the user's XDG configuration reaches the merges", "HOME=folder, XDG_CONFIG_HOME=folder, ", "HOME=folder, "),
    ("branches: a merge that changes the tree counts as changing nothing", "        return built == tree, \"\"\n", "        return True, \"\"\n"),
    ("branches: a merge with conflicts counts as one git could not make", "    if code == 1 and OBJECT_ID.match(built):", "    if False:"),
    ("branches: a merge git could not make, with the exit code of a conflict, counts as a conflict", "    if code == 1 and OBJECT_ID.match(built):", "    if code == 1:"),
    ("branches: git's complaint about a merge it could not make is dropped", "    return False, (err.splitlines() or [f\"git merge-tree exited {code}\"])[0]\n", "    return False, \"\"\n"),
    ("branches: a temporary repository that cannot be made is an error for every branch", "        except Failed as e:\n            return None, f\"{ahead} commit(s) that could not be compared with {base} ({e})\"\n", "        except Failed:\n            raise\n"),
    ("branches: only base's newest commit is tried", "        for commit, its_tree in tried[:scan]:", "        for commit, its_tree in []:"),
    ("branches: the scan tries one commit past its limit", "        for commit, its_tree in tried[:scan]:", "        for commit, its_tree in tried[:scan + 1]:"),
    ("branches: a scan that stopped at its limit does not say so", "    if len(tried) > scan:", "    if False:"),
    ("branches: a scan that tried every commit says it stopped early", "    if len(tried) > scan:", "    if len(tried) >= scan:"),
    ("branches: base's commits are tried whatever they change", "tried = mainline(top, f\"{fork}..{base}\", changed_paths(top, fork, ref))", "tried = mainline(top, f\"{fork}..{base}\", [])"),
    ("branches: base's side branches are walked too", "\"rev-list\", \"--first-parent\", \"--reverse\"", "\"rev-list\", \"--reverse\""),
    ("branches: base's commits are tried newest first", "\"--first-parent\", \"--reverse\", ", "\"--first-parent\", "),
    ("branches: a path is read as a pattern", "[\"git\", \"--literal-pathspecs\", \"-C\", repo, *args]", "[\"git\", \"-C\", repo, *args]"),
    ("branches: past 200 paths, the wrong part of each path is asked about", "paths = sorted({path.split(b\"/\", 1)[0] for path in paths})", "paths = sorted({path.split(b\"/\", 1)[-1] for path in paths})"),
    ("branches: every path is asked about, however many", "    if len(paths) > PATHS_ASKED:", "    if False:"),
    ("branches: a commit with a message and no change is not looked for", "    if empty:\n", "    if False:\n"),
    ("branches: commits that add up to no change are compared", "    if tree[fork] == tree[ref]:", "    if False:"),
    ("branches: a history the base does not share is compared", "    if code != 0 or not out.strip():\n        return None, f\"{ahead} commit(s) on a history", "    if False:\n        return None, f\"{ahead} commit(s) on a history"),
    ("branches: --scan takes a word for its number", "if at + 1 == len(args) or not re.fullmatch(r\"[0-9]+\", args[at + 1]):", "if at + 1 == len(args):"),
    ("unpushed and branches: a git folder listed as the main worktree fails with git's words alone", "    if code != 0 and git_try(path, \"rev-parse\", \"--is-inside-work-tree\")[1].strip() == \"false\":", "    if False:"),
    ("boxes: a comment marker four or more spaces in is taken for code", "COMMENT_OPEN = re.compile(r\"^[ \\t]*<!--\")", "COMMENT_OPEN = re.compile(r\"^ {0,3}<!--\")"),
    ("boxes: a comment marker a tab in is not seen", "COMMENT_OPEN = re.compile(r\"^[ \\t]*<!--\")", "COMMENT_OPEN = re.compile(r\"^ *<!--\")"),
    ("processes: a longer path that ends with the folder counts as a match", "if not glued.startswith(\"/\") or os.path.normpath(\"/\" + (glued + spelling).lstrip(\"/\")) == spelling:", "if True:"),
    ("processes: a doubled slash before the folder is taken for a longer path", "os.path.normpath(\"/\" + (glued + spelling).lstrip(\"/\")) == spelling", "os.path.normpath(glued + spelling) == spelling"),
    ("processes: a .. before the folder is not followed", "os.path.normpath(\"/\" + (glued + spelling).lstrip(\"/\")) == spelling", "\"/\" + (glued + spelling).lstrip(\"/\") == spelling"),
    ("processes: a URL's host is taken for a folder", "        if glued.startswith(\"//\") and before[:len(before) - len(glued)].endswith(\":\"):", "        if False:"),
    ("processes: a URL's path before the folder is dropped", "            glued = glued[2:].partition(\"/\")[1] + glued[2:].partition(\"/\")[2]\n", "            glued = \"\"\n"),
    ("processes: a path glued to an option is taken for a longer path", "PATH_BEFORE = re.compile(r\"[\\w./-]*\\Z\")", "PATH_BEFORE = re.compile(r\"\\S*\\Z\")"),
    ("processes: descendants of a pid that is not running are looked for", "    if ancestor is not None and not running(table.get(ancestor)):", "    if False:"),
    ("boxes: a form feed ends a line", "for line in (raw[:-1] if raw.endswith(\"\\r\") else raw for raw in body.split(\"\\n\")):", "for line in body.splitlines():"),
    ("boxes: a carriage return before the newline is kept", "(raw[:-1] if raw.endswith(\"\\r\") else raw for raw in body.split(\"\\n\"))", "(raw for raw in body.split(\"\\n\"))"),
    ("main: a failure prints no verdict line", '        print(f"VERDICT: error ({e})")\n', ""),
]


LIVE = set()   # the process groups of the tests that are running now
LIVE_LOCK = threading.Lock()
STOPPING = threading.Event()
STARTING = False   # the main thread is between starting a test and noting its process group


class Interrupted(Exception):
    pass


def stop_group(pgid):
    try:
        os.killpg(pgid, signal.SIGKILL)   # whatever the test left behind, and nothing else
    except (ProcessLookupError, PermissionError):
        pass


def interrupted(signum, _frame):
    # This runs in the main thread, which may be holding LIVE_LOCK, so it takes no lock: it
    # marks the run as ending and unwinds, and main() stops the tests. It does not unwind
    # while a test is being started, which would leave that test running with nothing to stop
    # it: run_test() unwinds as soon as the test is noted.
    if not STOPPING.is_set():
        STOPPING.set()
        if not STARTING:
            raise Interrupted()


def unlock(folder):
    """Make readable again what a stopped test had locked: its own trap does not run on SIGKILL."""
    for at, dirs, files in os.walk(folder):   # top-down, so a folder is opened before it is walked into
        for name in dirs + files:
            path = os.path.join(at, name)
            if not os.path.islink(path) and not os.access(path, os.R_OK):
                os.chmod(path, 0o700 if os.path.isdir(path) else 0o600)


def stop_all():
    with LIVE_LOCK:   # a test starts under this lock and only while the run is not ending
        for pgid in LIVE:
            stop_group(pgid)


def run_test(script, test, scratch):
    """(exit code or None if it hung, FAIL lines, the folder it ran in) for one copy of the script."""
    d = tempfile.mkdtemp(prefix="mut.", dir=scratch)
    for rel, text in ((SCRIPT, script), (TEST, test)):
        os.makedirs(os.path.dirname(os.path.join(d, rel)))
        with open(os.path.join(d, rel), "w") as f:
            f.write(text)
    os.mkdir(os.path.join(d, "tmp"))
    # The signals are not blocked for this: a test started with them blocked would inherit
    # that, and could not stop its own processes.
    global STARTING
    in_main = threading.current_thread() is threading.main_thread()   # where a signal's handler runs
    with LIVE_LOCK:
        if STOPPING.is_set():
            raise Interrupted()
        STARTING = in_main
        try:
            proc = subprocess.Popen(["bash", os.path.join(d, TEST)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                    stdin=subprocess.DEVNULL, text=True, start_new_session=True,
                                    env={**os.environ, "TMPDIR": os.path.join(d, "tmp")})
            LIVE.add(proc.pid)
        finally:
            STARTING = False
    try:
        if STOPPING.is_set():
            raise Interrupted()
        out, _ = proc.communicate(timeout=TIMEOUT)
        code = proc.returncode
    except subprocess.TimeoutExpired:
        out, code = "", None
    finally:
        stop_group(proc.pid)
        unlock(os.path.join(d, "tmp"))
    if code is None:
        proc.communicate()
    with LIVE_LOCK:
        LIVE.discard(proc.pid)
    return code, [l for l in out.splitlines() if l.startswith("FAIL")], d


def try_one(label, old, new, script, test, scratch):
    if script.count(old) != 1:
        return "STALE", label, f"its text occurs {script.count(old)} time(s) in {SCRIPT}"
    code, fails, d = run_test(script.replace(old, new), test, scratch)
    if code is None:
        return "HUNG", label, f"the test did not finish in {TIMEOUT}s"
    if code == 0:
        return "MISSED", label, d
    return "CAUGHT", label, fails[0][:120] if fails else f"the test exited {code}"


def main(argv):
    global TIMEOUT
    jobs, only, args = 4, [], argv[1:]
    while args:
        if args[0] == "--jobs" and len(args) > 1 and args[1].isdigit() and int(args[1]) > 0:
            jobs, args = int(args[1]), args[2:]
        elif args[0] == "--timeout" and len(args) > 1 and args[1].isdigit() and int(args[1]) > 0:
            TIMEOUT, args = int(args[1]), args[2:]
        elif args[0] == "--only" and len(args) > 1:
            only, args = only + [args[1]], args[2:]
        else:
            sys.stderr.write(__doc__.split("\n\n", 1)[1])
            print("VERDICT: error (usage)")
            return 3
    chosen = [m for m in MUTATIONS if not only or any(text in m[0] for text in only)]
    if not chosen:
        print(f"VERDICT: error (no mutation's label contains any of {only!r})")
        return 3
    script = open(os.path.join(ROOT, SCRIPT)).read()
    test = open(os.path.join(ROOT, TEST)).read()
    scratch = tempfile.mkdtemp(prefix="mutate-close-check.")
    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGINT, interrupted)
    try:
        return mutate(chosen, script, test, scratch, jobs)
    except Interrupted:
        stop_all()
        unlock(scratch)
        print("VERDICT: error (interrupted)", flush=True)
        os._exit(3)   # worker threads may still be reading from the tests that were just stopped


def mutate(chosen, script, test, scratch, jobs):
    code, fails, d = run_test(script, test, scratch)
    if code != 0:
        why = "did not finish" if code is None else f"exited {code}" + (f": {fails[0][:120]}" if fails else "")
        print(f"VERDICT: error (the test fails on the unchanged script, in {d}: it {why})")
        return 3
    counts = {"CAUGHT": 0, "MISSED": 0, "HUNG": 0, "STALE": 0}
    # No `with`: leaving one on an interrupt would wait for every running test to finish.
    pool = concurrent.futures.ThreadPoolExecutor(max_workers=jobs)
    for state, label, detail in pool.map(lambda m: try_one(*m, script, test, scratch), chosen):
        counts[state] += 1
        print(f"{state}\t{label}\t{detail}", flush=True)
    pool.shutdown()
    if counts["MISSED"] or counts["HUNG"] or counts["STALE"]:
        print(f"VERDICT: {counts['MISSED']} missed, {counts['HUNG']} hung, {counts['STALE']} stale")
        return 1
    print(f"VERDICT: all {counts['CAUGHT']} mutations caught")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
