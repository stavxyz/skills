#!/usr/bin/env python3
"""close-check.py: the questions the close-out skill asks that a command can answer.

Usage:
  close-check.py unpushed REPO...
      Per repository and per worktree of it: commits on no remote (by branch,
      and for a detached HEAD), uncommitted paths, and stashes.
      Exit 0 when there are none, 1 when something is only on this disk.
  close-check.py branches REPO BASE BRANCH...
      Per branch: `removable` when its tree is clean (or it is checked out
      nowhere) and its commits are on BASE, by patch, or its head is on a
      remote; otherwise `keep`, with the reason. It removes nothing. Exit 0.
  close-check.py boxes OWNER/REPO PR...
      Unticked test-plan boxes in each pull request's description (needs gh).
      Exit 0 when there are none, 1 when some are owed.
  close-check.py ledger FILE...
      Lines marked carried, parked, open, later, deferred, todo, or
      unverified, with file and line, for reading. Ticked boxes are skipped.
      Exit 0.
  close-check.py processes [--descendants-of PID] DIR...
      Processes whose working directory or command line is under a DIR, or
      that descend from PID: pid, start time, memory, parent, directory, and
      command. This process and its own ancestors are never listed.
      Exit 0 when there are none, 1 when some are running.
  close-check.py stop PID START
      Stop one process, only if PID's start time is still START as
      `processes` printed it, so a pid that has been reused is left alone.
      Exit 0 when it has gone, 1 when it was refused or is still running.

Every subcommand ends its stdout with one `VERDICT:` line. Exit 3 is a usage
error or a command (git, gh, ps) that could not be run. Nothing here deletes,
pushes, fetches, or edits; `stop` sends SIGTERM to the one process named.
Fetch before `unpushed` and `branches`: they read the remote refs as they are.
"""
import json
import os
import re
import signal
import subprocess
import sys
import time

MARKS = re.compile(r"\b(carried|parked|open|later|deferred|todo|unverified)\b", re.IGNORECASE)
UNTICKED = re.compile(r"^\s*[-*+] \[ \] (.*)$")
TICKED = re.compile(r"^\s*[-*+] \[[xX]\] ")
FENCE = re.compile(r"^\s*(```|~~~)")


class Failed(Exception):
    pass


def run(cmd, env=None):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, env=env)
    except FileNotFoundError:
        raise Failed(f"{cmd[0]} is not installed")
    return p.returncode, p.stdout, p.stderr.strip()


def git(repo, *args):
    code, out, err = run(["git", "-C", repo, *args])
    if code != 0:
        raise Failed(f"git {' '.join(args)} failed in {repo}: {err}")
    return out


def worktrees(repo):
    """[(path, branch or None)] for a repository's worktrees, the main one first."""
    found, path = [], None
    for line in git(repo, "worktree", "list", "--porcelain").splitlines() + [""]:
        if line.startswith("worktree "):
            path, branch = line[len("worktree "):], None
        elif line.startswith("branch refs/heads/"):
            branch = line[len("branch refs/heads/"):]
        elif not line and path:
            found.append((path, branch))
            path = None
    return found


def dirty(path):
    return [l for l in git(path, "status", "--porcelain").splitlines() if l]


def cmd_unpushed(repos):
    if not repos:
        raise Failed("unpushed needs at least one repository")
    open_items = 0
    for repo in repos:
        top = git(repo, "rev-parse", "--show-toplevel").strip()
        remotes = git(top, "remote").split()
        note = "" if remotes else " (this repository has no remote)"
        for ref in git(top, "for-each-ref", "--format=%(refname:short)", "refs/heads").splitlines():
            n = int(git(top, "rev-list", "--count", ref, "--not", "--remotes").strip())
            if n:
                open_items += 1
                print(f"unpushed\t{top}\tbranch {ref}\t{n} commit(s) on no remote{note}")
        for path, branch in worktrees(top):
            if branch is None:
                n = int(git(path, "rev-list", "--count", "HEAD", "--not", "--remotes", "--branches").strip())
                if n:
                    open_items += 1
                    print(f"unpushed\t{path}\tdetached HEAD\t{n} commit(s) on no remote or branch{note}")
            changed = dirty(path)
            if changed:
                open_items += 1
                print(f"uncommitted\t{path}\t{branch or 'detached HEAD'}\t{len(changed)} path(s)")
        stashes = [l for l in git(top, "stash", "list").splitlines() if l]
        if stashes:
            open_items += 1
            print(f"stash\t{top}\t-\t{len(stashes)} stash(es)")
    print(f"VERDICT: {'clean' if not open_items else f'{open_items} item(s) only on this disk'}")
    return 1 if open_items else 0


