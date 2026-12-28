#!/usr/bin/env python3
"""close-check.py: the questions the wrap-up skill asks that a command can answer.

Usage:
  close-check.py unpushed REPO...
      Per repository, per worktree of it, and per repository nested in it
      (a submodule, or a clone committed as a gitlink):
      commits on no remote (under any local ref: a branch, a tag, a rescue
      ref, and a detached HEAD), uncommitted paths, stashes, and a worktree
      whose folder is gone.
      Exit 0 when there are none, 1 when something is only on this disk.
  close-check.py branches REPO BASE BRANCH...
      Per local branch: `removable` when its tree is clean (or it is checked
      out nowhere) and either its head is on a remote, or every commit of it
      is on BASE by patch and it holds no merge commit that BASE lacks;
      otherwise `keep`, with the reason. The branch checked out in the
      repository's main worktree is always `keep`. BASE must itself be on a
      remote (origin/main, not main). It removes nothing. Exit 0.
  close-check.py boxes OWNER/REPO PR...
      Unticked test-plan boxes in each pull request's description (needs gh).
      Exit 0 when there are none, 1 when some are owed.
  close-check.py ledger FILE...
      Unticked boxes, and lines marked carried, parked, open, later,
      deferred, todo, tbd, blocked, pending, waiting, or unverified, with
      file and line, for reading. Ticked boxes are skipped. Exit 0.
  close-check.py secrets DIR...
      Files under each DIR that are named like a secret (.env, *.pem, *.key,
      id_rsa, credentials*.json) or hold a private-key header or a common
      token prefix, for reading. Files git tracks are skipped. It prints the
      path and what matched, never the value. Exit 0.
  close-check.py processes [--descendants-of PID] DIR...
      Processes whose working directory or command line is under a DIR, or
      that descend from PID: pid, start time, memory, parent, directory, and
      command. This process, its ancestors, and its own children are never
      listed. Run it bare: the other commands of a pipeline it is part of
      descend from the same PID and would be listed.
      Exit 0 when there are none, 1 when some are running.
  close-check.py stop PID START
      Stop one process, only if PID's start time is still START as
      `processes` printed it, so a pid that has been reused is left alone.
      Exit 0 when it has gone, 1 when it was refused or is still running.

Every subcommand ends its stdout with one `VERDICT:` line. Exit 3 is a usage
error or a command (git, gh, ps, lsof) that could not be run. Nothing here
deletes, pushes, fetches, or edits; `stop` sends SIGTERM to the one process
named. `unpushed` and `branches` read the remote refs as they are, so run
`git fetch --prune` on every remote first: without --prune, a branch deleted
on the remote still reads as pushed. `processes` and `stop` need a ps that
takes `-axww -o` (macOS and procps on Linux do; BusyBox does not) and, where
there is no /proc, lsof.
"""
import fnmatch
import json
import os
import re
import signal
import subprocess
import sys
import time

MARKER = r"(?:[-*+]|\d{1,9}[.)])"   # the list markers tick-test-plan.py counts as boxes
MARKS = re.compile(r"\b(carried|parked|open|later|deferred|todo|tbd|blocked|pending|waiting|unverified)\b", re.IGNORECASE)
UNTICKED = re.compile(rf"^[ \t]*{MARKER} \[ \] (.*)$")
TICKED = re.compile(rf"^[ \t]*{MARKER} \[[xX]\] ")
# A backtick fence's opening line holds no further backtick: "```a``` text" is a code span.
FENCE_OPEN = re.compile(r"^[ \t]*(`{3,}(?=[^`]*$)|~{3,})")
FENCE_CLOSE = re.compile(r"^[ \t]*(`{3,}|~{3,})[ \t]*$")

