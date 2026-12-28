#!/usr/bin/env python3
"""close-check.py: the questions the wrap-up skill asks that a command can answer.

Usage:
  close-check.py unpushed REPO...
      Per repository, per worktree of it, and per repository nested in it
      (a submodule, or a clone committed as a gitlink):
      commits on no remote branch (under any local ref: a branch, a tag, a
      rescue ref, and a detached HEAD), uncommitted paths, stashes, and a
      worktree whose folder is gone. A tag that was pushed by itself, with
      no remote branch holding its commit, is listed too: the remote's
      branches are all that is compared.
      Exit 0 when there are none, 1 when something is only on this disk.
  close-check.py branches REPO BASE BRANCH...
      Per local branch, `removable`, or `keep` with the reason. A branch is
      kept when it is checked out in the repository's main worktree; when
      its worktree holds uncommitted paths, or a nested repository with
      work of its own, or cannot be read; when it is stopped in the middle
      of a rebase or a bisect; and when its head is on no remote and either
      a commit of it is not on BASE by patch, or it holds a merge commit
      that BASE lacks. Patches are compared byte for byte, so a rebase
      counts as landing and a change of indentation does not; a commit with
      a message and no change has no patch, and counts as not on BASE. BASE
      must itself be on a remote (origin/main, not main). It removes
      nothing. Exit 0.
  close-check.py boxes OWNER/REPO PR...
      Unticked test-plan boxes in each pull request's description (needs gh).
      A box inside a comment is skipped when the comment opens a line,
      indented or not; a comment that opens after a list marker (`- <!--`)
      is not taken for one, and a box inside it is listed.
      Exit 0 when there are none, 1 when some are owed.
  close-check.py ledger FILE...
      Unticked boxes, and lines marked carried, parked, open, later,
      deferred, todo, tbd, blocked, pending, waiting, or unverified, with
      file and line, for reading. Ticked boxes are skipped. Exit 0.
  close-check.py secrets DIR...
      Files under each DIR that are named like a secret (.env, *.key,
      id_rsa, credentials) or hold a private-key header or a common token
      prefix, and folders that could not be listed, for reading. Files git
      tracks are skipped, and symbolic links are not followed. It prints the
      path and what matched, never the value. It is a list, not a search
      that can come back empty-handed with authority: a secret in an
      ordinary file in an unusual format is not on it. Every other file is
      read whole, at minutes of processor time for each gigabyte: give it
      the session's own folders, not a home folder. Exit 0.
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
import tempfile
import time

MARKER = r"(?:[-*+]|\d{1,9}[.)])"   # the list markers tick-test-plan.py counts as boxes
MARKS = re.compile(r"\b(carried|parked|open|later|deferred|todo|tbd|blocked|pending|waiting|unverified)\b", re.IGNORECASE)
UNTICKED = re.compile(rf"^[ \t]*{MARKER} \[ \] (.*)$")
TICKED = re.compile(rf"^[ \t]*{MARKER} \[[xX]\] ")
# A backtick fence's opening line holds no further backtick: "```a``` text" is a code span.
FENCE_OPEN = re.compile(r"^[ \t]*(`{3,}(?=[^`]*$)|~{3,})")
FENCE_CLOSE = re.compile(r"^[ \t]*(`{3,}|~{3,})[ \t]*$")
# A comment hides the lines after it only as a block that opens a line, indented or not. One
# that opens after a list marker on the same line is not taken for one, so a box inside it is
# listed: a hidden box that is listed costs a look, and a visible box that is hidden is a
# check nobody ran.
COMMENT_OPEN = re.compile(r"^[ \t]*<!--")
PATH_TAIL = re.compile(r"/[\w.-]*\Z")

# Compared with the file's name in lower case.
SECRET_NAMES = [".env", ".env.*", ".envrc", "*.key", "*.p12", "*.pfx", ".netrc", ".npmrc", ".pypirc",
                "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "credentials", "credentials.*", "credentials*.json"]
NOT_SECRET_NAMES = [".env.example", ".env.sample", ".env.template", "*.pub"]
SECRET_MARKERS = [
    ("a private-key header", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("a GitHub token prefix", re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,})")),
    ("an Anthropic key prefix", re.compile(r"\bsk-ant-[A-Za-z0-9_-]{20,}")),
    ("an OpenAI key prefix", re.compile(r"\bsk-proj-[A-Za-z0-9_-]{20,}")),
    ("an AWS access key id", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b")),
    ("a Slack token prefix", re.compile(r"\bxox[baprs]-[A-Za-z0-9-]{10,}")),
    ("a Stripe live key prefix", re.compile(r"\b[sr]k_live_[A-Za-z0-9]{16,}")),
    ("a Google API key prefix", re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")),
]
READ_CHUNK = 1024 * 1024
READ_OVERLAP = 256   # longer than any marker, so one that straddles two chunks is still seen

# No lock is taken and no object is fetched: this script promises to change nothing,
# and another session may be in the middle of something in the same repository.
GIT_ENV = {"GIT_OPTIONAL_LOCKS": "0", "GIT_NO_LAZY_FETCH": "1"}


class Failed(Exception):
    pass


def run(cmd, env=None, stdin=None):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, errors="replace", env=env, input=stdin)
    except FileNotFoundError:
        raise Failed(f"{cmd[0]} is not installed")
    return p.returncode, p.stdout, p.stderr.strip()


def git_try(repo, *args, stdin=None):
    return run(["git", "-C", repo, *args], env={**os.environ, **GIT_ENV}, stdin=stdin)


def git(repo, *args):
    code, out, err = git_try(repo, *args)
    if code != 0:
        raise Failed(f"git {' '.join(args)} failed in {repo}: {err}")
    return out


def in_main_worktree(folder):
    code, out, _ = git_try(folder, "rev-parse", "--git-dir", "--git-common-dir")
    dirs = [os.path.realpath(os.path.join(folder, d)) for d in out.splitlines()]
    return code == 0 and len(dirs) == 2 and dirs[0] == dirs[1]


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
                path, present = entry["path"], os.path.isdir(entry["path"])
                if first and present:
                    # For a submodule git lists its git folder (.git/modules/x), not its checkout,
                    # and for a repository made with --separate-git-dir it lists that folder,
                    # which cannot say where its checkout is. The folder that was given can,
                    # when it is that checkout.
                    code, out, _ = git_try(path, "rev-parse", "--show-toplevel")
                    if code != 0 and in_main_worktree(repo):
                        code, out, _ = git_try(repo, "rev-parse", "--show-toplevel")
                    path = out.strip() if code == 0 and out.strip() else path
                found.append((path, entry["branch"], present, first))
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
    """What is only on this disk in one repository, as lines to print. A repository already in seen gives none."""
    bare = git(repo, "rev-parse", "--is-bare-repository").strip() == "true"
    top = os.path.abspath(repo) if bare else git(repo, "rev-parse", "--show-toplevel").strip()
    key = os.path.realpath(os.path.join(repo, git(repo, "rev-parse", "--git-common-dir").strip()))
    if key in seen:
        return []
    seen.add(key)
    lines = []
    note = "" if git(top, "remote").split() else " (this repository has no remote)"
    refs = []
    fields = "%(refname)%09%(objectname)%09%(objecttype)%09%(*objectname)%09%(*objecttype)"
    for line in git(top, "for-each-ref", f"--format={fields}").splitlines():
        ref, sha, kind, peeled_sha, peeled_kind = (line.split("\t") + [""] * 4)[:5]
        # refs/prefetch is git maintenance's own copy of the remotes, not local work.
        if ref.startswith(("refs/remotes/", "refs/prefetch/")) or ref == "refs/stash":
            continue
        commit = sha if kind == "commit" else peeled_sha if peeled_kind == "commit" else None
        if commit:
            refs.append((ref, commit))
    # One walk says which tips are on no remote branch; only those are counted, one by one.
    ahead = set()
    if refs:
        tips = "".join(f"{c}\n" for c in sorted({c for _, c in refs}))
        code, out, err = git_try(top, "rev-list", "--stdin", "--not", "--remotes", stdin=tips)
        if code != 0:
            raise Failed(f"git rev-list failed in {top}: {err}")
        ahead = set(out.split())
    counted = {}
    for ref, commit in refs:
        if commit not in ahead:
            continue
        if commit not in counted:
            counted[commit] = int(git(top, "rev-list", "--count", commit, "--not", "--remotes", "--").strip())
        if ref.startswith("refs/heads/"):
            lines.append(f"unpushed\t{top}\tbranch {ref[len('refs/heads/'):]}\t{counted[commit]} commit(s) on no remote{note}")
        elif ref.startswith("refs/tags/"):
            lines.append(f"unpushed\t{top}\t{ref}\t{counted[commit]} commit(s) on no remote branch{note}; "
                         "a tag pushed by itself is not seen here, and `git ls-remote --tags` says whether it was")
        else:
            lines.append(f"unpushed\t{top}\t{ref}\t{counted[commit]} commit(s) on no remote{note}")
    subs = []
    for path, branch, present, _ in worktrees(top):
        if not present:
            lines.append(f"missing worktree\t{path}\t{branch or 'detached HEAD'}\tits folder is gone; `git worktree prune` forgets it")
            continue
        if branch is None:
            code, out, _ = git_try(path, "rev-list", "--count", "HEAD", "--not", "--remotes", "--branches", "--")
            if code == 0 and int(out.strip()):
                lines.append(f"unpushed\t{path}\tdetached HEAD\t{int(out.strip())} commit(s) on no remote or branch{note}")
        changed = status(path)
        if changed:
            lines.append(f"uncommitted\t{path}\t{branch or 'detached HEAD'}\t{len(changed)} path(s)")
        subs += nested_repositories(path)
    stashes = [] if bare else [l for l in git(top, "stash", "list").splitlines() if l]   # a bare repository has no stash
    if stashes:
        lines.append(f"stash\t{top}\t-\t{len(stashes)} stash(es)")
    for sub in subs:
        lines += unpushed_in(sub, seen)
    return lines


def cmd_unpushed(repos):
    if not repos:
        raise Failed("unpushed needs at least one repository")
    seen, lines = set(), []
    for repo in repos:
        lines += unpushed_in(repo, seen)
    for line in lines:
        print(line)
    print(f"VERDICT: {'clean' if not lines else f'{len(lines)} item(s) only on this disk'}")
    return 1 if lines else 0


# The options keep the user's git configuration out of the patch (colour, an external diff, how
# a submodule's change or a rename is shown): a patch that `git patch-id` cannot read gets no
# id, and the same change must read the same on every machine.
PATCH_LOG = ["log", "-p", "--no-merges", "--no-color", "--find-renames", "--no-ext-diff", "--no-textconv",
             "--ignore-submodules=none", "--submodule=short", "--full-diff", "--format=commit %H", "--stdin"]


def patch_ids(repo, span, paths=()):
    """{commit: patch id} for the non-merge commits of span that touch one of paths (every
    commit when there are none), or None when this git has no `patch-id --verbatim`.

    The patch goes from one git to the other as bytes. Read as text on the way, two different
    bytes that are not UTF-8 would compare equal, and so would two line endings. The span and
    the paths go in on standard input, where a long list of them has no limit.
    """
    env = {**os.environ, **GIT_ENV}
    with tempfile.TemporaryFile() as asked, tempfile.TemporaryFile() as complaint:
        asked.write(b"\n".join([os.fsencode(span), b"--", *paths, b""]))
        asked.seek(0)
        try:
            # log.follow=true would turn a single path into --follow, which git refuses here.
            log = subprocess.Popen(["git", "-c", "log.follow=false", "--literal-pathspecs", "-C", repo, *PATCH_LOG],
                                   stdin=asked, stdout=subprocess.PIPE, stderr=complaint, env=env)
            ids = subprocess.Popen(["git", "-C", repo, "patch-id", "--verbatim"],
                                   stdin=log.stdout, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env)
        except FileNotFoundError:
            raise Failed("git is not installed")
        log.stdout.close()
        out = ids.communicate()[0]
        log.wait()
        if ids.returncode != 0:
            return None   # a git older than 2.39 has no --verbatim
        if log.returncode != 0:
            complaint.seek(0)
            raise Failed(f"git log -p {span} failed in {repo}: {complaint.read().decode('utf-8', 'replace').strip()}")
    return {words[1]: words[0] for words in (l.split() for l in out.decode("ascii", "replace").splitlines()) if len(words) == 2}


def touched(repo, span):
    """The paths the non-merge commits of span change, as bytes, or [] when one of them cannot
    be sent a line at a time (it holds a newline, or ends in a carriage return)."""
    try:
        p = subprocess.run(["git", "-C", repo, "log", "--no-merges", "--no-renames", "--ignore-submodules=none",
                            "--format=", "--name-only", "-z", span, "--"], capture_output=True, env={**os.environ, **GIT_ENV})
    except FileNotFoundError:
        raise Failed("git is not installed")
    if p.returncode != 0:
        raise Failed(f"git log --name-only {span} failed in {repo}: {p.stderr.decode('utf-8', 'replace').strip()}")
    paths = sorted({path for path in p.stdout.split(b"\0") if path})
    return [] if any(b"\n" in path or path.endswith(b"\r") for path in paths) else paths


def unlanded(repo, base, ref):
    """(commits of ref whose change base lacks, whether whitespace was compared).

    `git cherry` would do, but it ignores whitespace, and a change of indentation is a change.
    A commit that gets no patch id (one with a message and no change) is not known to have
    landed, so it is counted.
    """
    commits = git(repo, "rev-list", "--no-merges", f"{base}..{ref}", "--").split()
    if not commits:
        return [], True
    # Git prints paths from the top of the checkout and reads them from where it runs, so the
    # two must be the same folder. A bare repository has no checkout, and is its own top.
    code, out, _ = git_try(repo, "rev-parse", "--show-toplevel")
    top = out.strip() if code == 0 and out.strip() else repo
    mine = patch_ids(top, f"{base}..{ref}")
    # Of base's side, only the commits that touch what the branch touched are read: a landed
    # patch touches the same paths, and reading every patch of a base far ahead takes minutes.
    theirs = patch_ids(top, f"{ref}..{base}", touched(top, f"{base}..{ref}")) if mine else {}
    if mine is None or theirs is None:
        return [l[2:] for l in git(repo, "cherry", base, ref).splitlines() if l.startswith("+")], False
    landed = set(theirs.values())
    return [commit for commit in commits if mine.get(commit) not in landed], True


def cmd_branches(args):
    if len(args) < 3:
        raise Failed("branches needs REPO BASE BRANCH...")
    repo, base, names = args[0], args[1], args[2:]
    git(repo, "rev-parse", "--verify", "--quiet", base + "^{commit}")
    if not git(repo, "branch", "-r", "--contains", base).strip():
        raise Failed(f"{base} is on no remote, so landing on it proves nothing; give a remote branch such as origin/main")
    trees = worktrees(repo)
    where = {branch: (path, present, is_main) for path, branch, present, is_main in trees if branch}
    # A worktree stopped in a rebase or a bisect reads as detached, and its branch as checked
    # out nowhere. Git writes the branch's name down: in full for a rebase, short for a bisect.
    midway = {}
    for path, branch, present, _ in trees:
        if branch is not None or not present:
            continue
        for what, note in (("rebase", "rebase-merge/head-name"), ("rebase", "rebase-apply/head-name"), ("bisect", "BISECT_START")):
            code, out, _ = git_try(path, "rev-parse", "--git-path", note)
            marker = os.path.join(path, out.strip()) if code == 0 and out.strip() else ""
            if os.path.isfile(marker):
                head = open(marker).read().strip()
                midway[head[len("refs/heads/"):] if head.startswith("refs/heads/") else head] = (what, path)
    removable = 0
    for name in names:
        ref = f"refs/heads/{name}"   # the full ref: a tag of the same name would win a bare one
        code, _, _ = git_try(repo, "rev-parse", "--verify", "--quiet", ref)
        if code != 0:
            print(f"keep\t{name}\tno such local branch")
            continue
        reasons, ignored = [], 0
        if name in midway:
            reasons.append(f"it is in the middle of a {midway[name][0]} in {midway[name][1]}")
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
                for sub in nested_repositories(path):
                    held = unpushed_in(sub, set())
                    if held:
                        reasons.append(f"{len(held)} item(s) only on this disk in the nested repository {sub}")
        # Patches are compared, so commits that landed by a rebase count as landed.
        # Merge commits have no patch to compare, and a merge can hold changes of its own.
        left, exact = unlanded(repo, base, ref)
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
            extra += "" if exact else "; whitespace was not compared, since this git has no `patch-id --verbatim`"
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
        # A comment hides the lines after it only as a block, which opens at the start of a line.
        # One mentioned inside a sentence, or inside a code span, hides nothing.
        m = COMMENT_OPEN.match(line)
        if m and "-->" not in line[m.end():]:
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
    found, cache = [], {}

    def unreadable(error):
        found.append(f"unreadable\t{error.filename}\tthis folder could not be listed, so nothing in it was looked at")

    for d in dirs:
        if not os.path.isdir(d):
            raise Failed(f"{d} is not a directory")
        root, tracked_in = os.path.realpath(d), {}
        for here, subdirs, files in os.walk(root, onerror=unreadable):
            # Which files git tracks is asked once per repository, not once per folder.
            if here == root or ".git" in subdirs or ".git" in files:
                tracked_in[here] = tracked_files(here, cache)
            else:
                tracked_in[here] = tracked_in.get(os.path.dirname(here), set())
            subdirs[:] = sorted(s for s in subdirs if s != ".git")
            for name in sorted(files):
                path = os.path.join(here, name)
                if path in tracked_in[here] or os.path.islink(path) or not os.path.isfile(path):
                    continue
                why, lowered = [], name.lower()
                if any(fnmatch.fnmatchcase(lowered, p) for p in SECRET_NAMES) and not any(fnmatch.fnmatchcase(lowered, p) for p in NOT_SECRET_NAMES):
                    why.append("its name")
                seen, tail = set(), ""
                try:
                    with open(path, "rb") as f:
                        for chunk in iter(lambda: f.read(READ_CHUNK), b""):
                            text = tail + chunk.decode("latin-1")
                            seen.update(label for label, pattern in SECRET_MARKERS if pattern.search(text))
                            tail = text[-READ_OVERLAP:]
                except OSError:
                    why.append("it could not be read")
                why += [label for label, _ in SECRET_MARKERS if label in seen]
                if why:
                    found.append(f"secret-shaped\t{path}\t{', '.join(why)}")
    for line in found:
        print(line)
    print(f"VERDICT: {len(found)} file(s) or folder(s) to read")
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
    # lsof exits 1 when any pid on the list has gone, and still prints the rest. So its exit code
    # says nothing, and this process is put on the list: if its own directory does not come back,
    # lsof did not work.
    _, out, err = run(["lsof", "-a", "-d", "cwd", "-Fpn", "-p", ",".join(map(str, [os.getpid(), *pids]))])
    pid = None
    for line in out.splitlines():
        if line.startswith("p"):
            pid = int(line[1:])
        elif line.startswith("n") and pid is not None:
            dirs[pid] = line[1:]
    if os.getpid() not in dirs:
        raise Failed(f"lsof could not read working directories: {(err or out).splitlines()[0] if (err or out) else 'it printed nothing'}")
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


def names(command, spelling):
    """Whether a command line names the folder at spelling. The path must end there (/tmp/work
    is not named by /tmp/work2) and must not be the tail of a longer path (/srv/tmp/work).
    Anything else may come before it: an option it is glued to (-C/tmp/work), or a URL's
    scheme (file:///tmp/work). A relative path that ends the same (x/tmp/work) is taken for
    it: a process listed that does not belong costs a look, and one missed is never stopped.
    """
    for m in re.finditer(re.escape(spelling) + r"(?![\w.-])", command):
        before = command[:m.start()]
        if before.endswith("://") or not PATH_TAIL.search(before):
            return True
    return False


def cmd_processes(args):
    ancestor, folders, rest = None, [], list(args)
    while rest:   # the flag may come before the folders or after them
        if rest[0] == "--descendants-of":
            if len(rest) < 2 or not rest[1].isdigit():
                raise Failed("--descendants-of needs a pid")
            ancestor, rest = int(rest[1]), rest[2:]
        else:
            folders.append(rest.pop(0))
    if not folders and ancestor is None:
        raise Failed("processes needs a directory, or --descendants-of PID")
    roots, spellings = [], set()
    for d in folders:
        if not os.path.isdir(d):
            raise Failed(f"{d} is not a directory")
        roots.append(os.path.realpath(d))
        # A command line names the folder as it was typed, which may be through a symlink
        # (/tmp on macOS), so both spellings are looked for.
        spellings.update({os.path.abspath(d), os.path.realpath(d)})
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
        if any(names(command, spelling) for spelling in spellings):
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
