#!/usr/bin/env python3
"""close-check.py: the questions the wrap-up skill asks that a command can answer.

Usage:
  close-check.py unpushed REPO...
      Per repository, per worktree of it, and per repository nested in it
      (a submodule, or a clone committed as a gitlink):
      commits on no remote branch (under any local ref: a branch, a tag, a
      rescue ref, and a detached HEAD), uncommitted paths, tracked paths
      in the checkout that are marked assume-unchanged or skip-worktree
      (git status shows no edit to one), stashes, and a worktree whose
      folder is gone. A tag that was pushed by itself, with no remote
      branch holding its commit, is listed too: the remote's branches are
      all that is compared.
      Exit 0 when there are none, 1 when something is only on this disk
      or a marked path is there to look at. Whether a marked path was
      edited is not looked into here: `marked` says.
  close-check.py marked WORKTREE...
      Per tracked path in each checkout that is marked assume-unchanged or
      skip-worktree and is in it: `edited`, `same`, or `could not tell`,
      with the checkout and the path. Git is asked for the path's status
      from a temporary copy of the index in which the path's entry is
      written again, with no mark and with no size or time recorded. Git
      then compares the file's content (`ie_modified` in git's
      `read-cache.c` says so of an entry that `update-index --cacheinfo`
      wrote): by size and time alone, an edit that keeps both reads as
      unedited. `edited` comes with the two letters `git status
      --porcelain` gives the path, and `could not tell` with git's
      complaint. A folder inside a checkout is answered for with the whole
      checkout. The checkout and its own index are left as they were, and
      what git stores while it answers goes to the temporary folder. What
      git does not count as a change reads as `same`: what a `clean` filter
      takes out of a file on its way into a commit, a line ending that the
      file's `text` attribute converts, and a change of mode where
      `core.fileMode` is false. Two git commands are run for each marked
      path. The temporary folder borrows the repository's objects, which
      makes a chain of borrowed object stores (`objects/info/alternates`)
      one longer. At the end of a chain of six, git no longer reads the
      farthest store, and a path whose check needs an object that only that
      store holds reads `could not tell`.
      Exit 0 when every marked path is the same, or there is none, and 1
      when one was edited or could not be told.
  close-check.py branches [--scan N] REPO BASE BRANCH...
      Per local branch, `removable`, or `keep` with the reason. A branch is
      kept when it is checked out in the repository's main worktree; when
      its worktree holds uncommitted paths, or a tracked path marked
      assume-unchanged or skip-worktree, or a nested repository with work
      or a marked path of its own, or cannot be read; when it is stopped in
      the middle of a rebase or a bisect; and when its head is on no remote
      and either no commit of BASE that was tried holds what it changes, or
      it holds a merge commit that BASE lacks.
      A commit holds what the branch changes when git can merge the branch
      into it cleanly and the merge changes nothing. The merge is made as
      work done since the branch forked, and again for each later commit
      of the branch's own, as work done since that commit's parent.
      BASE's newest commit is tried, then the commits on BASE's first-parent
      line that descend from where the branch forked, by any line of
      history, and change a file the branch changed (for a branch that
      changed more than 200 files, anything in the same top folders), oldest
      first, up to 200 of them (--scan N sets another limit, and a branch
      kept for that limit says so). So a branch that landed by a rebase or
      as one squashed commit is removable, also when BASE has changed the
      same lines since or has undone the work: the line names the commit
      that holds it. One whose change sits at another place in the file, or
      differs by its indentation or by one byte, is kept. So is one that
      landed and then took part of its work out again in a commit of its
      own. One that landed under another path, because BASE had renamed the
      file, is removable while BASE's newest commit has the work as the
      branch left it, and is kept once BASE has changed it again: the older
      commits that are tried are those that change the paths the branch
      changed, and the commit that holds the work is not one.
      What is compared is the branch's last state, at every place one of its
      commits changed. What it held in between is compared with nothing, and
      keeps the branch only in part. Kept: a commit with a message and no
      change; commits that add up to no change; a path the branch changed
      and then put back, also where BASE holds every commit of the branch
      one by one, as after a rebase; and a later commit that undoes part of
      an earlier one where BASE has changed the lines beside that place,
      since git cannot merge the two. A name the branch used only in
      between, for a file it moved more than once or added and then moved,
      is such a path: a move is not followed, since what git calls a rename
      may drop up to half of the file on the way. Not seen, and gone with
      the branch: lines it added
      and took out again, where BASE has that place as the branch left it;
      and the removal of lines that BASE has moved to another place or
      another file, which reads as landed, since BASE has them gone from the
      place the branch removed them from.
      A branch whose head is on no remote is also kept when this git
      cannot make the merge (its `git merge-tree` has no --write-tree or no
      --merge-base), with git's complaint as the reason.
      The merges are made in a temporary repository that reads this one's
      objects and none of its settings or the user's: a merge driver or a
      `merge` attribute can answer a merge with one side's lines, and the
      trees a merge builds would otherwise be written here. That makes a
      chain of borrowed object stores (`objects/info/alternates`) one
      longer. At the end of a chain of six, git no longer reads the
      farthest store, and a branch on no remote whose comparison needs an
      object that only that store holds is kept as one that could not be
      compared. History is read
      as it is stored, without this checkout's replace refs or grafts file.
      BASE must itself be on a remote (origin/main, not main). It removes
      nothing, and its merges add no object to the repository. Git may set
      the modification time of an object or pack that a merge finds already
      there, which only puts off when git prunes it. Exit 0.
  close-check.py boxes OWNER/REPO PR...
      Unticked test-plan boxes in each pull request's description (needs gh).
      A box inside a comment is skipped when the comment opens a line,
      indented or not, also four or more spaces in, where Markdown may read
      an indented code block and show the lines after it. A comment that
      opens after a list marker (`- <!--`) is not taken for one, and a box
      inside it is listed. A box behind a byte-order mark at the start of a
      line is listed, though GitHub shows it as a checkbox only behind a
      single mark on the first line of a description. A fence or a comment
      behind a mark opens only there too, and a fence behind one closes
      only there, as GitHub reads them (asked on 2026-12-30).
      Exit 0 when there are none, 1 when some are owed.
  close-check.py ledger FILE...
      Unticked boxes, and lines marked carried, parked, open, later,
      deferred, todo, tbd, blocked, pending, waiting, or unverified, with
      file and line, for reading. Ticked boxes are skipped. A file is read
      as UTF-8, and a byte-order mark at the start of a line is passed
      over. A file that holds a NUL byte is refused: one saved as UTF-16
      holds a NUL byte in each ASCII character, and would read as a file
      with nothing open. Exit 0, or 3 when a file is refused or cannot be
      read.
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
      command. A command line is searched for each DIR as it was given and
      as it resolves, also where it is written with a doubled slash, a `.`
      or a `..`, glued to an option, or followed by a bracket or a question
      mark. One that reaches a DIR through another symlink, writes it with
      an escaped space or as %20, writes it in a case that is neither the
      one given nor the one the filesystem holds, or respells the inside of
      a DIR whose name holds a space, is found only by its working
      directory. So is one that names a DIR whose path holds a character
      outside printable ASCII: ps is asked in the C locale, where it prints
      such a character in another form. Working directories are read from
      /proc, or with lsof where there is none. lsof is asked in the C
      locale, and what it prints for a working directory is compared with
      each DIR as lsof prints a name (checked against lsof 4.91, on macOS).
      It prints a control character as a caret and another character, so a
      process in a folder named with those two is also listed for a folder
      named with the control character in their place, and the other way
      round. U+001C is the exception: its other character is a backslash,
      which lsof doubles when it is the name's own and also puts before
      other characters. A folder named with U+001C and a `t` is printed as
      one named with a caret and a tab is, and a process in either is listed
      for both. A process whose directory lsof prints with a caret before a
      backslash is also listed for a folder named exactly as lsof printed
      it: one in a folder named with U+001C is listed for a folder named
      with a caret and a backslash, and not the other way round. The
      directory is shown as lsof printed it, with what follows a backslash
      read back, which after a caret may not be the folder's name.
      A DIR given in another case than the filesystem holds it in, or with
      an accented letter composed another way, is also looked for under the
      name the filesystem holds, where the system can say it (macOS);
      elsewhere, and for a DIR that may be neither entered nor listed,
      give DIR as it is stored, which on macOS is also not a path through
      /System/Volumes/Data. A PID that is not running is
      refused: what it started no longer descends from it. This process, its
      ancestors, and its own children are never listed. Run it bare: the
      other commands of a pipeline it is part of descend from the same PID
      and would be listed.
      Exit 0 when there are none, 1 when some are running.
  close-check.py stop PID START
      Stop one process, only if PID's start time is still START as
      `processes` printed it, so a pid that has been reused is left alone.
      Exit 0 when it has gone, 1 when it was refused or is still running.

Every subcommand ends its stdout with one `VERDICT:` line. Exit 3 is a usage
error, a command (git, gh, ps, lsof) that could not be run, or a file that
`ledger` could not read as text. Nothing here
deletes, pushes, fetches, or edits; `stop` sends SIGTERM to the one process
named. Git itself may still write in three cases. A merge that `branches` asks
for may set the modification time of an object the repository already holds
(`branches` says more). And in a checkout with a sparse index, git builds the
trees of what the index holds when it is asked to list the index file by
file, as `unpushed`, `branches`, and `marked` ask it to: it sets the
modification time of the trees the repository already has, and stores those
it lacks, which are the trees of what is staged, as a commit would. `marked`
has them stored in its temporary folder. And in a checkout with a split index,
git sets the modification time of the shared index file each time it reads
the index, as it does for `git status`: that time is how it knows the file is
still in use (git-update-index(1)).
`branches` and `marked` work in a temporary folder, which is removed when
they end, and also when HUP, INT, or TERM stops the script: it then ends
with no `VERDICT:` line, at 128 plus the signal's number, and a further one
of the three does nothing while it ends. `kill -9` leaves the folder under
the system temp folder. In a path or a name that is printed, a `?` stands
for a tab, a line break, or another control character, or for a byte that is
not text. In a line of a file that `ledger` prints, in a box's text that
`boxes` prints, and in a command line that `processes` prints, a `?` stands
for a control character other than a tab. An error message is put on one
line first: a run of spaces, tabs, and line breaks in it is one space, in a
path as anywhere else. A worktree whose path holds a line break is read by a
git whose `worktree list` takes -z; an older git cuts the path at the break.
Git is asked for its own words in English, whatever language the caller
reads: its advice is told from its complaint by the word `hint:`.
`unpushed` and `branches` read the remote refs as they are, so run
`git fetch --prune` on every remote first: without --prune, a branch deleted
on the remote still reads as pushed. `processes` and `stop` need a ps that
takes `-axww -o` (macOS and procps on Linux do; BusyBox does not) and, where
there is no /proc, lsof.
"""
import fcntl
import fnmatch
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