SECRET_NAMES = [".env", ".env.*", "*.pem", "*.key", "*.p12", "*.pfx", ".netrc",
                "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "credentials*.json"]
NOT_SECRET_NAMES = [".env.example", ".env.sample", ".env.template", "*.pub"]
SECRET_MARKERS = [
    ("a private-key header", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("a GitHub token prefix", re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,})")),
    ("an Anthropic key prefix", re.compile(r"\bsk-ant-[A-Za-z0-9_-]{20,}")),
    ("an AWS access key id", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("a Slack token prefix", re.compile(r"\bxox[baprs]-[A-Za-z0-9-]{10,}")),
    ("a Stripe live key prefix", re.compile(r"\b[sr]k_live_[A-Za-z0-9]{16,}")),
    ("a Google API key prefix", re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")),
]
READ_LIMIT = 1024 * 1024

# No lock is taken and no object is fetched: this script promises to change nothing,
# and another session may be in the middle of something in the same repository.
GIT_ENV = {"GIT_OPTIONAL_LOCKS": "0", "GIT_NO_LAZY_FETCH": "1"}


class Failed(Exception):
    pass


def run(cmd, env=None):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, errors="replace", env=env)
    except FileNotFoundError:
        raise Failed(f"{cmd[0]} is not installed")
    return p.returncode, p.stdout, p.stderr.strip()


def git_try(repo, *args):
    return run(["git", "-C", repo, *args], env={**os.environ, **GIT_ENV})


def git(repo, *args):
    code, out, err = git_try(repo, *args)
    if code != 0:
        raise Failed(f"git {' '.join(args)} failed in {repo}: {err}")
    return out


def worktrees(repo):
    """[(path, branch or None, present, is_main)] for a repository's worktrees; a bare entry is left out."""
    found, entry, first = [], None, True
    for line in git(repo, "worktree", "list", "--porcelain").splitlines() + [""]:
        if line.startswith("worktree "):
            entry = {"path": line[len("worktree "):], "branch": None, "bare": False}
        elif entry is not None and line.startswith("branch refs/heads/"):
            entry["branch"] = line[len("branch refs/heads/"):]
        elif entry is not None and line == "bare":
            entry["bare"] = True
        elif not line and entry is not None:
            if not entry["bare"]:
                found.append((entry["path"], entry["branch"], os.path.isdir(entry["path"]), first))
            entry, first = None, False   # git lists the main worktree first
    return found


def status(path, *more):
    # --untracked-files is explicit because status.showUntrackedFiles=no would hide new files.
    return [l for l in git(path, "status", "--porcelain", "--untracked-files=normal", *more).splitlines() if l]


def nested_repositories(path):
    """Checked-out repositories the checkout at path records as gitlinks: submodules, and
    clones that were committed without a .gitmodules entry."""
    found = []
    for entry in git(path, "ls-files", "--stage", "-z").split("\0"):
        meta, _, name = entry.partition("\t")
        if meta.startswith("160000 ") and os.path.exists(os.path.join(path, name, ".git")):
            found.append(os.path.join(path, name))
    return found


def unpushed_in(repo, seen):
    """Print what is only on this disk in one repository; return the number of items."""
    bare = git(repo, "rev-parse", "--is-bare-repository").strip() == "true"
    top = os.path.abspath(repo) if bare else git(repo, "rev-parse", "--show-toplevel").strip()
    if top in seen:
        return 0
    seen.add(top)
    items = 0
    note = "" if git(top, "remote").split() else " (this repository has no remote)"
    counted = {}
    refs = git(top, "for-each-ref", "--format=%(refname)%09%(objectname)%09%(objecttype)%09%(*objecttype)").splitlines()
    for line in refs:
        ref, sha, kind, peeled = (line.split("\t") + ["", "", ""])[:4]
        if ref.startswith("refs/remotes/") or ref == "refs/stash" or "commit" not in (kind, peeled):
            continue
        if sha not in counted:
            counted[sha] = int(git(top, "rev-list", "--count", ref, "--not", "--remotes", "--").strip())
        if counted[sha]:
            items += 1
            name = f"branch {ref[len('refs/heads/'):]}" if ref.startswith("refs/heads/") else ref
            print(f"unpushed\t{top}\t{name}\t{counted[sha]} commit(s) on no remote{note}")
    subs = []
    for path, branch, present, _ in worktrees(top):
        if not present:
            items += 1
            print(f"missing worktree\t{path}\t{branch or 'detached HEAD'}\tits folder is gone; `git worktree prune` forgets it")
            continue
        if branch is None:
            code, out, _ = git_try(path, "rev-list", "--count", "HEAD", "--not", "--remotes", "--branches", "--")
            if code == 0 and int(out.strip()):
                items += 1
                print(f"unpushed\t{path}\tdetached HEAD\t{int(out.strip())} commit(s) on no remote or branch{note}")
        changed = status(path)
        if changed:
            items += 1
            print(f"uncommitted\t{path}\t{branch or 'detached HEAD'}\t{len(changed)} path(s)")
        subs += nested_repositories(path)
    stashes = [] if bare else [l for l in git(top, "stash", "list").splitlines() if l]   # a bare repository has no stash
    if stashes:
        items += 1
        print(f"stash\t{top}\t-\t{len(stashes)} stash(es)")
    for sub in subs:
        items += unpushed_in(sub, seen)
    return items


def cmd_unpushed(repos):
    if not repos:
        raise Failed("unpushed needs at least one repository")
    seen, items = set(), 0
    for repo in repos:
        items += unpushed_in(repo, seen)
    print(f"VERDICT: {'clean' if not items else f'{items} item(s) only on this disk'}")
    return 1 if items else 0


def cmd_branches(args):
    if len(args) < 3:
        raise Failed("branches needs REPO BASE BRANCH...")
    repo, base, names = args[0], args[1], args[2:]
    git(repo, "rev-parse", "--verify", "--quiet", base + "^{commit}")
    if not git(repo, "branch", "-r", "--contains", base).strip():
        raise Failed(f"{base} is on no remote, so landing on it proves nothing; give a remote branch such as origin/main")
    where = {branch: (path, present, is_main) for path, branch, present, is_main in worktrees(repo) if branch}
    removable = 0
    for name in names:
        ref = f"refs/heads/{name}"   # the full ref: a tag of the same name would win a bare one
        code, _, _ = git_try(repo, "rev-parse", "--verify", "--quiet", ref)
        if code != 0:
            print(f"keep\t{name}\tno such local branch")
            continue
        reasons, ignored = [], 0
        if name in where:
            path, present, is_main = where[name]
            if is_main:
                reasons.append("it is checked out in the repository's main worktree")
            if not present:
                reasons.append(f"its worktree folder {path} is gone, so its tree cannot be read")
            else:
                lines = status(path, "--ignored")
                changed = [l for l in lines if not l.startswith("!!")]
                ignored = len(lines) - len(changed)
                if changed:
                    reasons.append(f"{len(changed)} uncommitted path(s) in {path}")
        # `git cherry` compares patches, so commits that landed by a rebase count as landed.
        # It leaves merge commits out, and a merge can hold changes of its own.
        left = [l for l in git(repo, "cherry", base, ref).splitlines() if l.startswith("+")]
        merges = int(git(repo, "rev-list", "--count", "--merges", f"{base}..{ref}", "--").strip())
        on_remote = bool(git(repo, "branch", "-r", "--contains", ref).strip())
        if not on_remote and left:
            reasons.append(f"{len(left)} commit(s) not on {base} by patch, and its head is on no remote")
        if not on_remote and merges:
            reasons.append(f"{merges} merge commit(s) that {base} lacks, which may hold changes of their own, and its head is on no remote")
        if reasons:
            print(f"keep\t{name}\t{'; '.join(reasons)}")
        else:
            removable += 1
            how = "head is on a remote" if on_remote and (left or merges) else f"all commits on {base}"
            at = f"; checked out, clean, in {where[name][0]}" if name in where else ""
            extra = f"; {ignored} ignored path(s) there would go with it" if ignored else ""
            print(f"removable\t{name}\t{how}{at}{extra}")
    print(f"VERDICT: {removable} removable, {len(names) - removable} to keep")
    return 0


def unticked_boxes(body):
    """The text of each unticked box outside fenced code and HTML comments."""
    found, fence, comment = [], None, False
    for line in body.splitlines():
        if comment:
            comment = "-->" not in line
            continue
        if fence is not None:
            m = FENCE_CLOSE.match(line)
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence):
                fence = None
            continue
        m = FENCE_OPEN.match(line)
        if m:
            fence = m.group(1)
            continue
        m = UNTICKED.match(line)
        if m:
            found.append(m.group(1))
        opened = line.rfind("<!--")
        if opened != -1 and "-->" not in line[opened:]:
            comment = True
    return found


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
        for text in unticked_boxes(data.get("body") or ""):
            owed += 1
            print(f"unticked\t#{pr} ({data.get('state', '?').lower()})\t{text}")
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
            if (MARKS.search(line) or UNTICKED.match(line)) and not TICKED.match(line):
                found += 1
                print(f"{path}:{number}\t{line.strip()}")
    print(f"VERDICT: {found} line(s) to read")
    return 0


def tracked_files(directory, cache):
    """Absolute paths of the files git tracks in the repository that holds directory."""
    code, out, _ = git_try(directory, "rev-parse", "--show-toplevel")
    if code != 0:
        return set()
    top = out.strip()
    if top not in cache:
        code, out, _ = git_try(top, "ls-files", "-z")
        cache[top] = {os.path.join(top, f) for f in out.split("\0") if f} if code == 0 else set()
    return cache[top]


def cmd_secrets(dirs):
    if not dirs:
        raise Failed("secrets needs at least one directory")
    found, cache = 0, {}
    for d in dirs:
        if not os.path.isdir(d):
            raise Failed(f"{d} is not a directory")
        for here, subdirs, files in os.walk(os.path.realpath(d)):
            subdirs[:] = sorted(s for s in subdirs if s != ".git")
            tracked = tracked_files(here, cache)
            for name in sorted(files):
                path = os.path.join(here, name)
                if path in tracked or os.path.islink(path) or not os.path.isfile(path):
                    continue
                why = []
                if any(fnmatch.fnmatch(name, p) for p in SECRET_NAMES) and not any(fnmatch.fnmatch(name, p) for p in NOT_SECRET_NAMES):
                    why.append("its name")
                try:
                    with open(path, "rb") as f:
                        text = f.read(READ_LIMIT).decode("latin-1")
                except OSError:
                    text = ""
                    why.append("it could not be read")
                why += [label for label, pattern in SECRET_MARKERS if pattern.search(text)]
                if why:
                    found += 1
                    print(f"secret-shaped\t{path}\t{', '.join(why)}")
    print(f"VERDICT: {found} file(s) to read")
    return 0


def process_table():
    """{pid: (ppid, rss_kb, start, command, state)} for every process ps will show."""
    code, out, err = run(["ps", "-axww", "-o", "pid=,ppid=,rss=,stat=,lstart=,command="],
                         env={**os.environ, "LC_ALL": "C"})
    if code != 0:
        raise Failed(f"ps failed: {err}")
    table = {}
    for line in out.splitlines():
        parts = line.split(None, 9)   # pid ppid rss state, five words of start time, the command
        if len(parts) >= 9 and parts[0].isdigit():
            table[int(parts[0])] = (int(parts[1]), int(parts[2]), " ".join(parts[4:9]),
                                    parts[9] if len(parts) == 10 else "", parts[3])
    return table


def running(row):
    return row is not None and not row[4].startswith("Z")   # a zombie has exited and waits to be reaped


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
    # lsof exits 1 when any pid on the list has gone, and still prints the rest.
    _, out, _ = run(["lsof", "-a", "-d", "cwd", "-Fpn", "-p", ",".join(map(str, pids))])
    pid = None
    for line in out.splitlines():
        if line.startswith("p"):
            pid = int(line[1:])
        elif line.startswith("n") and pid is not None:
            dirs[pid] = line[1:]
    return dirs


def own_line(table):
    """This process and its ancestors: never listed, never stopped."""
    mine, pid = {os.getpid()}, os.getpid()
    while pid in table and table[pid][0] not in mine:
        pid = table[pid][0]
        mine.add(pid)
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
    roots, named = [], []
    for d in args:
        if not os.path.isdir(d):
            raise Failed(f"{d} is not a directory")
        roots.append(os.path.realpath(d))
        # A command line names the folder as it was typed, which may be through a symlink
        # (/tmp on macOS), so both spellings are looked for. The folder's name must end
        # there: "work" is not named by "work2".
        for spelling in {os.path.abspath(d), os.path.realpath(d)}:
            named.append(re.compile(re.escape(spelling) + r"(?=$|[/\s\"':])"))
    table = process_table()
    mine = own_line(table)
    candidates = [p for p, row in table.items() if p not in mine and row[0] != os.getpid() and running(row)]
    dirs = working_dirs(candidates) if roots and candidates else {}
    rows = []
    for pid in sorted(candidates):
        ppid, rss, start, command, _ = table[pid]
        why = []
        cwd = dirs.get(pid, "")
        if cwd and under(os.path.realpath(cwd), roots):
            why.append("cwd")
        if any(p.search(command) for p in named):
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
    if not running(table.get(pid)):
        print(f"VERDICT: gone (pid {pid} is not running)")
        return 0
    if pid in own_line(table) or pid <= 1:
        print(f"VERDICT: refused (pid {pid} is this process or one of its ancestors)")
        return 1
    if table[pid][2] != start:
        print(f"VERDICT: refused (pid {pid} started {table[pid][2]}, not {start}: the pid was reused)")
        return 1
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        print(f"VERDICT: gone (pid {pid} exited before it was signalled)")
        return 0
    except PermissionError:
        print(f"VERDICT: refused (pid {pid} belongs to another user)")
        return 1
    for _ in range(30):
        time.sleep(0.1)
        now = process_table().get(pid)
        if not running(now) or now[2] != start:
            print(f"VERDICT: stopped (pid {pid})")
            return 0
    print(f"VERDICT: still running (pid {pid} did not exit on SIGTERM; it was sent nothing stronger)")
    return 1


COMMANDS = {"unpushed": cmd_unpushed, "branches": cmd_branches, "boxes": cmd_boxes, "ledger": cmd_ledger,
            "secrets": cmd_secrets, "processes": cmd_processes, "stop": cmd_stop}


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