def cmd_branches(args):
    if len(args) < 3:
        raise Failed("branches needs REPO BASE BRANCH...")
    repo, base, names = args[0], args[1], args[2:]
    git(repo, "rev-parse", "--verify", "--quiet", base + "^{commit}")
    where = {branch: path for path, branch in worktrees(repo) if branch}
    removable = 0
    for name in names:
        code, _, _ = run(["git", "-C", repo, "rev-parse", "--verify", "--quiet", f"refs/heads/{name}"])
        if code != 0:
            print(f"keep\t{name}\tno such local branch")
            continue
        reasons = []
        if name in where:
            changed = dirty(where[name])
            if changed:
                reasons.append(f"{len(changed)} uncommitted path(s) in {where[name]}")
        # `git cherry` compares patches, so commits that landed by a rebase count as landed.
        left = [l for l in git(repo, "cherry", base, name).splitlines() if l.startswith("+")]
        on_remote = bool(git(repo, "branch", "-r", "--contains", name).strip())
        if left and not on_remote:
            reasons.append(f"{len(left)} commit(s) not on {base} by patch, and its head is on no remote")
        if reasons:
            print(f"keep\t{name}\t{'; '.join(reasons)}")
        else:
            removable += 1
            how = f"all commits on {base}" if not left else "head is on a remote"
            at = f"; checked out, clean, in {where[name]}" if name in where else ""
            print(f"removable\t{name}\t{how}{at}")
    print(f"VERDICT: {removable} removable, {len(names) - removable} to keep")
    return 0


def cmd_boxes(args):
    if len(args) < 2 or "/" not in args[0]:
        raise Failed("boxes needs OWNER/REPO PR...")
    owed = 0
    for pr in args[1:]:
        code, out, err = run(["gh", "pr", "view", pr, "--json", "body,state"], env={**os.environ, "GH_REPO": args[0]})
        if code != 0:
            raise Failed(f"gh could not read pull request {pr} of {args[0]}: {err}")
        try:
            data = json.loads(out)
        except ValueError:
            raise Failed(f"gh's answer for pull request {pr} of {args[0]} was not JSON")
        fenced = False
        for line in (data.get("body") or "").splitlines():
            if FENCE.match(line):
                fenced = not fenced
            m = None if fenced else UNTICKED.match(line)
            if m:
                owed += 1
                print(f"unticked\t#{pr} ({data.get('state', '?').lower()})\t{m.group(1)}")
    print(f"VERDICT: {'clean' if not owed else f'{owed} unticked box(es)'}")
    return 1 if owed else 0


def cmd_ledger(files):
    if not files:
        raise Failed("ledger needs at least one file")
    found = 0
    for path in files:
        try:
            lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
        except OSError as e:
            raise Failed(f"cannot read {path}: {e.strerror}")
        for number, line in enumerate(lines, 1):
            if MARKS.search(line) and not TICKED.match(line):
                found += 1
                print(f"{path}:{number}\t{line.strip()}")
    print(f"VERDICT: {found} line(s) to read")
    return 0


def process_table():
    """{pid: (ppid, rss_kb, start, command)} for every process ps will show."""
    code, out, err = run(["ps", "-axww", "-o", "pid=,ppid=,rss=,lstart=,command="],
                         env={**os.environ, "LC_ALL": "C"})
    if code != 0:
        raise Failed(f"ps failed: {err}")
    table = {}
    for line in out.splitlines():
        parts = line.split(None, 8)   # pid ppid rss, five words of start time, the command
        if len(parts) == 9 and parts[0].isdigit():
            table[int(parts[0])] = (int(parts[1]), int(parts[2]), " ".join(parts[3:8]), parts[8])
    return table