MARKER = r"(?:[-*+]|\d{1,9}[.)])"   # the list markers tick-test-plan.py counts as boxes
MARKS = re.compile(r"\b(carried|parked|open|later|deferred|todo|tbd|blocked|pending|waiting|unverified)\b", re.IGNORECASE)
UNTICKED = re.compile(rf"^[ \t]*{MARKER} \[ \] (.*)$")
TICKED = re.compile(rf"^[ \t]*{MARKER} \[[xX]\] ")
# A byte-order mark at the start of a line, as at the start of a file or where two files were
# joined, would hide the box that starts the line. GitHub's Markdown API (POST /markdown in
# gfm mode, asked on 2026-12-29 and 2026-12-30) drops one mark at the start of a text and
# reads every other as text: a box behind one is shown as text and not as a checkbox, a fence
# behind one is neither opened nor closed, and a comment behind one is not opened. (A comment
# that is open ends at `-->` anywhere in a line, behind a mark or not.) `boxes` lists such a
# box all the same, since a box listed for nothing costs a look, and opens and closes a fence
# or a comment only where that API does. (That a description's own page is rendered the same
# way is unverified.)
BOM = "\ufeff"
# A backtick fence's opening line holds no further backtick: "```a``` text" is a code span.
FENCE_OPEN = re.compile(r"^[ \t]*(`{3,}(?=[^`]*$)|~{3,})")
FENCE_CLOSE = re.compile(r"^[ \t]*(`{3,}|~{3,})[ \t]*$")
# A comment hides the lines after it only as a block that opens a line, indented or not. One
# that opens after a list marker on the same line is not taken for one, so a box inside it is
# listed: a hidden box that is listed costs a look, and a visible box that is hidden is a
# check nobody ran.
COMMENT_OPEN = re.compile(r"^[ \t]*<!--")
PATH_BEFORE = re.compile(r"[\w./-]*\Z")   # the path, if any, that a path in a command line is glued to
WORD_BREAK = re.compile(r"""[\s"'`<>|;&()=:,]+""")   # what ends one word of a command line and starts the next
WORD_END = ".?!]}"   # what can follow a path in a word without being part of it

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
# History is read as it is stored: a replace ref or a grafts file, which live in this
# checkout alone, can give a commit a tree or a parent that no remote knows of, and a
# branch would then read as landed on a base that does not hold it.
# Git is asked for its own words in English: its advice is told from its complaint by the
# word `hint:`, and a git with translations prints both in the language the caller reads.
GIT_ENV = {"GIT_OPTIONAL_LOCKS": "0", "GIT_NO_LAZY_FETCH": "1", "GIT_NO_REPLACE_OBJECTS": "1", "GIT_GRAFT_FILE": os.devnull,
           "LANGUAGE": "en"}


class Failed(Exception):
    """The question could not be answered. The message is one line, however many a command
    printed: it goes into a branch's line and into the verdict line. A run of spaces, tabs,
    and line breaks in it is one space. str.split() would take more for white space, a
    no-break space and the control characters U+001C to U+001F among them, and those are
    printed as they are in a path anywhere else: a control character as a `?`."""

    def __str__(self):
        return plain(re.sub(r"[ \t\r\n]+", " ", super().__str__()).strip(" "))


class Scratch(tempfile.TemporaryDirectory):
    """A temporary folder that is gone when its block ends, also when a signal arrives while
    it is being made or removed. HUP, INT, and TERM wait while it is made: one that arrived
    between the making of the folder and Python's note of it would end the script with the
    folder left behind. One that waited is handled once Python has the note, and the
    folder is removed there. `stopped` raises inside a removal, which leaves the rest of
    the folder, so the rest is removed here. A further signal does nothing by then.

    At two moments Python still prints a ResourceWarning as it ends, where its warnings are
    shown: a signal handled after the folder is made and before the block that uses it is
    entered, and one handled as the removal starts, before Python has dropped its note of
    the folder (Python 3.9.6 and 3.14.6, as run on 2026-12-29). At the first, Python also
    removes the folder as it ends. At the second, the folder has been removed here."""

    def __init__(self):
        held = signal.pthread_sigmask(signal.SIG_BLOCK, STOPS)
        try:
            super().__init__()
        finally:
            try:
                signal.pthread_sigmask(signal.SIG_SETMASK, held)
            except SystemExit:
                # A signal that waited is handled in that call, where no block has the
                # folder to leave yet. Left for Python to remove as it ends, the folder
                # would go too, with a ResourceWarning where warnings are shown. There is
                # no folder when it could not be made.
                if hasattr(self, "name"):
                    self.cleanup()
                raise

    def __exit__(self, *exc):
        try:
            self.cleanup()
        except SystemExit:
            shutil.rmtree(self.name, ignore_errors=True)
            raise


def plain(text):
    """text as one field of one line: a tab, a line break, or another control character in
    it is shown as `?`. A path may hold any of them. The control characters are U+0000 to
    U+001F and U+007F to U+009F: one of the last range can start an escape sequence on a
    terminal, as the escape character does."""
    return re.sub(r"[\x00-\x1f\x7f-\x9f]", "?", text)


def printable(text):
    """A line of a file, a box's text, or a command line, for printing: as `plain`, with
    its tabs as they are. A terminal obeys an escape sequence in what is printed, and one
    in a line could wipe out what comes before it on that line: a file's name and a line's
    number, or a pid and its start time."""
    return "\t".join(plain(part) for part in text.split("\t"))


def one_line(out):
    """The one line a command printed, as it printed it. A path may end in a space, or in a
    line break of its own, so only the line's end is taken off."""
    return out[:-1] if out.endswith("\n") else out


def complaint_of(stderr):
    """What a command complained of, without git's lines of advice. Git prints eight of them,
    before its complaint, whenever it reads the file GIT_GRAFT_FILE names."""
    # Cut at a line feed, and trimmed of spaces and line ends only: str.splitlines() and
    # str.strip() also take a character that a path in the complaint may hold, as U+2028.
    return "\n".join(line for line in stderr.split("\n") if not line.startswith("hint:")).strip(" \t\r\n")


def run(cmd, env=None, stdin=None):
    """(exit code, what the command printed, what it complained of). Both are decoded as a
    file's name is, so that a path a command prints is that path, whatever bytes it holds.
    Read as text, a carriage return in it becomes a line feed and a byte that is not UTF-8
    becomes a mark, and the path that results names another folder or none."""
    try:
        p = subprocess.run(cmd, capture_output=True, env=env, input=None if stdin is None else os.fsencode(stdin))
    except FileNotFoundError:
        raise Failed(f"{cmd[0]} is not installed")
    return p.returncode, os.fsdecode(p.stdout), complaint_of(os.fsdecode(p.stderr))


# Git in a repository is run without its file monitor. Git believes a monitor about what was
# edited, so one that reports no change hides an edit, and with core.fsmonitor=true git
# starts a daemon that outlives this check and watches a worktree that may be about to go.
GIT = ("git", "-c", "core.fsmonitor=false")
ELSEWHERE = []   # filled once: the variables that point git at a repository
SETTINGS = ("GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT")   # how `git -c` and a caller's environment hand git a setting


def git_env():
    """The environment for git in the repository a question names: the caller's, without the
    variables that say which repository, work tree, index, or objects to read (git lists
    them itself), and with GIT_ENV. Under a git hook those variables name the hook's
    repository, and a branch here would be answered for with the branch of that name there.
    Git's list also holds the two variables that carry settings given for one run. Those are
    kept: a caller that allows a repository owned by another user with safe.directory in its
    environment, as a container does, would otherwise be refused the repository."""
    if not ELSEWHERE:
        code, out, err = run(["git", "rev-parse", "--local-env-vars"],
                             env={**{name: value for name, value in os.environ.items() if not name.startswith("GIT_")},
                                  "LANGUAGE": GIT_ENV["LANGUAGE"]})
        if code != 0 or not out.split():
            raise Failed(f"git rev-parse --local-env-vars failed: {err}")
        ELSEWHERE.extend(name for name in out.split() if name not in SETTINGS)
    return {**{name: value for name, value in os.environ.items() if name not in ELSEWHERE}, **GIT_ENV}


def git_try(repo, *args, stdin=None):
    return run([*GIT, "-C", repo, *args], env=git_env(), stdin=stdin)


def git(repo, *args):
    code, out, err = git_try(repo, *args)
    if code != 0:
        raise Failed(f"git {' '.join(args)} failed in {repo}: {err}")
    return out


def in_main_worktree(folder):
    # Asked one at a time: either path may hold a line break, and two paths on one answer
    # could then not be told apart.
    said = [git_try(folder, "rev-parse", which) for which in ("--git-dir", "--git-common-dir")]
    dirs = [os.path.realpath(os.path.join(folder, one_line(out))) for _, out, _ in said]
    return all(code == 0 for code, _, _ in said) and dirs[0] == dirs[1]


def worktree_lines(repo):
    """What `git worktree list --porcelain` prints, a line at a time, with an empty one after
    each worktree. Asked with -z, a path comes as it is, a line break in it and all
    (git-worktree(1), under -z). A git that has no -z there is asked without it, and a path
    with a line break in it is then cut short at the break."""
    code, out, _ = git_try(repo, "worktree", "list", "--porcelain", "-z")
    if code == 0:
        return out.split("\0")
    return git(repo, "worktree", "list", "--porcelain").split("\n") + [""]


def worktrees(repo):
    """[(path, branch or None, present, is_main)] for a repository's worktrees; a bare entry is left out."""
    found, entry, first = [], None, True
    for line in worktree_lines(repo):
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
                    path = one_line(out) if code == 0 and one_line(out) else path   # else its git folder: status() says so
                found.append((path, entry["branch"], present, first))
            entry, first = None, False   # git lists the main worktree first
    return found


def status(path, *more):
    # Both options are explicit because the user's settings would hide paths: new files under
    # status.showUntrackedFiles=no, and a submodule under submodule.<name>.ignore.
    asked = ("status", "--porcelain", "--untracked-files=normal", "--ignore-submodules=none", *more)
    code, out, err = git_try(path, *asked)
    if code != 0 and git_try(path, "rev-parse", "--is-inside-work-tree")[1].strip() == "false":
        # Git lists the git folder of a repository made with --separate-git-dir as its main
        # worktree, and from a linked worktree nothing says where the checkout is.
        raise Failed(f"{path} is a git folder, not a checkout, so what is uncommitted in its checkout cannot be read;"
                     " give the main checkout of the repository")
    if code != 0:
        raise Failed(f"git status failed in {path}: {err}")
    # A line ends at a line feed and nowhere else: with core.quotePath off, git prints a name
    # as it is, and str.splitlines() would also break one at a character such as U+2028.
    return [l for l in out.split("\n") if l]


def marked_entries(path, env=None):
    """[(name, mode, object id)] for the tracked paths in the checkout at path that git is told
    not to look at, with `git update-index --assume-unchanged` or `--skip-worktree`, and that
    are in it, as the index records them. A path that is not in the checkout is left out,
    since a sparse checkout marks every file it leaves out. env names another index to read."""
    top, found = os.fsencode(path), []
    # `ls-files -v --stage` prints `[<tag> ]<mode> <object> <stage> <file>` (git-ls-files(1),
    # under OUTPUT), with a tab before the file. The tag is a lower-case letter for
    # assume-unchanged and S for skip-worktree.
    for entry in git_bytes(path, "ls-files", "-v", "--stage", "-z", env=env).split(b"\0"):
        if not entry:
            continue
        before, tab, name = entry.partition(b"\t")
        fields = before.split(b" ")
        if not tab or len(fields) != 4:
            raise Failed(f"git ls-files -v --stage printed an entry in {path} that is not a letter, a mode,"
                         " an object id, and a stage before a path")
        tag, mode, object_id, _ = fields
        if (tag == b"S" or tag.islower()) and os.path.lexists(os.path.join(top, name)):
            found.append((name, mode, object_id))
    return found


def unwatched(path):
    """The names of the marked paths in the checkout at path. `git status` shows no edit to
    one, and removing the worktree takes the edit with it. Whether one was edited is not
    looked into here: the mark is put on a file in order to edit it, and `marked` asks git."""
    return [name for name, _, _ in marked_entries(path)]


AS_NAMED = "core.precomposeUnicode=false"   # a name is looked up as the index holds it


def without_its_mark(top, env, name, mode, object_id):
    """("edited", the two letters of git's status), ("same", ""), or ("could not tell", git's
    complaint) for one marked path of the checkout at top, in the copy of the index that env
    names. The path's entry is written there again. An entry that `update-index --cacheinfo`
    wrote has no mark, and no size or time, so git compares the file's content with it."""
    try:
        # With core.ignoreStat set, git marks an entry it writes as one not to look at. With
        # core.splitIndex set, writing an index can add a shared index file to the git folder.
        # With index.sparse set, the copy can hold a folder outside a sparse checkout's cone as
        # one entry, and git then finds no entry for a file in it to write again. With
        # core.precomposeUnicode set, as `git init` sets it on macOS, git composes the name it
        # is given, and finds no entry for a name the index holds decomposed.
        git_bytes(top, "update-index", "--cacheinfo", b",".join([mode, object_id, name]), env=env,
                  settings=("core.ignoreStat=false", "core.splitIndex=false", "index.sparse=false", AS_NAMED))
        said = git_bytes(top, "status", "--porcelain", "-z", "--untracked-files=normal", "--ignore-submodules=none",
                         "--", name, env=env, settings=(AS_NAMED,))
    except Failed as e:
        return "could not tell", str(e)
    return ("edited", said[:2].decode("ascii", "replace")) if said else ("same", "")