def working_dirs(pids):
    """{pid: cwd} where it can be read: /proc on Linux, lsof elsewhere."""
    dirs = {}
    if os.path.isdir("/proc/self"):
        for pid in pids:
            try:
                dirs[pid] = os.readlink(f"/proc/{pid}/cwd")
            except OSError:
                pass
        return dirs
    try:
        code, out, _ = run(["lsof", "-a", "-d", "cwd", "-Fpn", "-p", ",".join(map(str, pids))])
    except Failed:
        return dirs
    pid = None
    for line in out.splitlines():
        if line.startswith("p"):
            pid = int(line[1:])
        elif line.startswith("n") and pid is not None:
            dirs[pid] = line[1:]
    return dirs


def own_line(table):
    """This process and its ancestors: never listed, never stopped."""
    mine, pid = set(), os.getpid()
    while pid in table and pid not in mine:
        mine.add(pid)
        pid = table[pid][0]
    mine.add(os.getpid())
    return mine


def under(path, roots):
    return any(path == r or path.startswith(r + os.sep) for r in roots)


def cmd_processes(args):
    ancestor = None
    if args[:1] == ["--descendants-of"]:
        if len(args) < 2 or not args[1].isdigit():
            raise Failed("--descendants-of needs a pid")
        ancestor, args = int(args[1]), args[2:]
    if not args and ancestor is None:
        raise Failed("processes needs a directory, or --descendants-of PID")
    roots = []
    for d in args:
        if not os.path.isdir(d):
            raise Failed(f"{d} is not a directory")
        roots.append(os.path.realpath(d))
    table = process_table()
    mine = own_line(table)
    dirs = working_dirs([p for p in table if p not in mine])
    rows = []
    for pid, (ppid, rss, start, command) in sorted(table.items()):
        if pid in mine:
            continue
        why = []
        cwd = dirs.get(pid, "")
        if cwd and under(os.path.realpath(cwd), roots):
            why.append("cwd")
        if any(r in command for r in roots):
            why.append("command")
        up, seen = ppid, set()
        while ancestor is not None and up in table and up not in seen:
            if up == ancestor:
                why.append("descendant")
                break
            seen.add(up)
            up = table[up][0]
        if why:
            orphan = " orphan" if ppid == 1 else ""
            rows.append(f"{pid}\t{start}\t{rss // 1024}MB\tppid {ppid}{orphan}\t{'+'.join(why)}\t{cwd or '?'}\t{command[:200]}")
    for row in rows:
        print(row)
    print(f"VERDICT: {'clean' if not rows else f'{len(rows)} process(es) running'}")
    return 1 if rows else 0


def cmd_stop(args):
    if len(args) != 2 or not args[0].isdigit():
        raise Failed("stop needs PID and START, as `processes` printed them")
    pid, start = int(args[0]), " ".join(args[1].split())
    table = process_table()
    if pid not in table:
        print(f"VERDICT: gone (pid {pid} is not running)")
        return 0
    if pid in own_line(table) or pid <= 1:
        print(f"VERDICT: refused (pid {pid} is this process or one of its ancestors)")
        return 1
    if table[pid][2] != start:
        print(f"VERDICT: refused (pid {pid} started {table[pid][2]}, not {start}: the pid was reused)")
        return 1
    os.kill(pid, signal.SIGTERM)
    for _ in range(30):
        time.sleep(0.1)
        now = process_table().get(pid)
        if now is None or now[2] != start:
            print(f"VERDICT: stopped (pid {pid})")
            return 0
    print(f"VERDICT: still running (pid {pid} did not exit on SIGTERM; it was sent nothing stronger)")
    return 1


COMMANDS = {"unpushed": cmd_unpushed, "branches": cmd_branches, "boxes": cmd_boxes,
            "ledger": cmd_ledger, "processes": cmd_processes, "stop": cmd_stop}


def main(argv):
    if len(argv) < 2 or argv[1] not in COMMANDS:
        sys.stderr.write(__doc__.split("\n\n", 1)[1].split("\n\nEvery subcommand")[0] + "\n")
        print("VERDICT: error (usage)")
        return 3
    try:
        return COMMANDS[argv[1]](argv[2:])
    except Failed as e:
        sys.stderr.write(f"close-check: {e}\n")
        print(f"VERDICT: error ({e})")
        return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv))