def as_alternate(path):
    """path as one entry of GIT_ALTERNATE_OBJECT_DIRECTORIES, whose entries a colon divides,
    or as one line of a repository's objects/info/alternates. git(1): an entry that begins
    with a double quote is read as a C-style quoted path. Git reads a line of the file the
    same way, and a line break inside the quotes as part of the path (git 2.55.0, as run on
    2026-12-28; gitrepository-layout(5) says only "one pathname per line")."""
    return '"' + path.replace("\\", "\\\\").replace('"', '\\"') + '"' if ":" in path or "\n" in path else path


def marked_in(top):
    """[(name, "edited", "same", or "could not tell", and what goes with it)] for the marked
    paths of the checkout at top. Its index is copied to a temporary folder, the marked paths
    are read from that copy, and every write goes to that folder: the index entries, and
    the objects git stores. Git stores the trees of what is staged when it lists a sparse
    index file by file."""
    index = os.path.join(top, one_line(git(top, "rev-parse", "--git-path", "index")))
    if not os.path.exists(index):   # a repository that has never staged a file has no index, and so no marked path
        return []
    objects = os.path.abspath(os.path.join(top, one_line(git(top, "rev-parse", "--git-path", "objects"))))
    try:
        holding = Scratch()
    except OSError as e:
        raise Failed(f"no temporary folder for a copy of the index of {top}: {e.strerror}")
    with holding as folder:
        copy, stored = os.path.join(folder, "index"), os.path.join(folder, "objects")
        try:
            shutil.copyfile(index, copy)
            os.mkdir(stored)
        except OSError as e:
            raise Failed(f"the index of {top} could not be copied: {e.strerror}")
        env = {**git_env(), "GIT_INDEX_FILE": copy, "GIT_OBJECT_DIRECTORY": stored,
               "GIT_ALTERNATE_OBJECT_DIRECTORIES": as_alternate(objects)}
        return [(name, *without_its_mark(top, env, name, mode, object_id)) for name, mode, object_id in marked_entries(top, env)]


def cmd_marked(folders):
    if not folders:
        raise Failed("marked needs at least one worktree")
    counts, seen = {"edited": 0, "same": 0, "could not tell": 0}, set()
    for folder in folders:
        top = one_line(git(folder, "rev-parse", "--show-toplevel"))
        if top in seen:
            continue
        seen.add(top)
        for name, word, more in marked_in(top):
            counts[word] += 1
            print("\t".join([word, plain(top), shown([name]), *([more] if more else [])]))
    total = sum(counts.values())
    print(f"VERDICT: {total} marked path(s): {counts['edited']} edited, {counts['same']} the same, and"
          f" {counts['could not tell']} that could not be told" if total else "VERDICT: no marked path")
    return 1 if counts["edited"] or counts["could not tell"] else 0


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
    """What is only on this disk in one repository and in the repositories nested in its
    checkouts, and each checkout of them with marked paths, as lines to print. A repository
    already in seen gives none."""
    bare = git(repo, "rev-parse", "--is-bare-repository").strip() == "true"
    top = os.path.abspath(repo) if bare else one_line(git(repo, "rev-parse", "--show-toplevel"))
    key = os.path.realpath(os.path.join(repo, one_line(git(repo, "rev-parse", "--git-common-dir"))))
    if key in seen:
        return []
    seen.add(key)
    lines = []
    note = "" if git(top, "remote").split() else " (this repository has no remote)"
    refs = []
    fields = "%(refname)%09%(objectname)%09%(objecttype)%09%(*objectname)%09%(*objecttype)"
    # A ref's name holds no line feed. It may hold a character that str.splitlines() also
    # breaks a line at, such as U+2028, and the ref would be read as two halves of a line.
    for line in git(top, "for-each-ref", f"--format={fields}").split("\n"):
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
            lines.append(listed("unpushed", top, f"branch {ref[len('refs/heads/'):]}\t{counted[commit]} commit(s) on no remote{note}"))
        elif ref.startswith("refs/tags/"):
            lines.append(listed("unpushed", top, f"{ref}\t{counted[commit]} commit(s) on no remote branch{note}; "
                         "a tag pushed by itself is not seen here, and `git ls-remote --tags` says whether it was"))
        else:
            lines.append(listed("unpushed", top, f"{ref}\t{counted[commit]} commit(s) on no remote{note}"))
    subs = []
    for path, branch, present, _ in worktrees(top):
        if not present:
            lines.append(listed("missing worktree", path, f"{branch or 'detached HEAD'}\tits folder is gone; `git worktree prune` forgets it"))
            continue
        if branch is None:
            code, out, _ = git_try(path, "rev-list", "--count", "HEAD", "--not", "--remotes", "--branches", "--")
            if code == 0 and int(out.strip()):
                lines.append(listed("unpushed", path, f"detached HEAD\t{int(out.strip())} commit(s) on no remote or branch{note}"))
        changed = status(path)
        if changed:
            lines.append(listed("uncommitted", path, f"{branch or 'detached HEAD'}\t{len(changed)} path(s)"))
        unseen = unwatched(path)
        if unseen:
            lines.append(listed("unwatched", path, f"{branch or 'detached HEAD'}\t{len(unseen)} tracked path(s) marked assume-unchanged"
                         f" or skip-worktree ({shown(unseen)}): git status shows no edit to one"))
        subs += nested_repositories(path)
    # A bare repository has no stash. A stash's line holds its message, which may hold a
    # character that str.splitlines() breaks a line at.
    stashes = [] if bare else [l for l in git(top, "stash", "list").split("\n") if l]
    if stashes:
        lines.append(listed("stash", top, f"-\t{len(stashes)} stash(es)"))
    for sub in subs:
        lines += unpushed_in(sub, seen)
    return lines


def listed(kind, where, rest):
    """One line of `unpushed`: what was found, the checkout or repository it is in, and the
    rest of the line, whose fields a tab divides. A ref's name can hold a control character
    of the range U+0080 to U+009F, though none below it."""
    return "\t".join([kind, plain(where), *map(plain, rest.split("\t"))])


def summed(lines):
    """What the lines unpushed_in() found amount to, in words, or "" for none. A checkout with
    marked paths is something to look at, and is not known to hold anything only on this disk."""
    marked = sum(1 for line in lines if line.startswith("unwatched\t"))
    return " and ".join(([f"{len(lines) - marked} item(s) only on this disk"] if len(lines) > marked else [])
                        + ([f"{marked} checkout(s) with marked paths to look at"] if marked else []))


def cmd_unpushed(repos):
    if not repos:
        raise Failed("unpushed needs at least one repository")
    seen, lines = set(), []
    for repo in repos:
        lines += unpushed_in(repo, seen)
    for line in lines:
        print(line)
    print(f"VERDICT: {summed(lines) or 'clean'}")
    return 1 if lines else 0


MERGE_SCAN = 200   # commits of BASE tried, oldest first, before a branch is kept for want of looking
OBJECT_ID = re.compile(r"[0-9a-f]{40}(?:[0-9a-f]{24})?\Z")
PATHS_ASKED = 200  # a branch that changed more paths is asked about by their top folders: git's walk slows with every path it is given


def apart(repo, folder):
    """(a bare repository made in folder, the environment to run git in it). It reads repo's
    objects and none of its settings.

    A merge obeys what the repository and its user have configured. A `merge` attribute or a
    merge driver can answer a merge with one side's lines, and then a merge that changes
    nothing says nothing about where the other side's work is. A merge also stores the tree
    it builds, which in the repository itself would be a change to it. One thing still
    reaches the repository: when a merge builds an object that is already there, git sets
    that object's file, or its pack, to the present time, which puts off when git prunes it.
    """
    objects = os.path.abspath(os.path.join(repo, one_line(git(repo, "rev-parse", "--git-path", "objects"))))
    kind = git(repo, "rev-parse", "--show-object-format").strip()
    # No setting of the caller's reaches it: not one given in the environment, and not the
    # user's own files, which git looks for under HOME and XDG_CONFIG_HOME. The system's files
    # are turned off by name; no test can stand in for those, so those two names are untested.
    env = {name: value for name, value in os.environ.items() if not name.startswith("GIT_") or name == "GIT_EXEC_PATH"}
    env.update(GIT_ENV, HOME=folder, XDG_CONFIG_HOME=folder, GIT_CONFIG_NOSYSTEM="1", GIT_ATTR_NOSYSTEM="1")
    made = os.path.join(folder, "merges.git")
    # No template: git would copy its installation's, and an info/attributes in one is obeyed.
    code, _, err = run(["git", "init", "--quiet", "--bare", "--template=", f"--object-format={kind}", made], env=env)
    if code != 0:
        raise Failed(f"git init failed in {folder}: {err}")
    try:
        with open(os.path.join(made, "objects", "info", "alternates"), "wb") as f:
            f.write(os.fsencode(as_alternate(objects)) + b"\n")
    except OSError as e:
        raise Failed(f"cannot write in {folder}: {e.strerror}")
    return made, env


def merge_changes_nothing(made, env, start, commit, tree, ref):
    """(whether merging the commit ref into commit, whose tree is given, as two lines of work
    that both left the commit start, is clean and leaves that tree as it is; git's complaint
    when the merge could not be made at all). Git is told where they parted and does not look
    for it: in a shallow clone that search runs into a commit that was left out."""
    code, out, err = run([*GIT, "-C", made, "merge-tree", "--write-tree", "--no-messages", f"--merge-base={start}", commit, ref],
                         env=env)
    built = out.split("\n", 1)[0].strip()
    if code == 0 and OBJECT_ID.match(built):
        return built == tree, ""
    if code == 1 and OBJECT_ID.match(built):   # a merge with conflicts: git still prints the tree it built
        return False, ""
    # A merge git could not make: this git's merge-tree has no --write-tree or no
    # --merge-base, or an object is missing. Exit 1 is used for some of these too.
    return False, err.split("\n")[0] or f"git merge-tree exited {code}"


def held(made, env, starts, commit, tree, ref, soon=0):
    """(an answer, git's complaint, the start to try second for the next commit). The answer
    is "yes" when commit, whose tree is given, has ref's last state at every place a commit
    of ref's own changed; "partly" when it has what ref ends up changing and a merge from a
    later start is not clean or changes it; "no"; or "failed", with the complaint.

    starts is the commit where ref left the base, then the parent of each later commit of
    ref's own. Merged from the first, ref brings what it ends up changing. That is not all
    of it: where ref changed something and a later commit put it back, ref is as the base
    was, and a merge takes the other side of whatever one side left alone. So a branch whose
    first commit landed, and whose second took part of it out again, would change nothing in
    the commit that holds the first. Merged from that second commit's parent, the part taken
    out is a change again, and the commit must have it too. A merge from a later start also
    fails where the commit has changed the lines beside something ref put in and took out:
    git cannot merge the two, and such a ref is kept though nothing of it is missing.

    soon is the number of the start that failed for the commit tried before this one. It
    most often fails for this one too, so it is tried second: in their own order the starts
    cost a merge for each commit of ref's in each commit of the base that is tried."""
    for nth in dict.fromkeys([0, soon, *range(len(starts))]):
        same, failed = merge_changes_nothing(made, env, starts[nth], commit, tree, ref)
        if failed:
            return "failed", failed, soon
        if not same:
            return ("partly" if nth else "no"), "", nth or soon   # a commit that fails the first start says nothing of the later ones
    return "yes", "", soon


def empty_commits(repo, span):
    """How many non-merge commits of span leave their parent's tree as it was."""
    rows = [line.split() for line in git(repo, "rev-list", "--no-merges", "--format=%T %P", span, "--").splitlines()
            if not line.startswith("commit ")]
    parents = sorted({row[1] for row in rows if len(row) == 2})
    trees = {}
    for at in range(0, len(parents), 500):   # a command line has a length limit
        some = parents[at:at + 500]
        trees.update(zip(some, git(repo, "rev-parse", *[f"{parent}^{{tree}}" for parent in some]).split()))
    return sum(1 for row in rows if len(row) == 2 and row[0] == trees[row[1]])


def git_bytes(repo, *args, stdin=None, env=None, settings=()):
    """A git command's output as bytes, with paths on its standard input read as they are
    written: a path is bytes, need not be UTF-8, and may look like a pattern. Each of
    settings is a `name=value` that git is given for this one command."""
    given = [word for setting in settings for word in ("-c", setting)]
    try:
        p = subprocess.run([*GIT, *given, "--literal-pathspecs", "-C", repo, *args], input=stdin, capture_output=True,
                           env=env or git_env())
    except FileNotFoundError:
        raise Failed("git is not installed")
    if p.returncode != 0:
        raise Failed(f"git {args[0]} failed in {repo}: {complaint_of(p.stderr.decode('utf-8', 'replace'))}")
    return p.stdout


def changed_paths(repo, old, new):
    """The paths that differ between two commits, from the top of the checkout. A submodule's
    path is one of them whatever submodule.<name>.ignore says, which diff-tree obeys."""
    out = git_bytes(repo, "diff-tree", "-r", "--name-only", "-z", "--ignore-submodules=none", old, new, "--")
    return {path for path in out.split(b"\0") if path}


def touched_paths(repo, span):
    """The paths that any non-merge commit of span changes against its parent. A file a
    commit moves is two of them, one taken away and one added: the move is not followed,
    since what git calls a rename may have dropped up to half of the file on the way."""
    commits = git_bytes(repo, "rev-list", "--no-merges", span, "--")
    if not commits:
        return set()
    out = git_bytes(repo, "diff-tree", "--stdin", "--root", "-r", "--no-commit-id", "--name-only", "-z",
                    "--ignore-submodules=none", stdin=commits)
    return {path for path in out.split(b"\0") if path}


def shown(paths, limit=3):
    """A few paths, fit to print on one line, and how many more there are."""
    some = [re.sub(r"[^\x20-\x7e]", "?", path.decode("utf-8", "replace")) for path in sorted(paths)[:limit]]
    return ", ".join(some) + (f", and {len(paths) - limit} more" if len(paths) > limit else "")


def mainline(repo, span, paths):
    """[(commit, its tree)] for the commits on span's first-parent line that descend from
    where span starts and change one of paths (any path when there are none, or when one
    cannot be sent a line at a time), oldest first. Those are the states of the base in which
    the content at the branch's own paths changes. Work that landed under another path,
    because the base had renamed the file, is at none of them: such a branch is removable
    only while the base's newest commit, which is tried apart from these, still has the work.
    Past PATHS_ASKED paths their top folders are asked about: more commits are listed, and
    none that the paths would have listed is left out.

    Descent matters when the branch forked from a commit that reached the base through a
    merge's second parent: the first-parent line then holds commits older than the fork.
    Merging into one of those starts from an older common commit, and a branch that undoes
    what its fork had added changes nothing from there, though the commit never held it.
    Descent is asked of the whole history and not of the first-parent line: for a fork on a
    merged side line, --first-parent and --ancestry-path asked together list nothing unless the
    fork is the very commit the merge brought in, and a branch cut from further down that line
    found no commit to try."""
    paths = sorted(paths)
    if any(b"\n" in path or path.endswith(b"\r") for path in paths):
        paths = []
    if len(paths) > PATHS_ASKED:
        paths = sorted({path.split(b"/", 1)[0] for path in paths})
    asked = b"\n".join([os.fsencode(span), b"--", *paths, b""])
    out = git_bytes(repo, "rev-list", "--first-parent", "--reverse", "--format=%T", "--stdin", stdin=asked)
    after = set(git(repo, "rev-list", "--ancestry-path", span, "--").split())
    words = out.decode("ascii", "replace").split()   # commit <id> <tree>, over and over
    return [(words[at + 1], words[at + 2]) for at in range(0, len(words) - 2, 3) if words[at] == "commit" and words[at + 1] in after]


def holder(repo, base, ref, ahead, scan):
    """(the commit of base that holds all of ref's work, "") or (None, why none was found),
    for a ref with `ahead` commits that base lacks, trying at most `scan` commits after the
    newest.

    A commit holds the work when merging ref into it is clean and changes nothing: a question
    about content, which a rebase and a squash both answer yes to. held() says which merges
    are made. The content is ref's last state, at every place a commit of its own changed.
    What ref held in between is compared with nothing: a path it changed and then put back
    is looked for here, and such a ref is kept; lines it added and took out again are not
    seen when the base has that place as ref left it, and neither is the removal of lines
    that the base moved elsewhere. Patches were compared before (`git
    cherry`, then `git patch-id --verbatim` over `git log -p`). A patch id leaves out where
    in a file a change sits, stops reading a line at a NUL byte, and moves with the user's
    diff settings, and each of the three called work that was nowhere else landed.
    """
    code, out, _ = git_try(repo, "merge-base", base, ref)
    if code != 0 or not out.strip():
        return None, f"{ahead} commit(s) on a history that {base} does not share"
    fork = out.split()[0]
    empty = empty_commits(repo, f"{base}..{ref}")
    if empty:
        return None, f"{empty} commit(s) with a message and no change, which no merge can show to be on {base}"
    at = {rev: git(repo, "rev-parse", "--verify", "--quiet", f"{rev}^{{commit}}").strip() for rev in (base, ref)}
    tree = {rev: git(repo, "rev-parse", "--verify", "--quiet", f"{rev}^{{tree}}").strip() for rev in (base, ref, fork)}
    if tree[fork] == tree[ref]:
        return None, f"{ahead} commit(s) that add up to no change, which no merge can show to be on {base}"
    # Git reads a path from the folder it runs in and prints it from the top of the checkout,
    # so the two must be the same folder. A bare repository has no checkout, and is its own top.
    code, out, _ = git_try(repo, "rev-parse", "--show-toplevel")
    top = one_line(out) if code == 0 and one_line(out) else repo
    ends_with = changed_paths(top, fork, ref)
    put_back = touched_paths(top, f"{base}..{ref}") - ends_with
    if put_back:
        return None, (f"{len(put_back)} path(s) it changed and then put back, or used only in between as a file's name"
                      f" ({shown(put_back)}), and its own commits may be the only ones that hold what they were in between")
    rows = [line.split() for line in git(repo, "rev-list", "--reverse", "--no-merges", "--parents", f"{base}..{ref}", "--").splitlines()]
    starts = list(dict.fromkeys([fork, *[row[1] for row in rows if len(row) == 2]]))
    try:
        holding = Scratch()
    except OSError as e:
        return None, f"{ahead} commit(s) that could not be compared with {base} (no temporary folder: {e.strerror})"
    with holding as folder:
        try:
            made, env = apart(repo, folder)
        except Failed as e:
            return None, f"{ahead} commit(s) that could not be compared with {base} ({e})"
        answer, complaint, soon = held(made, env, starts, at[base], tree[base], at[ref])
        if answer == "yes":
            return at[base], ""
        if answer == "failed":   # the newest commit is tried first, and a git too old for the merge fails here
            return None, f"{ahead} commit(s) that could not be compared with {base} ({complaint})"
        partly = at[base] if answer == "partly" else None
        tried = [(commit, its_tree) for commit, its_tree in mainline(top, f"{fork}..{base}", ends_with) if commit != at[base]]
        complaints = []
        for commit, its_tree in tried[:scan]:
            answer, complaint, soon = held(made, env, starts, commit, its_tree, at[ref], soon)
            if answer == "yes":
                return commit, ""
            if answer == "partly":
                partly = partly or commit
            if answer == "failed":
                complaints.append(complaint)
    if len(tried) > scan:
        return None, (f"{ahead} commit(s) of work not found on {base}, where {len(tried)} older commits change the same files"
                      f" and only the first {scan} and the newest were tried (--scan N tries more)")
    if partly:
        return None, (f"{ahead} commit(s) whose last state {base} has (in {partly[:12]}), with a later one that does not merge"
                      f" there to nothing: it takes out part of an earlier one, which {base} still has, or {base} has changed"
                      f" the lines beside something it put in and took out")
    could_not = f"; {len(complaints)} of those merges could not be made ({complaints[0]})" if complaints else ""
    return None, (f"{ahead} commit(s) of work found in none of the {len(tried) + 1} commit(s) of {base} that were tried:"
                  f" its newest, and each older one that changes the same files{could_not}")


def cmd_branches(args):
    args, scan = list(args), MERGE_SCAN
    if "--scan" in args:
        at = args.index("--scan")
        if at + 1 == len(args) or not re.fullmatch(r"[0-9]+", args[at + 1]):
            raise Failed("--scan takes a number of commits")
        scan = int(args[at + 1])
        del args[at:at + 2]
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
            marker = os.path.join(path, one_line(out)) if code == 0 and one_line(out) else ""
            if os.path.isfile(marker):
                # Read as bytes, like every name git prints. Read as text, a name is decoded
                # as the locale says, and strip() takes more off its end than the line's end
                # (U+2028 and a no-break space among them): the name then matched no branch,
                # and the branch was not kept for the rebase or the bisect it is in.
                with open(marker, "rb") as f:
                    head = one_line(os.fsdecode(f.read()))
                # A rebase notes the full ref and a bisect the short name, so only a rebase's
                # is cut: a branch may itself be named refs/heads/x.
                midway[head[len("refs/heads/"):] if what == "rebase" and head.startswith("refs/heads/") else head] = (what, path)
    removable = 0
    for name in names:
        ref = f"refs/heads/{name}"   # the full ref: a tag of the same name would win a bare one
        code, _, _ = git_try(repo, "rev-parse", "--verify", "--quiet", ref)
        if code != 0:
            print(f"keep\t{plain(name)}\tno such local branch")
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
                try:
                    lines = status(path, "--ignored")
                    changed = [l for l in lines if not l.startswith("!!")]
                    ignored = len(lines) - len(changed)
                    if changed:
                        reasons.append(f"{len(changed)} uncommitted path(s) in {path}")
                    unseen = unwatched(path)
                    if unseen:
                        reasons.append(f"{len(unseen)} tracked path(s) in {path} marked assume-unchanged or skip-worktree"
                                       f" ({shown(unseen)}), where git status shows no edit")
                    for sub in nested_repositories(path):
                        only_here = unpushed_in(sub, set())
                        if only_here:
                            reasons.append(f"{summed(only_here)} in the nested repository {sub}")
                except Failed as e:
                    reasons.append(f"its worktree cannot be read ({e})")
        ahead = int(git(repo, "rev-list", "--count", "--no-merges", f"{base}..{ref}", "--").strip())
        merges = int(git(repo, "rev-list", "--count", "--merges", f"{base}..{ref}", "--").strip())
        on_remote = bool(git(repo, "branch", "-r", "--contains", ref).strip())
        # Asked only of a head that is on no remote: there, the base is the one other place
        # its work can be. A merge commit is not asked about: it can hold changes of its own.
        holds, why = holder(repo, base, ref, ahead, scan) if ahead and not on_remote else (None, "")
        if why:
            reasons.append(f"{why}, and its head is on no remote")
        if not on_remote and merges:
            reasons.append(f"{merges} merge commit(s) that {base} lacks, which may hold changes of their own, and its head is on no remote")
        if reasons:
            print(f"keep\t{plain(name)}\t{plain('; '.join(reasons))}")
        else:
            removable += 1
            how = ("head is on a remote" if on_remote and (ahead or merges)
                   else f"{base} has it as the branch left it, in {holds[:12]}" if holds else f"all commits on {base}")
            at = f"; checked out, clean, in {where[name][0]}" if name in where else ""
            extra = f"; {ignored} ignored path(s) there would go with it" if ignored else ""
            print(f"removable\t{plain(name)}\t{plain(how + at + extra)}")
    print(f"VERDICT: {removable} removable, {len(names) - removable} to keep")
    return 0


def unticked_boxes(body):
    """The text of each unticked box outside fenced code and HTML comments."""
    found, fence, comment = [], None, False
    # A line ends at a line feed and at a carriage return, together or alone: a ticked box
    # must not hide an open one that follows a carriage return. (tick-test-plan.py ends a
    # line at a line feed only.) str.splitlines() would also break a line at a form feed,
    # and make a box of what follows.
    for number, line in enumerate(re.split(r"\r\n|\r|\n", body)):
        if number == 0 and line.startswith(BOM):
            line = line[1:]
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
        m = UNTICKED.match(line.lstrip(BOM))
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
            print(f"unticked\t#{pr} ({data.get('state', '?').lower()})\t{printable(text)}")
    print(f"VERDICT: {'clean' if not owed else f'{owed} unticked box(es)'}")
    return 1 if owed else 0


def cmd_ledger(files):
    if not files:
        raise Failed("ledger needs at least one file")
    found = 0
    for path in files:
        try:
            # Lines are numbered as `grep -n` numbers them: str.splitlines() would also start
            # a new one at a form feed and at a few other characters, and without newline="\n"
            # Python hands on a carriage return that stands alone as a line feed.
            with open(path, encoding="utf-8", errors="replace", newline="\n") as f:
                lines = f.read().split("\n")
        except OSError as e:
            raise Failed(f"cannot read {path}: {e.strerror}")
        # A file saved as UTF-16 holds a NUL byte in each ASCII character, line breaks
        # included. Read as UTF-8, none of its lines is a box or a marked line, and it would
        # pass as a file with nothing open. (One with no ASCII character in it may hold no
        # NUL byte, and holds no box or marked word either.)
        if any("\x00" in line for line in lines):
            raise Failed(f"cannot read {path} as text: it holds a NUL byte, and may be saved as UTF-16")
        for number, whole in enumerate(lines, 1):
            # A carriage return starts no new number, and what follows one is still read by
            # itself: a ticked box must not hide an open item that comes after it on the same
            # line, and no carriage return is printed for a terminal to obey.
            for line in whole.split("\r"):
                line = line.lstrip(BOM)
                if (MARKS.search(line) or UNTICKED.match(line)) and not TICKED.match(line):
                    found += 1
                    print(f"{plain(path)}:{number}\t{printable(line.strip())}")
    print(f"VERDICT: {found} line(s) to read")
    return 0


def tracked_files(directory, cache):
    """Absolute paths of the files git tracks in the repository that holds directory."""
    code, out, _ = git_try(directory, "rev-parse", "--show-toplevel")
    if code != 0:
        return set()
    top = one_line(out)
    if top not in cache:
        code, out, _ = git_try(top, "ls-files", "-z")
        cache[top] = {os.path.join(top, f) for f in out.split("\0") if f} if code == 0 else set()
    return cache[top]


def cmd_secrets(dirs):
    if not dirs:
        raise Failed("secrets needs at least one directory")
    found, cache = [], {}

    def unreadable(error):
        found.append(f"unreadable\t{plain(error.filename)}\tthis folder could not be listed, so nothing in it was looked at")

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
                    found.append(f"secret-shaped\t{plain(path)}\t{', '.join(why)}")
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
    for line in out.split("\n"):   # str.splitlines() would also break a command line at a form feed
        parts = line.split(None, 9)   # pid ppid rss state, five words of start time, the command
        if len(parts) >= 9 and parts[0].isdigit():
            table[int(parts[0])] = (int(parts[1]), int(parts[2]), " ".join(parts[4:9]),
                                    parts[9] if len(parts) == 10 else "", parts[3])
    return table


def running(row):
    return row is not None and not row[4].startswith("Z")   # a zombie has exited and waits to be reaped


# lsof prints a character of a name that it calls non-printable in another form: `\n` and
# its like, `^A` for another control character, and `\xab` for a byte (lsof(8), under
# OUTPUT). In the C locale every byte outside ASCII is such a byte. A backslash of the name's
# own comes doubled (lsof 4.91, as run on 2026-12-28; the manual does not say), so what
# follows a backslash can be read back. lsof prints two hexadecimal digits only for the
# delete character and for a byte that is not ASCII, so a backslash, an x, and two digits
# below 7f are those four characters: they follow a caret that stands for U+001C, whose
# form ends in a backslash. A caret of the name's own comes as it is, so `^A` is two
# characters of the name or one, and nothing in what lsof printed says which: `is_under`
# therefore also compares what lsof printed with a folder's name as lsof prints one.
LSOF_BACKSLASH = re.compile(rb"\\(?:([\\bfnrt])|x(7[fF]|[89a-fA-F][0-9a-fA-F]))")
LSOF_LETTERS = {b"\\": b"\\", b"b": b"\b", b"f": b"\f", b"n": b"\n", b"r": b"\r", b"t": b"\t"}


def lsof_name(printed):
    """A name as lsof printed it, with what follows a backslash read back. A caret and the
    character after it are left as they are."""
    def read_back(m):
        return LSOF_LETTERS[m.group(1)] if m.group(1) else bytes([int(m.group(2), 16)])
    return os.fsdecode(LSOF_BACKSLASH.sub(read_back, os.fsencode(printed)))


LSOF_FORMS = {byte[0]: "\\" + os.fsdecode(letter) for letter, byte in LSOF_LETTERS.items()}


def as_lsof(path):
    """path as lsof prints a name in the C locale (lsof 4.91 on macOS, as run on
    2026-12-28): a backslash doubled; a backspace, a tab, a line break, a form feed, and a
    carriage return as a backslash and a letter; any other control character below U+0020 as
    a caret and the character 0x40 above it, which is a letter or one of `[`, a backslash,
    `]`, `^`, and `_`; and the delete character and every byte that is not ASCII as a
    backslash, an x, and two hexadecimal digits. For the byte 0xff that was seen only in
    lsof's own message for a name it cannot find (`lsof /nowhere/NAME`), since the
    filesystem there takes no name that holds the byte."""
    def form(byte):
        if byte in LSOF_FORMS:
            return LSOF_FORMS[byte]
        if byte < 0x20:
            return "^" + chr(byte | 0x40)
        return chr(byte) if byte < 0x7f else f"\\x{byte:02x}"
    return "".join(map(form, os.fsencode(path)))


def is_under(cwd, printed, roots):
    """Whether a working directory is one of roots or inside one. cwd is its name, and
    printed is that name as lsof printed it, or None when the system gave the name exactly.
    What lsof prints can be read back in more than one way (a caret and the character after
    it may be a control character or themselves), so cwd is not always the name. What lsof
    printed is therefore also compared with each root as lsof prints a name: a process in a
    folder is found whatever the folder's name holds, and one in a folder whose name lsof
    prints the same way is listed with it. The first comparison is the only one for an exact
    name, and it still finds an ordinary folder under an lsof that prints a name another
    way. For a name that lsof printed with a caret before a backslash it takes what lsof
    printed as it is, and not the name read back: that is U+001C, or a caret before a
    character lsof prints with a backslash, and the name read back from it can be the name
    of another folder. A folder that is named exactly as lsof printed another one is then
    listed with it, which costs a look. Leaving the comparison out would miss a process
    under an lsof that prints a name as it is. A name from lsof is compared as it is, and
    not resolved first: lsof names a folder without a symbolic link in the name (lsof 4.91,
    as run on 2026-12-29), and a name that was read back wrongly may be a link's, which
    leads to a folder the process is not in."""
    if printed is None:
        return under(os.path.realpath(cwd), roots)
    if under(printed if "^\\" in printed else cwd, roots):
        return True
    return under(printed, [as_lsof(root) for root in roots])


def as_stored(path):
    """path as the filesystem holds it, where the system can say (F_GETPATH, on macOS), and
    path itself elsewhere. A filesystem that takes `work` for `Work`, or one way of
    composing an accented letter for another, opens a folder under a name that is not the
    one lsof prints for it. The folder is opened for search, or else for reading: its mode
    may allow one and not the other. One that allows neither is looked for as it was given."""
    if not hasattr(fcntl, "F_GETPATH"):
        return path
    for how in (getattr(os, "O_SEARCH", os.O_RDONLY), os.O_RDONLY):
        try:
            fd = os.open(path, how)
            try:
                stored = fcntl.fcntl(fd, fcntl.F_GETPATH, bytes(1024)).split(b"\0", 1)[0]
            finally:
                os.close(fd)
        except OSError:
            continue
        return os.fsdecode(stored) or path
    return path


def working_dirs(pids):
    """{pid: (its working directory, that name as lsof printed it)} where it can be read:
    /proc on Linux, which names it exactly, so that nothing was printed (None), and lsof
    elsewhere. lsof is asked in the C locale, where what it prints for a name follows from
    the name's bytes alone, whatever the caller's locale takes for a letter."""
    dirs = {}
    if os.path.isdir("/proc/self"):
        for pid in pids:
            try:
                dirs[pid] = (os.readlink(f"/proc/{pid}/cwd"), None)
            except OSError:
                pass
        return dirs
    # lsof exits 1 when any pid on the list has gone, and still prints the rest. So its exit code
    # says nothing, and this process is put on the list: if its own directory does not come back,
    # lsof did not work.
    _, out, err = run(["lsof", "-a", "-d", "cwd", "-Fpn", "-p", ",".join(map(str, [os.getpid(), *pids]))], env={**os.environ, "LC_ALL": "C"})
    pid = None
    for line in out.split("\n"):   # an lsof that prints a name as it is may print a character that str.splitlines() breaks a line at
        if line.startswith("p"):
            pid = int(line[1:])
        elif line.startswith("n") and pid is not None:
            dirs[pid] = (lsof_name(line[1:]), line[1:])
    if os.getpid() not in dirs:
        said = (err or out).split("\n")[0] or "it printed nothing"
        raise Failed(f"lsof could not read working directories: {said}")
    return dirs


def own_line(table):
    """This process and its ancestors: never listed, never stopped."""
    mine, pid = {os.getpid()}, os.getpid()
    while pid in table and table[pid][0] not in mine:
        pid = table[pid][0]
        mine.add(pid)
    return mine


def under(path, roots):
    """Whether path is one of roots or inside one. The root folder already ends in the
    separator that every path inside it starts with."""
    return any(path == r or path.startswith(r.rstrip(os.sep) + os.sep) for r in roots)


def names(command, spelling):
    """Whether a command line names the folder at spelling, an absolute path with no `..` in it.

    The path must end there: /tmp/work is not named by /tmp/work2. What it is glued to is read
    back as far as a path can reach (letters, digits, `.`, `_`, `-`, and `/`), and decides:
      - nothing, or something that is not a path: named (--dir=/tmp/work, "/tmp/work");
      - a path from the root: named when the whole comes to the same folder (//tmp/work,
        /x/../tmp/work), and not when it is a longer path (/srv/tmp/work);
      - a URL's `//host`: named, since the host is no part of the path (file:///tmp/work,
        file://localhost/tmp/work, vscode://file/tmp/work), and not under a longer path
        (https://host/srv/tmp/work);
      - anything else is taken for it: an option (-C/tmp/work), a relative path that ends the
        same (x/tmp/work), and a longer path that holds a character no path is read through,
        such as a space or an @ (/srv/my dir/tmp/work is read as dir/tmp/work).
    A `..` is taken at its word, as if no folder before it were a symlink. A process listed
    that does not belong costs a look, and one missed is never stopped. spelled() finds the
    folder written another way.
    """
    for m in re.finditer(re.escape(spelling) + r"(?![\w.-])", command):
        before = command[:m.start()]
        glued = PATH_BEFORE.search(before).group()
        if glued.startswith("//") and before[:len(before) - len(glued)].endswith(":"):
            glued = glued[2:].partition("/")[1] + glued[2:].partition("/")[2]
        if not glued.startswith("/") or os.path.normpath("/" + (glued + spelling).lstrip("/")) == spelling:
            return True
    return False


def spelled(command, spellings):
    """Whether a word of a command line holds a path from the root that comes to one of
    spellings, or to something under one, once doubled slashes, `.`, and `..` are taken out
    of it (/tmp//work, /tmp/./work/a, /tmp/x/../work). The path is read from the word's first
    slash, so one glued to an option is found (-C/tmp//work), and so is a relative path that
    ends the same, which costs a look. What ends the word after the path (a full stop, a
    question mark, an exclamation mark, a closing bracket or brace) is not part of it. Not
    found by either search: a folder reached through a symlink that neither spelling goes
    through, one written with an
    escaped space or as %20, and one whose name holds a space, which is no one word: the
    search for a folder as it was given finds that one, after a doubled slash or a `..` too."""
    for word in WORD_BREAK.split(command):
        at = word.find("/")
        if at >= 0:
            for path in {word[at:], word[at:].rstrip(WORD_END)}:
                if under(os.path.normpath("/" + path.lstrip("/")), spellings):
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
        real = os.path.realpath(d)
        stored = as_stored(real)
        roots += [real] if stored == real else [real, stored]
        # A command line names the folder as it was typed, which may be through a symlink
        # (/tmp on macOS), or as the filesystem holds it, so each spelling is looked for.
        spellings.update({os.path.abspath(d), real, stored})
    table = process_table()
    if ancestor is not None and not running(table.get(ancestor)):
        # What it started has been handed to another parent, and no longer descends from it.
        raise Failed(f"--descendants-of {ancestor}: no such process is running, so what it started cannot be found through it")
    mine = own_line(table)
    candidates = [p for p, row in table.items() if p not in mine and row[0] != os.getpid() and running(row)]
    dirs = working_dirs(candidates) if roots and candidates else {}
    rows = []
    for pid in sorted(candidates):
        ppid, rss, start, command, _ = table[pid]
        why = []
        cwd, printed = dirs.get(pid, ("", None))
        if cwd and is_under(cwd, printed, roots):
            why.append("cwd")
        if any(names(command, spelling) for spelling in spellings) or spelled(command, spellings):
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
            rows.append(f"{pid}\t{start}\t{rss // 1024}MB\tppid {ppid}{orphan}\t{'+'.join(why)}\t{plain(cwd) or '?'}\t{printable(command[:200])}")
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


COMMANDS = {"unpushed": cmd_unpushed, "marked": cmd_marked, "branches": cmd_branches, "boxes": cmd_boxes,
            "ledger": cmd_ledger, "secrets": cmd_secrets, "processes": cmd_processes, "stop": cmd_stop}


STOPS = (signal.SIGHUP, signal.SIGINT, signal.SIGTERM)


def ending(_signum, _frame):
    """A further signal while the script is ending: nothing."""


def stopped(signum, _frame):
    """Ends the script as an exit, so that a temporary folder is removed on the way out. Left
    to itself, HUP or TERM ends Python where it stands, and the folder stays. A further
    signal, as from a key pressed twice, does nothing from here on: it would end the removal
    of that folder halfway. It is handed to `ending` and not ignored, because Python prints a
    complaint for a signal that arrived together with this one and is ignored at its turn."""
    for other in STOPS:
        signal.signal(other, ending)
    raise SystemExit(128 + signum)


def main(argv):
    if len(argv) < 2 or argv[1] not in COMMANDS:
        sys.stderr.write(__doc__.split("\n\n", 1)[1].split("\n\nEvery subcommand")[0] + "\n")
        print("VERDICT: error (usage)")
        return 3
    for signum in STOPS:
        if signal.getsignal(signum) is not signal.SIG_IGN:   # a caller that ignores one, as nohup does, goes on ignoring it
            signal.signal(signum, stopped)
    # A path may hold bytes that are no text in the output's encoding. Printed, each is a `?`,
    # where Python would otherwise end the script with an error in the middle of its answer.
    sys.stdout.reconfigure(errors="replace")
    try:
        if "" in argv[2:]:
            # A variable that was not set arrives as an empty argument, and git reads an empty
            # name for a folder as the folder it runs in: the answer would be for another checkout.
            raise Failed("an argument is empty, as a variable that was not set is")
        return COMMANDS[argv[1]](argv[2:])
    except Failed as e:
        sys.stderr.write(f"close-check: {e}\n")
        print(f"VERDICT: error ({e})")
        return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv))
