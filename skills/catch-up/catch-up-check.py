#!/usr/bin/env python3
"""catch-up-check.py: the questions the catch-up skill asks that a command can answer.

Usage:
  catch-up-check.py gap [--transcript FILE] [--repo REPO --branch BRANCH...]...
                        [--notes FILE]... [--threshold HOURS] [--after TIME] [--now TIME]
      How long was this session away? It reads the times at which the
      session's transcript was written to, sorts them, and measures every
      pause between two of them, and the one from the last of them to now.
      The pause it reports is the most recent one of at least HOURS (24 by
      default). When no pause is that long, it is the longest one that
      ended within the last HOURS. Earlier pauses of at least HOURS are
      listed too, as `pause` lines, oldest first, since nothing here knows
      whether anyone looked after them. Of more than five, the oldest and
      the four most recent are listed, with a count of the rest: the first
      `pause` line is always the oldest. --after TIME leaves out every
      pause that ended at or before TIME, for a session that knows when it
      last caught up.
      It prints one `clue` line per thing it read, a `note` line for a
      branch or a notes file that changed during the pause (someone other
      than this session did that), then `last active`, `resumed` (when the
      pause has ended), `now`, `away`, and `check from`: the time to give
      the other subcommands as --since, which is `last active` or, when
      earlier pauses are counted, the start of the oldest of them.
      The transcript is the one named, or the one file called
      <CLAUDE_CODE_SESSION_ID>.jsonl under the projects folder of
      CLAUDE_CONFIG_DIR (~/.claude by default). Of each line it reads the
      top-level `timestamp` and nothing else: a time inside a message is
      something the conversation mentions, and counting it would split a
      pause in two. That field is Claude Code's own and may change. If no
      line has it, the transcript gives no time, and the file's own
      modification time is printed and not used, because a session that
      has resumed has already written to it.
      A branch gives the time its newest commit was made, the time it last
      moved in this checkout, and the time it was last pushed from this
      checkout. A notes file gives its modification time. Any of these can
      be moved by someone else (a pull, another session, an editor), so
      they decide the answer in two cases only. With no transcript time,
      the earliest of them is taken: a pause reported too long costs a
      check, and one reported too short hides what changed. And when one
      of them is at least HOURS older than the transcript's first entry,
      the work is older than this transcript (a new chat that picks up old
      work, or one whose earlier entries are gone), so the stretch from
      the earliest such clue to that first entry counts as a pause like
      any other, and a `note` says so.
      TIME is ISO 8601 with a zone (2026-12-06T21:14:00Z), or a date, which
      means midnight UTC. --now is for tests and for asking about the past.
      Exit 0 when the session was away for less than HOURS, 1 when it was
      away for HOURS or more.
  catch-up-check.py base REPO BASE BRANCH [--since COMMIT-or-TIME] [--fetch-timeout SECONDS]
      How far has the base moved, and did it touch this branch's files?
      BASE is a remote's branch (origin/main) and BRANCH a local one. It
      first fetches, each by its name: BASE, BRANCH's upstream (each
      branch it is set to merge from, when there are several), a branch
      named like BRANCH on the remote git would push it to
      (branch.BRANCH.pushRemote, or else remote.pushDefault, or else
      BRANCH's own remote, or else the one remote there is, or else
      origin, whatever push.default is), each branch that a push setting
      of that remote (remote.NAME.push) sends it to under another name,
      every branch named like BRANCH that this checkout knows on a remote,
      and a branch of that name on BASE's remote. That brings this
      checkout's copy of those branches up to date, and it is the one
      thing this script changes: no other branch and no tag is fetched,
      nothing is dropped, and no local branch is written, whatever the
      user's settings say. A place with no remote branch to fetch into is
      fetched into a ref of this run's own, read, and the ref deleted
      again: an upstream that this checkout keeps no copy of under the
      remote's own name (a fork's pull request, as `gh pr checkout` sets
      it up, or a ref that a fetch setting keeps under another name), and
      an address that git would push BRANCH to and that is no remote's
      name (read where a push to it goes: as a url.<base>.pushInsteadOf
      setting rewrites it, or else as a url.<base>.insteadOf setting
      does). Such a ref that a stopped run left behind is deleted when the
      next run of base starts, and any other ref under
      refs/catch-up-check/ is left alone. A push setting is read when it
      names BRANCH by its full name, by heads/BRANCH, or by its short
      name, by HEAD or @ when REPO has BRANCH checked out, or by a
      pattern with one *. A place it gives as heads/NAME is asked for as
      the branch NAME and as the branch heads/NAME: git pushes to the
      first when the remote holds it, and to the second when not. One
      that names what to push of BRANCH in another way (topic~1) cannot
      be read: it is a `note`, and exit 3 only when nothing else was
      found (one for another branch is passed over). One that begins
      with ^ is passed over as well: it keeps a push made by the
      settings from a ref of the remote, and the branch another setting
      names is asked for all the same, since BRANCH may have been pushed
      there before, or by a push that names the place. A fetch of BASE
      that fails, or does not finish in SECONDS (120 by default), is exit
      3: a stale copy would read as "nothing moved". Each fetch that loses
      to another fetch of the same branch in the same moment is made once
      more. A copy of BRANCH that cannot be fetched is a `note`, and exit
      3 only when nothing else was found. It prints the `fork`, the commit
      where BRANCH left BASE; how many commits BRANCH is `behind` and
      `ahead` of BASE; and how many `moved` onto BASE since a starting
      point. The starting point is the commit given, by its id. A remote's
      branch (origin/main) is refused as the starting point: every fetch
      moves that name, this command's own included, so after one run it is
      what that run brought, and nothing has moved since that. For a time,
      it is what this checkout's copy of BASE held then, by the checkout's
      own record of its fetches (the reflog), which goes by when this
      checkout learned of a commit and not by the date written in it. With
      no --since, and when that record cannot say (it has none, or it
      begins later than the time), it is the fork. Then it prints one
      `touch` line per commit on BASE's first-parent line that BRANCH
      lacks and that changes a file BRANCH changes, newest first, 20 at
      most. These do not depend on the starting point: a commit that was
      there before is still in the way. A merge counts with everything it
      brought in. The files BRANCH changes include the ones changed and
      not committed, when REPO has BRANCH checked out. Last, one `pushed`
      line per copy of BRANCH that was fetched, with the commits there
      that BRANCH lacks: someone else pushed those. A copy that is gone
      from its remote is a `note`, in every run, since this checkout's own
      record of it is left alone. An upstream that BRANCH's own settings
      name is such a copy whether this checkout kept a record of it or
      not. When the remote is pushed to at another address than it is
      fetched from, the copy at each address it is pushed to is read as
      well, since a push of someone else's lands there, and a copy is gone
      only when no address has it. That holds for an upstream read by its
      own name too. A remote with several url values is fetched from at
      the first and pushed to at each. An address that a push goes to is
      read as it is written, and not as a url.<base>.insteadOf setting
      rewrites a fetch from it: where a mirror is set up so, the fetch
      reads the mirror, and the push goes to the repository the mirror
      copies. Exit 0 when nothing reached BASE since then, no commit
      BRANCH lacks touches its files, and no copy is ahead. Exit 1 when
      one of those is not so, when a copy or BASE itself is gone from its
      remote, when BASE no longer holds what this checkout had of it (it
      was rewritten), and when the commit given is not on BASE.
  catch-up-check.py rules REPO BASE --since COMMIT-or-TIME [--fetch-timeout SECONDS] [PATH...]
      Did the repository's own instructions change? After the same fetch
      of BASE, it compares, between the starting point and BASE, every
      CLAUDE.md, AGENTS.md, and CONTRIBUTING.md at any depth, everything
      under .github and .claude at the top, and each PATH given (a file or
      a folder that holds this repository's rules under another name,
      written from the top of the repository in its own case, or as a full
      path inside the checkout, and with no .. after a name, since where
      that leads depends on whether the name is a link). A link among them
      is compared as the link
      it is, and what it leads to is compared as well, when a commit holds
      that: the link is one more name for it, and a change to it is a
      change to the instructions. Where a link leads is worked out in each
      of the two commits, through any folder on the way that is itself a
      link, and from nothing in the checkout: the script reads commits.
      Such a folder is
      compared as the link it is too: when BASE points it somewhere else,
      the file at the end reads differently though no file changed. A
      submodule on the way that a `..` further on leaves again is stepped
      over, as the checkout steps over it: what the way holds between the
      two is taken as it is written, since nothing of the submodule is
      here to follow. A name only a checkout has (a
      folder, a file, or a link that is not committed, or a name the
      commit holds in another case) is not followed: what stands there is
      not in git. A link whose way goes on past such a name, with a `..`
      somewhere after it, is a `note` that where it leads cannot be told
      from the commits and that it is not compared, and exit 3 when no
      file differs and no link leads elsewhere: it may lead to a file
      that changed. A `note`
      names each link followed, and each link it passes through; each
      one that leads into a submodule, of which the commit it is at is
      compared and no file in it; and each one that in neither commit
      leads to a place that can be compared, because it points outside
      the repository, where nothing is on BASE to compare, leads to
      nothing the commit holds, or passes through more than 40 links.
      Those are not compared, and the `note` says so. Where a link leads
      to another place on BASE than at the starting point, a `note` says
      both (`on BASE, CLAUDE.md leads to v2/rules.md; at the starting
      point it leads to v1/rules.md`), so that the rules are read where
      BASE has them. A way that ends in a submodule is told from another
      by what it holds after the submodule, as it is written (`leads into
      the submodule sub, to v2/rules.md there`), and one that leaves the
      repository by the way from the repository's top as it is written,
      or by the full path a link holds (`leads outside the repository, to
      ../two/rules.md`): nothing of either place is in this repository to
      follow further. Each link that leads elsewhere gets such a note,
      however many there are. A PATH that is in
      neither commit is a `note`, and exit 3 when no file differs and no
      link leads elsewhere: a name
      written wrong would otherwise read as "nothing changed". It prints a
      `reread` line per file that differs and is there, a `removed` line
      per file that is gone, and a `rule` line per commit on BASE's
      first-parent line that changed one of them. The starting point is as
      for `base`. Give it the `fork` that `base` prints: a session read
      the rules in its own checkout, and those are as old as the fork,
      whenever the session was last active. A time that this checkout's
      record of its fetches cannot answer is exit 3. Exit 0 when they are
      as they were, 1 when a file differs, and 1 as well when a link among
      them leads elsewhere on BASE though no file that was compared
      differs (as when BASE puts a file where a folder on its way stood).
  catch-up-check.py pr OWNER/REPO NUMBER --since TIME [--head COMMIT]
      What happened on this pull request or issue since TIME? It asks
      GitHub through `gh` and prints what the thing `is`, its `state` (and
      when and by whom it was merged or closed), and for a pull request its
      `head` commit and branch. Then, oldest first: one `push` line per
      push to that branch after TIME, with who pushed, and one `event`
      line per entry of its timeline after TIME (a comment, a review, a
      label, a request for review, a commit, a force push, a rename, a
      mention from elsewhere, a merge, a close) and per comment on a line
      of the diff, which the timeline does not hold. A comment made before
      TIME and edited after it is listed as edited. Who was merely
      notified is left out. Nothing is left out for being the session's
      own account: the user acts under it too, and a session that was away
      did none of it.
      A commit is listed by the date it was made, which whoever commits
      sets, so one made before TIME and pushed after it is only a `push`
      line. With --head, a head that is not COMMIT counts as something that
      happened, also when no push could be read. At most the newest 100
      pushes are read. When none of that was found and GitHub says the
      thing was updated after TIME, that counts too, with a `note` to read
      its title and description again, or, when a list could not be read,
      to read the comments and reviews themselves. Unverified: that an
      edit to the description moves that time. No pull request was edited
      to see.
      Exit 0 when nothing happened since TIME, 1 when something did. When
      nothing was found and a source could not be read (the pushes to an
      open pull request's branch with no --head to compare, the timeline
      or the comments on the diff, an entry with no time, or no time of
      the thing's own last update), that is exit 3 and not 0. A source
      that could not be read never withholds what the others showed, and
      of a list that fails on a later page, the pages gh had printed by
      then are kept.
  catch-up-check.py related OWNER/REPO NUMBER --since TIME [PATH...]
      Did someone else do the same work, or change what it stands on? For a
      pull request it prints one `closes` line per issue the pull request
      is set to close, with the issue's state; one `also` line per other
      pull request that closes one of those issues; and one `touches` line
      per pull request merged into the repository after TIME that changes
      a file this one changes, the ones that share the most files first.
      For an issue it prints the issue's own `state` and one `also` line
      per pull request that closes it. Each PATH names something the work
      relies on and does not itself change (a file or a folder): a pull
      request merged after TIME that changes one, and none of the work's
      own files, is a `relied-on` line. No command can list what a piece
      of work relies on, so the caller names it, from the top of the
      repository and in its own case, as GitHub names files. A PATH that
      no pull request read changes is looked up in the repository (one
      more call): one it does not hold is a `note`, and exit 3 when there
      is no news.
      A file counts under its old name as well as its new one, for this
      pull request and for a merged one that moved it.
      What counts as news: an issue closed after TIME (the one asked about
      included), another pull request opened, merged, or closed after
      TIME, and every `touches` and `relied-on` line. The merged pull
      requests come from GitHub's search, 500 at most; a pull request with
      more than 100 files, or one that moved a file, has its files read in
      full, up to the 3,000 GitHub lists. An open pull request that
      changes the same files and closes none of the same issues is not
      looked for. How soon after a merge the search shows it is
      unverified: `base` reads the same from git, with no such wait.
      Exit 0 when there is no news, 1 when there is. When there is no news
      and something was read only in part (a list cut short, one that gh
      could not read, or one that GitHub's answer did not hold; this pull
      request's own files; a thing with no time), that is exit 3 and not
      0. What was read before a list failed is still printed and counted,
      and the reading goes on with what is left.
      It costs one call for the thing, up to ten for the search (50 pull
      requests a page, 500 in all), one more for each merged pull request
      that moves a file or changes over 100, and one for each PATH that
      nothing was found to change.

Every subcommand ends with a line that starts with `VERDICT:`. Exit 3 means it
could not tell (a usage error, a file or a git command that failed, a fetch
that failed, a `gh` call that failed, an answer of a shape it does not know,
a source it could read only in part when nothing else was found, or no clue
that gave a time), and the verdict line then starts with `VERDICT: error`. It
never reports "could not tell" as "nothing moved". `gap` changes nothing;
`base` and `rules` change only what their fetch does; `pr` and `related` only
read.
"""

import glob
import json
import os
import posixpath
import re
import signal
import subprocess
import sys
import traceback
import urllib.parse
from datetime import datetime, timedelta, timezone

UTC = timezone.utc
STAMP = re.compile(r"(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d)(?::(\d\d)(?:[.,](\d{1,9}))?)?[ ]?(Z|[+-]\d\d(?::?\d\d)?)\Z")
DATE = re.compile(r"(\d{4})-(\d\d)-(\d\d)\Z")
LISTED = 5   # earlier pauses shown; the rest are counted
SHOWN = 20   # commits that touch the branch's files shown; the rest are counted
LINKS = 40   # links followed on the way to where one link leads; a way with more has no end that is looked for
NAMED = 5    # files named on one line; the rest are counted
FETCH_SECONDS = 120
STOP_SECONDS = 5   # how long a fetch that was stopped is waited for before its pipe is closed
OWN_REFS = "refs/catch-up-check"   # a branch with no copy here is fetched to a ref under this, and deleted from it
GH_SECONDS = 120
PUSHES_READ = 100   # one page of a branch's pushes, newest first
MERGED_PAGES = 10   # pages of 50 merged pull requests read from one search
QUIET = {"mentioned", "subscribed", "unsubscribed"}   # who is notified, which is nothing that happened
ROW_KEYS = {"id", "node_id", "sha", "event", "filename"}   # a row of a list that is read has one of these, and an error's answer none
SLUG = re.compile(r"(?!\.\.?/)[A-Za-z0-9_.-]+/(?!\.\.?\Z)[A-Za-z0-9_.-]+\Z")   # . and .. name no account and no repository
RELATED = """
query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){issueOrPullRequest(number:$n){__typename
  ... on PullRequest{baseRefName changedFiles closingIssuesReferences(first:100){totalCount nodes{...I}}}
  ... on Issue{...I}}}}
fragment I on Issue{number title state stateReason closedAt repository{nameWithOwner}
  closedByPullRequestsReferences(first:100,includeClosedPrs:true){totalCount
    nodes{number title state createdAt mergedAt closedAt author{login} repository{nameWithOwner}}}}
"""
MERGED = """
query($q:String!,$c:String){search(query:$q,type:ISSUE,first:50,after:$c){issueCount pageInfo{hasNextPage endCursor}
  nodes{... on PullRequest{number title mergedAt author{login} repository{nameWithOwner}
    files(first:100){totalCount nodes{path changeType}}}}}}
"""
RULES = (":(top,glob)**/CLAUDE.md", ":(top,glob)**/AGENTS.md", ":(top,glob)**/CONTRIBUTING.md", ":(top).github", ":(top).claude")
HEADER = re.compile(r"\x01([0-9a-f]{40,64})\t([^\t]*)\t([^\t]*)\t(.*)\Z", re.S)


class Failed(Exception):
    """The question could not be answered. The message says why."""
    printed = ""   # what a command had printed by the time it failed


class TimedOut(Failed):
    """A fetch did not finish in the time it was given. Asking the same remote again would wait as long again."""


def parse_time(text, date_alone=False):
    """An aware datetime, or None. A time needs a zone: one without says nothing about when."""
    if not isinstance(text, str):
        return None
    m = STAMP.match(text.strip())
    try:
        if m:
            y, mo, d, h, mi, s, frac, zone = m.groups()
            offset = timedelta(0)
            if zone != "Z":
                digits = zone[1:].replace(":", "")
                offset = timedelta(hours=int(digits[:2]), minutes=int(digits[2:] or 0)) * (-1 if zone[0] == "-" else 1)
            micro = int((frac or "0")[:6].ljust(6, "0"))
            return datetime(int(y), int(mo), int(d), int(h), int(mi), int(s or 0), micro, tzinfo=UTC) - offset
        m = DATE.match(text.strip()) if date_alone else None
        return datetime(int(m.group(1)), int(m.group(2)), int(m.group(3)), tzinfo=UTC) if m else None
    except (ValueError, OverflowError):   # month 13, hour 25, a year before 1
        return None


def show(when):
    return when.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def span(seconds):
    """Days, hours, and minutes, without the units that are zero. Under a minute, seconds."""
    def count(n, unit):
        return f"{n} {unit}" + ("" if n == 1 else "s")
    seconds = int(seconds)
    if seconds < 60:
        return count(seconds, "second")
    minutes = seconds // 60
    parts = [(minutes // 1440, "day"), (minutes % 1440 // 60, "hour"), (minutes % 60, "minute")]
    return " ".join(count(n, unit) for n, unit in parts if n)


def modified(path):
    try:
        return datetime.fromtimestamp(os.stat(path).st_mtime, UTC)
    except OSError as e:
        raise Failed(f"cannot read {path}: {e.strerror}")


def entry_times(path):
    """(times, without, unreadable): each line's own top-level `timestamp`, sorted, and the lines that had none."""
    times, without, unreadable = [], 0, 0
    try:
        with open(path, "rb") as f:
            for line in f:
                if not line.strip():
                    continue
                try:
                    entry = json.loads(line)
                except (ValueError, RecursionError):
                    unreadable += 1
                    continue
                when = parse_time(entry.get("timestamp")) if isinstance(entry, dict) else None
                if when is None:
                    without += 1
                else:
                    times.append(when)
    except OSError as e:
        raise Failed(f"cannot read {path}: {e.strerror}")
    return sorted(times), without, unreadable


def own_transcript():
    """(path, None), or (None, why not): the one transcript named after this session's id."""
    session = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    if not session:
        return None, "CLAUDE_CODE_SESSION_ID is not set"
    if os.sep in session or session.startswith("."):
        return None, "CLAUDE_CODE_SESSION_ID is not a file name"
    root = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")
    found = glob.glob(os.path.join(glob.escape(root), "projects", "*", glob.escape(session) + ".jsonl"))
    if len(found) == 1:
        return found[0], None
    return None, f"{len(found)} files are named {session}.jsonl under {os.path.join(root, 'projects')}"


def git(repo, *args, feed=None):
    """(exit code, output, error text). A byte that is not UTF-8 is kept, so two file names never read as one.
    Git's messages are asked for in English, because two of them are read. Git may not ask at a terminal: in a
    clone made with --filter, reading an object can start a fetch of its own, and that one would wait there."""
    try:
        p = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, errors="surrogateescape",
                           input=feed, stdin=None if feed is not None else subprocess.DEVNULL,
                           env={**os.environ, "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "LC_ALL": "C"})
    except OSError as e:
        raise Failed(f"cannot run git: {e.strerror}")
    return p.returncode, p.stdout, p.stderr.strip()


def reflog_times(repo, ref):
    """[(time, what happened)], newest first, of a ref's moves in this checkout. Empty when it keeps no reflog."""
    code, out, _ = git(repo, "log", "-g", "--format=%gd%x09%gs", "--date=unix", ref, "--")
    moves = []
    for line in out.split("\n") if code == 0 else []:
        m = re.match(r".*@\{(\d+)\}\t(.*)\Z", line)
        if m:
            moves.append((datetime.fromtimestamp(int(m.group(1)), UTC), m.group(2)))
    return moves


def branch_clue(repo, branch):
    """({label: time}, in the order printed) for one local branch."""
    ref = f"refs/heads/{branch}"
    if not valid_branch(branch):
        raise Failed(f"cannot read branch {branch} in {repo}: that is not a branch name")
    code, out, err = git(repo, "log", "-1", "--format=%cI", ref, "--")
    if code != 0:
        raise Failed(f"cannot read branch {branch} in {repo}: {words(repo, err, 'command') if err else 'git log failed'}")
    found = {"newest commit": parse_time(out.strip())}
    moves = reflog_times(repo, ref)
    if moves:
        found["last moved here"] = moves[0][0]
    code, out, _ = git(repo, "remote")
    pushes = [when for remote in (out.split() if code == 0 else [])
              for when, what in reflog_times(repo, f"refs/remotes/{remote}/{branch}") if what.startswith("update by push")]
    if pushes:
        found["last pushed from here"] = max(pushes)
    return {label: when for label, when in found.items() if when is not None}


def pauses(times, now):
    """[(seconds, start, end, still open)], oldest first. The last one runs from the last time to now."""
    found = [((b - a).total_seconds(), a, b, False) for a, b in zip(times, times[1:])]
    if times:
        found.append(((now - times[-1]).total_seconds(), times[-1], now, True))
    return found


def choose(found, threshold, after, now):
    """(the pause to report, the earlier pauses of at least the threshold). The last pause runs to now, which is
    later than AFTER, so there is always one to report."""
    live = [p for p in found if after is None or p[2] > after]
    long = [p for p in live if p[0] >= threshold]
    if long:
        return long[-1], long[:-1]
    return max((p for p in live if (now - p[2]).total_seconds() <= threshold), key=lambda p: (p[0], p[2])), []


def gap_arguments(args):
    """{transcript, branches: [(repo, branch)], notes: [file], threshold, after, now} from the command line."""
    got = {"transcript": None, "branches": [], "notes": [], "threshold": 24.0, "after": None, "now": None}
    repo, used, rest = None, True, list(args)
    while rest:
        flag = rest.pop(0)
        if flag not in ("--transcript", "--repo", "--branch", "--notes", "--threshold", "--after", "--now"):
            raise Failed(f"usage: unknown argument {flag}")
        if not rest or not rest[0]:
            raise Failed(f"usage: {flag} needs a value")
        value = rest.pop(0)
        if flag == "--repo":
            if not used:
                raise Failed(f"usage: --repo {repo} has no --branch")
            repo, used = value, False
        elif flag == "--branch":
            if repo is None:
                raise Failed("usage: --branch comes after the --repo it belongs to")
            got["branches"].append((repo, value))
            used = True
        elif flag == "--notes":
            got["notes"].append(value)
        elif flag == "--threshold":
            try:
                got["threshold"] = float(value)
            except ValueError:
                got["threshold"] = -1.0
            if not 0 < got["threshold"] < 1e6:
                raise Failed(f"usage: --threshold takes a number of hours above zero, not {value}")
        elif flag in ("--after", "--now"):
            got[flag[2:]] = parse_time(value, date_alone=True)
            if got[flag[2:]] is None:
                raise Failed(f"usage: {flag} takes a time with a zone, like 2026-12-06T21:14:00Z, or a date, not {value}")
        elif got["transcript"] is not None:
            raise Failed("usage: one --transcript")
        else:
            got["transcript"] = value
    if not used:
        raise Failed(f"usage: --repo {repo} has no --branch")
    return got


def cmd_gap(args):
    asked = gap_arguments(args)
    now = asked["now"] or datetime.now(UTC)
    threshold = asked["threshold"] * 3600
    if asked["after"] is not None and asked["after"] >= now:
        raise Failed("usage: --after is not before now")

    times = []
    path, why = (asked["transcript"], None) if asked["transcript"] else own_transcript()
    if path is None:
        print(f"clue\ttranscript\tnot read: {why}; pass --transcript")
    else:
        times, without, unreadable = entry_times(path)
        later = [t for t in times if t > now]
        times = [t for t in times if t <= now]
        said = f"{len(times)} entries with a time, {without} without"
        said += f", {unreadable} lines that are not JSON" if unreadable else ""
        said += f", {len(later)} later than now and left out" if later else ""
        if times:
            said += f"; first {show(times[0])}, last {show(times[-1])}"
        elif later:
            said += "; every entry with a time is later than now, so the transcript gives none"
        else:
            said += "; no entry carries a time this script can read, so the transcript gives none (its format may have changed)"
        print(f"clue\ttranscript\t{path}\t{said}; file modified {show(modified(path))}")

    others = []   # (time, what it is), each one something a person or another session can move
    for repo, branch in asked["branches"]:
        found = branch_clue(repo, branch)
        print(f"clue\tbranch\t{repo}\t{branch}\t" + "; ".join(f"{label} {show(when)}" for label, when in found.items()))
        others += [(when, f"branch {branch} in {repo}: {label}") for label, when in found.items()]
    for notes in asked["notes"]:
        when = modified(notes)
        print(f"clue\tnotes\t{notes}\tmodified {show(when)}")
        others.append((when, f"notes {notes}: modified"))

    if times:
        found = pauses(times, now)
        older = [(when, what) for when, what in others if (times[0] - when).total_seconds() >= threshold]
        if asked["after"] is not None and times[0] <= asked["after"]:
            older = []   # that stretch ended at or before --after, like any pause the caller has already looked after
        if older:
            when, what = min(older, key=lambda clue: clue[0])   # of two at the same time, the one named first
            found.insert(0, ((times[0] - when).total_seconds(), when, times[0], False))
            print(f"note\t{what} {show(when)} is {span((times[0] - when).total_seconds())} before the transcript's first entry: the work is older "
                  "than this transcript, so that stretch counts as a pause (a branch or notes file that this session's own work is not on, "
                  "such as a long-lived main, says nothing of it: leave that one out)")
        chosen, earlier = choose(found, threshold, asked["after"], now)
        # The oldest is always listed, first: its start is the time to ask every other question from.
        for pause in earlier if len(earlier) <= LISTED else [earlier[0], None, *earlier[1 - LISTED:]]:
            if pause is None:
                print(f"pause\t{len(earlier) - LISTED} more earlier pause(s) of at least the threshold, after that one, are not listed")
            else:
                print(f"pause\t{span(pause[0])}\t{show(pause[1])}\t{show(pause[2])}\tearlier, and at least the threshold")
        seconds, start, end, still_open = chosen
        inside = "during the pause: the transcript shows this session wrote nothing then, so someone else did that"
        if older and end == times[0]:
            inside = "before the transcript's first entry, where the transcript cannot say who did that"
        for when, what in others:
            if start + timedelta(minutes=1) < when < end - timedelta(minutes=1):
                print(f"note\t{what} {show(when)}, {inside}")
    else:
        usable = [(when, what) for when, what in others if when <= now]
        if not usable:
            raise Failed("no clue gave a time: pass --transcript, a --repo with a --branch, or --notes")
        start, what = min(usable, key=lambda clue: clue[0])   # of two at the same time, the one named first
        seconds, end, still_open, earlier = (now - start).total_seconds(), now, True, []
        print(f"note\tno transcript time, so the earliest of the other clues is taken ({what}): any of them can be moved by someone else")

    print(f"last active\t{show(start)}")
    if not still_open:
        print(f"resumed\t{show(end)}\t{span((now - end).total_seconds())} ago")
    print(f"now\t{show(now)}")
    print(f"away\t{span(seconds)}")
    print(f"check from\t{show(earlier[0][1] if earlier else start)}\t"
          + ("the start of the oldest pause of at least the threshold" if earlier else "the time it was last active"))
    over = seconds >= threshold
    print(f"VERDICT: away {span(seconds)}, {'at or over' if over else 'under'} the {asked['threshold']:g} hour threshold")
    return 1 if over else 0


def plain(text):
    """Text that came from git, fit to print in one field of one line."""
    text = text.encode("utf-8", "backslashreplace").decode("utf-8")
    return "".join(c if c.isprintable() else "?" for c in text)


def first_line(text):
    return text.strip().split("\n")[0] if text.strip() else "no message"


def repository(repo):
    if not repo:   # git -C "" is the folder this was started in, which nobody named
        raise Failed("usage: REPO is empty")
    code, _, err = git(repo, "rev-parse", "--git-dir")
    if code != 0:
        raise Failed(f"cannot read {repo} as a git repository: {spoken(err)}")   # no settings to list: it is no repository


def commit_of(repo, rev):
    """The commit a name stands for, or None."""
    code, out, _ = git(repo, "rev-parse", "--verify", "--quiet", "--end-of-options", rev + "^{commit}")
    return out.strip() if code == 0 and out.strip() else None


def valid_branch(name):
    """A branch name is fit to put in a refspec when git takes it as one: not a revision like topic^, and not empty."""
    try:
        return bool(name) and subprocess.run(["git", "check-ref-format", f"refs/heads/{name}"], capture_output=True,
                                              stdin=subprocess.DEVNULL).returncode == 0
    except OSError as e:
        raise Failed(f"cannot run git: {e.strerror}")


def branch_head(repo, branch):
    """The commit a local branch is at. The name is a branch's and nothing else: topic^ is not one."""
    if not valid_branch(branch):
        raise Failed(f"usage: {branch} is not a branch name")
    head = commit_of(repo, f"refs/heads/{branch}")
    if head is None:
        raise Failed(f"{repo} has no local branch {branch}")
    return head


def remote_of(repo, ref):
    """The remote a branch named like origin/main is on, or Failed."""
    code, out, _ = git(repo, "remote")
    names = [name for name in out.split("\n") if name and ref.startswith(name + "/")] if code == 0 else []
    if not names:
        raise Failed(f"{ref} is on no remote of this repository: name a remote's branch, like origin/main")
    remote = max(names, key=len)
    if not valid_branch(ref[len(remote) + 1:]):
        raise Failed(f"usage: {ref[len(remote) + 1:]} is not a branch name")
    return remote


def fetch_refs(repo, remote, refspecs, seconds, final=False):
    """(exit code, git's error text) of one fetch of the refspecs given, and of nothing else: no other branch, no
    tag, no FETCH_HEAD, nothing dropped, and no ref written but the one each refspec names, whatever the user's
    settings say (--refmap= keeps a remote's own fetch setting from being applied as well, which with a mirror's
    setting would move a local branch). Failed when it does not finish in SECONDS. With FINAL, REMOTE is an address
    that is read as it is written: git would rewrite it by a url.<base>.insteadOf setting and read another
    repository, where a mirror is fetched from and the first repository pushed to. So git is given a name that
    no setting knows, and one more setting that rewrites that name to the address. Git rewrites an address once."""
    env, asked = {**os.environ, "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "LC_ALL": "C"}, remote
    if final:
        asked, n = f"catch-up-check-{os.urandom(8).hex()}:", env.get("GIT_CONFIG_COUNT", "")
        n = int(n) if n.isdigit() else 0
        env.update({"GIT_CONFIG_COUNT": str(n + 1), f"GIT_CONFIG_KEY_{n}": f"url.{remote}.insteadOf", f"GIT_CONFIG_VALUE_{n}": asked})
    command = ["git", "-C", repo, "fetch", "--no-prune", "--no-prune-tags", "--no-tags", "--no-recurse-submodules",
               "--no-write-fetch-head", "--no-auto-maintenance", "--refmap=", "--quiet", "--end-of-options", asked, *refspecs]
    try:
        # Its own process group, so that a helper it starts (ssh, a credential prompt) is stopped with it.
        p = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True,
                             errors="surrogateescape", start_new_session=True, env=env)
    except OSError as e:
        raise Failed(f"cannot run git: {e.strerror}")
    try:
        _, err = p.communicate(timeout=seconds)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except OSError:
            p.kill()
        try:
            p.communicate(timeout=STOP_SECONDS)
        except subprocess.TimeoutExpired:
            p.stderr.close()   # a helper that left the group still holds the pipe open: it is not waited for
            p.poll()
        raise TimedOut(f"git fetch {remote} did not finish in {seconds:g} seconds, so what this checkout knows of {remote} may be stale "
                     "(a fetch that waits on a passphrase or an approval nobody gives looks like this)")
    return p.returncode, err


def words(repo, text, by_hand="fetch"):
    """The first line of TEXT, which git said of a command that failed, as it may be printed: of a fetch, or of
    another command, which in a clone made with --filter can start a fetch of its own. Git leaves the name and
    password of an address out of most of what it says, and not of all: of a git:// address it cannot look up it says
    `unable to look up NAME:PASSWORD@HOST`, with what was written %40 as @ and the rest cut off where a %2F stood,
    and it hands ssh the same. No pattern takes every such form out. So where an address in the settings git reads
    for the repository may hold a password (a colon between :// and the first slash, written as it is or as %3A,
    which git reads as one, and an @ anywhere after it, which an address with a port and an @ in its path fits as
    well), none of git's words are printed, and neither are they where those settings cannot be listed. An @ anywhere
    after the :// of an http or https address counts as a password too, whatever the case of the scheme: a token
    stands before the host as the whole credential, with a / in it or without one, and git names it when it wants a
    password that it may not ask for (`could not read Password for 'https://TOKEN@host'`). An address with an @ in
    its path fits that as well. TEXT itself is read as git said it: only what is printed goes through here, and
    spoken() looks at that once more. BY_HAND is what the reader can run to see git's words. How git reads each form
    named here, and what it says when it wants a password, is what tests/catch-up/probe-git-names-a-token.sh shows
    for the git at hand."""
    code, out, _ = git(repo, "config", "--list", "-z")
    if code != 0:
        return "what git said is not printed: the settings git reads for this repository could not be listed, so whether an address in them holds a password is not known"
    # A password with a / in it is one too, though git reads it as a path.
    if re.search(r"://[^/\x00\n]*:[^\x00\n]*@|(?i:https?)://[^\x00\n]*@|://[^/\x00\n]*%3[Aa][^\x00\n]*@", out):
        return f"what git said is not printed, since an address in the settings git reads for this repository may hold a password: the same {by_hand} by hand shows it"
    return spoken(text, by_hand)


def spoken(text, by_hand="command"):
    """The first line of TEXT, which git said, unless that line itself holds an http, https, ftp, or ftps address
    with an @ in it. Git takes the name for an address from a credential.username setting or from a credential
    helper as well, neither of which is an address in the settings, and says the same words of it (`could not read
    Password for 'https://TOKEN@host'`, and the same for http and ftp). It also prints an https address whole when
    the name before the host holds a /. So such a line is not printed, whatever the settings hold. An ssh address
    holds a user name and no password, and is printed. Git also quotes the whole line of a credential helper that
    tells it to quit (`credential helper '...' told us to quit`), and a helper's line can hold a password: a line
    that quotes one is not printed either."""
    line = first_line(text)
    if re.search(r"(?i:https?|ftps?)://[^\s'\"]*@", line):
        return f"what git said is not printed, since its own words hold a name or a token in an address: the same {by_hand} by hand shows it"
    if "credential helper '" in line:
        return f"what git said is not printed, since it quotes a credential helper's line, which can hold a password: the same {by_hand} by hand shows it"
    return line


def fetch(repo, remote, branches, seconds):
    """Bring this checkout's copy of each of BRANCHES on REMOTE up to date, and nothing else. (the branches REMOTE
    does not have, the ones fetched). Git names a missing branch and fetches nothing, so each one costs another try."""
    missing, left, again = [], list(branches), True
    while left:
        code, err = fetch_refs(repo, remote, [f"+refs/heads/{branch}:refs/remotes/{remote}/{branch}" for branch in left], seconds)
        if code == 0:
            break
        if again and re.search(r"cannot lock ref '[^']*': is at ", err):
            # Another fetch stored the same branch in the same moment (a second session in this repository, or
            # in a worktree of it). The next try finds what that one stored. It is made once.
            again = False
            continue
        gone = re.search(r"couldn't find remote ref refs/heads/(.+)$", err, re.M)
        if not gone or gone.group(1) not in left:
            raise Failed(f"git fetch {remote} failed, so what this checkout knows of {remote} may be stale: {words(repo, err)}")
        missing.append(gone.group(1))
        left.remove(gone.group(1))
    return missing, left


def setting(repo, key):
    """One value of the repository's git settings, the last when it has several, or "" when it has none."""
    code, out, _ = git(repo, "config", "--get", key)
    return out.strip() if code == 0 else ""


def settings(repo, key):
    """Every value the repository's git settings give one key, first to last."""
    code, out, _ = git(repo, "config", "--get-all", "-z", key)
    return [value for value in out.split("\0") if value] if code == 0 else []


def remotes_of(repo):
    code, out, _ = git(repo, "remote")
    return [name for name in out.split("\n") if name] if code == 0 else []


def upstreams_of(repo, branch):
    """[(the remote or address, the ref there, this checkout's copy of it named like origin/topic or None)], one
    for each ref BRANCH is set to merge from: git's own upstream is the first of them, and a branch may be set to
    merge from more. Empty when it has none on a remote. The copy is named only when it is the remote's branch
    under the remote's own name, refs/remotes/<remote>/<branch>, which a fetch by name brings up to date. An
    upstream kept anywhere else (a pull request's ref under refs/pull/, or under origin/pr/, or a mirror's local
    branch), or nowhere (as `gh pr checkout` leaves a fork's pull request), has no such copy, and neither has a
    second ref to merge from, which git names no copy for: each is asked for by its own name on the remote."""
    remote = setting(repo, f"branch.{branch}.remote")
    if not remote or remote == ".":
        return []
    code, out, _ = git(repo, "for-each-ref", "--format=%(upstream)", f"refs/heads/{branch}")
    found = []
    for ref in dict.fromkeys(settings(repo, f"branch.{branch}.merge")):
        name = ref[len("refs/heads/"):] if ref.startswith("refs/heads/") else None
        kept = name is not None and code == 0 and out.strip() == f"refs/remotes/{remote}/{name}"
        found.append((remote, ref, f"{remote}/{name}" if kept else None))
    return found


def hidden(repo, text, address):
    """Git's words about a fetch from an address, without the address: it may hold a password. Git prints an address
    with the name and password taken out of it, and prints the one a url.<base>.insteadOf setting rewrites it to,
    so each of those forms is taken out as well."""
    forms = [address, aliased(repo, address, "insteadof") or address]
    forms += [re.sub(r"://[^/]*@", "://", form) for form in forms]
    for form in dict.fromkeys(forms):
        text = text.replace(form, "that address")
    return re.sub(r"://[^/@\s]+@", "://", text)


def pushes_elsewhere(repo, remote, address=False):
    """The addresses a push to REMOTE goes to that a fetch from it does not come from, each as git has rewritten
    it. This checkout's copy of a branch on REMOTE is then what was pushed there, and the fetch reads a place the
    branch may never have been. A remote with several url values is fetched from at the first of them and pushed
    to at each. With ADDRESS, REMOTE is an address and no remote's name."""
    if address:
        return [url for url in [pushed_at(repo, remote)] if url != (aliased(repo, remote, "insteadof") or remote)]
    to, at = git(repo, "remote", "get-url", "--push", "--all", remote), git(repo, "remote", "get-url", remote)
    if to[0] != 0 or at[0] != 0:
        return []
    return [url for url in dict.fromkeys(to[1].split("\n")) if url and url not in at[1].split("\n")]


def aliased(repo, address, kind):
    """ADDRESS as the url.<base>.<KIND> settings rewrite it (KIND is insteadof or pushinsteadof): the longest of
    their values that ADDRESS starts with is replaced by its base, and of two as long the first. None when no
    value fits."""
    code, out, _ = git(repo, "config", "--get-regexp", "-z", rf"^url\..*\.{kind}$")
    start, base = "", ""
    for entry in out.split("\0") if code == 0 else []:
        key, _, value = entry.partition("\n")
        if value and address.startswith(value) and len(value) > len(start):
            start, base = value, key[len("url."):-len("." + kind)]
    return base + address[len(start):] if start else None


def pushed_at(repo, address):
    """The address a push to ADDRESS goes to, when ADDRESS is no remote's name: as a url.<base>.pushInsteadOf
    setting rewrites it, or else as a url.<base>.insteadOf setting does, or else as it is written. A push to a
    remote with a name is rewritten by git itself, in what `git remote get-url --push` prints."""
    return aliased(repo, address, "pushinsteadof") or aliased(repo, address, "insteadof") or address


def sweep(repo):
    """Delete the refs of this script's own that a run left behind when it was stopped before it could. Each is
    named after the process that made it, so one whose process is gone has no reader. A ref of a run that is
    still going, beside this one, is left alone, and so is a ref of that very name, which no run of this script
    made. Every `base` run starts with this, whether it will fetch into such a ref or not."""
    if os.name != "posix":   # elsewhere signal 0 is no question: it is sent
        return
    code, out, _ = git(repo, "for-each-ref", "--format=%(refname)", f"{OWN_REFS}/")
    for ref in out.split("\n") if code == 0 else []:
        made_by = re.fullmatch(rf"{OWN_REFS}/(\d+)-[0-9a-f]{{8}}", ref)
        if not made_by:   # a run names its ref in that one way, so no run made this one
            continue
        try:
            os.kill(int(made_by.group(1)), 0)   # signal 0 asks whether the process is there, and sends nothing
        except (ProcessLookupError, OverflowError):   # no process has a number too large to be one
            git(repo, "update-ref", "-d", ref)
        except OSError:   # it is there, and another user's
            pass


def fetch_apart(repo, remote, ref, seconds, address=False, final=False):
    """The commit REMOTE has at REF, or None when it has no such ref. It is fetched into a ref of this run's own,
    which is deleted again before this returns: the commits stay, and no ref of the user's is written. With
    ADDRESS, REMOTE is an address and no remote's name, and no message names it. With FINAL, it is an address a
    push goes to, and is read as it is written (see fetch_refs)."""
    code, _, _ = git(repo, "check-ref-format", ref)
    if code != 0 or not ref.startswith("refs/"):
        raise Failed(f"the upstream this checkout has set for the branch, {ref}, is not a ref's full name")
    # Two runs at once in one repository, each for a branch of its own, must not read each other's ref.
    own = f"{OWN_REFS}/{os.getpid()}-{os.urandom(4).hex()}"
    try:
        try:
            code, err = fetch_refs(repo, remote, [f"+{ref}:{own}"], seconds, final)
        except Failed as e:
            raise Failed(hidden(repo, str(e), remote) if address else str(e))
        if code != 0 and re.search(r"couldn't find remote ref ", err):
            return None
        sha = commit_of(repo, own) if code == 0 else None
        if sha is None and git(repo, "show-ref", "--verify", "--quiet", OWN_REFS)[0] == 0:
            # Git's own words for this name the remote and a prune, and neither is the matter.
            raise Failed(f"a ref named {OWN_REFS} is in the way of the ref this run fetches into, and no run of this script "
                         f"made it, so it is left as it is: git update-ref -d {OWN_REFS} deletes it")
        if sha is None:
            said = hidden(repo, words(repo, err), remote) if address else words(repo, err)
            raise Failed(f"git fetch of {ref} from {'that address' if address else remote} failed, so what was pushed there could not be read: {said}")
        return sha
    finally:
        git(repo, "update-ref", "-d", own)


def refresh(repo, base, others, seconds):
    """Fetch BASE and each of OTHERS (remote branches, named like origin/topic), by name. (the commit this checkout
    had for BASE before, the commit it has now or None when BASE's remote no longer has the branch, the ones of
    OTHERS that their remote does not have, {each of OTHERS that could not be asked about: why}). A fetch from
    BASE's remote that fails is a failure of the whole command: a stale base would read as "nothing moved". One
    from another remote that fails is a note, so that what the base shows is still printed. So is one of OTHERS
    on BASE's remote that cannot be fetched when BASE itself can: git exits 1 when one of the branches asked for
    cannot be stored here, whether it stored the others or not, so each is then asked for alone, BASE first."""
    remote = remote_of(repo, base)
    was = commit_of(repo, f"refs/remotes/{base}")
    wanted = {}
    for ref in dict.fromkeys([base, *others]):
        name = remote_of(repo, ref)
        wanted.setdefault(name, []).append(ref[len(name) + 1:])
    lost, unread = [], {}

    def left_out(refs, said):
        print(f"note\t{plain(said)}")
        unread.update({ref: said for ref in refs})

    for name, branches in wanted.items():
        try:
            missing, got = fetch(repo, name, branches, seconds)
        except Failed as e:
            if name != remote:
                left_out([f"{name}/{branch}" for branch in branches], f"{name} could not be fetched from, so the branch's copy there is not compared ({e})")
                continue
            if len(branches) == 1 or isinstance(e, TimedOut):
                raise
            missing, got = fetch(repo, name, branches[:1], seconds)   # BASE is the first of them, and its failure is the command's
            for branch in branches[1:]:
                try:
                    gone, came = fetch(repo, name, [branch], seconds)
                except Failed as alone:
                    left_out([f"{name}/{branch}"], f"{name}/{branch} could not be fetched, so it is not compared ({alone})")
                    continue
                missing, got = missing + gone, got + came
        lost += [f"{name}/{branch}" for branch in missing]
        print(f"fetched\t{plain(name)}\t{', '.join(plain(branch) for branch in got) or 'nothing: it has none of the branches asked for'}")
    if base in lost:
        if was is None:
            raise Failed(f"{remote} has no branch {base[len(remote) + 1:]}")
        return was, None, lost, unread
    return was, commit_of(repo, f"refs/remotes/{base}"), lost, unread



def pushed_as(repo, remote, branch):
    """(the branches on REMOTE that a push of BRANCH there writes by the remote.REMOTE.push settings, the settings
    among them that this script cannot read). Git pushes by every setting that fits, so each one is read: a
    branch given by its full name, as heads/BRANCH, by its short name, or as HEAD or @ when REPO has BRANCH
    checked out; one * on each side; and a place given with no refs/ before it. Git takes such a place as the
    ref of the remote that the name fits, when there is one, and as a branch when there is none and what is
    pushed is a branch. So a place heads/NAME is the branch NAME where the remote holds one and the branch
    heads/NAME where it does not, and both are asked for. A place outside refs/heads/ is no copy of a branch,
    and neither is a tag the name fits. A setting that names what to push by something after a name (topic~1,
    @{u}) is one this script cannot read: it counts when the name is BRANCH's, or there is none, and one that
    names another branch so pushes nothing of BRANCH's. A setting that begins with ^ keeps a push made by these
    settings from a ref of the remote, and is passed over: BRANCH may have been pushed to that ref before the
    setting was made, or by a push that names the place."""
    full, names, unread = f"refs/heads/{branch}", [], []
    code, out, _ = git(repo, "symbolic-ref", "--quiet", "HEAD")
    forms = {full, f"heads/{branch}", branch} | ({"HEAD", "@"} if code == 0 and out.strip() == full else set())
    for value in settings(repo, f"remote.{remote}.push"):
        src, colon, dst = value.lstrip("+").partition(":")
        if not src or src.startswith("^"):   # every branch the remote has by the same name, a deletion, and a ref the settings do not push to
            continue
        if re.search(r"[~^]|@\{", src):
            if re.split(r"[~^]|@\{", src, maxsplit=1)[0] in forms | {""}:
                unread.append(value)
            continue
        dst = dst if colon else src
        if "*" in src:
            before, _, after = src.partition("*")
            if not (full.startswith(before) and full.endswith(after) and len(full) >= len(before) + len(after)) or "*" not in dst:
                continue
            dst = dst.replace("*", full[len(before):len(full) - len(after)], 1)
        elif src not in forms:
            continue
        name = dst[len("refs/heads/"):] if dst.startswith("refs/heads/") else None if dst.startswith("refs/") or dst in ("HEAD", "@") else dst
        places = [name[len("heads/"):], name] if name and name.startswith("heads/") and not dst.startswith("refs/") else [name]
        names += [place for place in places if place and place != branch and valid_branch(place)]
    return list(dict.fromkeys(names)), unread


def copies(repo, branch, base):
    """(known, asked, apart, unread). ASKED are the remote branches that may be BRANCH's own copy: each ref it is
    set to merge from, a branch of its name on the remote git would push it to, each branch a push setting of
    that remote renames it to, one of its name that this checkout knows on any remote, and one of its name on
    BASE's remote, known here or not. KNOWN are the ones of them that this checkout has a record of, so that one
    of those missing from its remote was deleted there. APART are the places with no remote branch to fetch into,
    each (the remote or address, the ref there, how to name the two, whether the remote is an address, whether
    it is an upstream). UNREAD are the push settings of that remote that could not be read. BASE is never a copy."""
    remotes = remotes_of(repo)
    found, also, apart, unread = [], [], [], []
    upstreams = upstreams_of(repo, branch)
    found += [copy for _, _, copy in upstreams if copy]
    for remote in remotes:
        if commit_of(repo, f"refs/remotes/{remote}/{branch}"):
            found.append(f"{remote}/{branch}")
    # Where a push goes. Git names the remote when a setting does (branch.BRANCH.pushRemote, or else
    # remote.pushDefault, or else the branch's own remote). With none of them it pushes to the one remote there is,
    # or else to origin. The ref it names for a push (%(push:remoteref)) is the one that the first push setting of
    # that remote gives, and only for a setting that spells the branch out in full, so the settings are read here
    # (pushed_as). Its %(push) is not asked: that is empty under git's default push.default, and for a remote that
    # is an address or is set to fetch one branch only.
    code, out, _ = git(repo, "for-each-ref", "--format=%(push:remotename)", f"refs/heads/{branch}")
    named = out.strip() if code == 0 else ""
    goes = named or (remotes[0] if len(remotes) == 1 else "origin")
    if goes in remotes:
        also.append(f"{goes}/{branch}")
        names, unread = pushed_as(repo, goes, branch)
        for copy in [f"{goes}/{name}" for name in names]:
            (found if commit_of(repo, f"refs/remotes/{copy}") else also).append(copy)
    known = [ref for ref in dict.fromkeys(found) if ref != base]
    asked = [ref for ref in dict.fromkeys(known + also + [f"{remote_of(repo, base)}/{branch}"]) if ref != base]
    for remote, ref, copy in upstreams:
        if copy:
            continue
        name = f"{remote}/{ref[len('refs/heads/'):]}" if remote in remotes and ref.startswith("refs/heads/") else None
        if name is None or (name != base and name not in asked):
            # An address may hold a password, so it is not printed.
            label = f"{plain(remote)} {plain(ref)}" if remote in remotes else f"{plain(ref)} at the address {branch} has as its remote"
            apart.append((remote, ref, label, remote not in remotes, True))
        elif name != base and name not in known:
            # Asked for by its name already. The branch's own settings say it was there, so that missing from its
            # remote it is gone, though this checkout kept no record of it (a clone of one branch, a shallow one).
            known.append(name)
    # An address that git would push the branch to, and that is no remote's name, is read where a push to it goes.
    # When the branch's upstream is that ref at that address, the upstream above is read at both.
    if named and named != "." and named not in remotes and (named, f"refs/heads/{branch}") not in [place[:2] for place in apart]:
        apart.append((named, f"refs/heads/{branch}", f"refs/heads/{plain(branch)} at the address {branch} is set to be pushed to", True, False))
    return known, asked, apart, unread


def count(repo, *revs):
    code, out, err = git(repo, "rev-list", "--count", *revs, "--")
    if code != 0:
        raise Failed(f"git rev-list failed in {repo}: {words(repo, err, 'command')}")
    return int(out.strip())


def on(repo, commit, base_sha):
    """Is the commit on the history of the base?"""
    code, _, err = git(repo, "merge-base", "--is-ancestor", commit, base_sha)
    if code not in (0, 1):
        raise Failed(f"git merge-base failed in {repo}: {words(repo, err, 'command')}")
    return code == 0


def held_at(repo, ref, when):
    """The commit this checkout's copy of a remote branch held at a time, by the reflog git keeps of its fetches.
    None when the reflog cannot say: it is empty, the copy first came here later, or its oldest entry is later
    than the time. What the copy held before that oldest entry is no answer: entries expire, and it may be far
    newer than the time asked about."""
    seconds = int(when.timestamp())
    if seconds < 100000000:   # git reads a smaller number between the braces as a count of moves, not as a time
        return None
    code, out, err = git(repo, "rev-parse", "--verify", f"{ref}@{{{seconds}}}^{{commit}}")
    return out.strip() if code == 0 and out.strip() and "only goes back to" not in err else None


SINCE_USAGE = "usage: --since takes a commit of this repository, or a time with a zone, or a date, and {} is none of them"


def since_given(repo, since):
    """The commit --since names, when it names one and not a time, read before the fetch so that a wrong one is
    refused before anything is fetched. None for a time, and for a commit's id that this checkout does not have
    yet, which the fetch may bring. A remote's branch is refused, by its own name (origin/main, @{upstream}) or
    with something after it (origin/main~2, @{upstream}^0, origin/main@{1}): every fetch moves it, this command's
    and any earlier run's, so it would name what the last fetch brought, and nothing could have moved since
    that. Git names no ref for such a value taken whole, so every start of it that could be a name by itself is
    asked about as well: the part before each ~, ^, :, and @{."""
    if since is None or parse_time(since, date_alone=True) is not None:
        return None
    names = [since]
    for mark in re.finditer(r"[~^:]|@\{", since):
        names.append(since[:mark.start()])
    for name in dict.fromkeys(names):
        code, out, _ = git(repo, "rev-parse", "--symbolic-full-name", name) if name and not name.startswith("-") else (1, "", "")
        if code == 0 and out.strip().startswith("refs/remotes/"):
            raise Failed(f"usage: --since {since} names a remote's branch, which every fetch moves, this command's own included: after one run "
                         "it is what that run brought, and nothing has moved since that. Give the commit's id, or a time")
    sha = commit_of(repo, since)
    if sha is None and not re.fullmatch(r"[0-9a-fA-F]{7,64}", since):
        raise Failed(SINCE_USAGE.format(since))
    return sha


def since_point(repo, base, since, given, fork=None, branch=None):
    """(commit, how it was chosen) for --since. GIVEN is since_given()'s answer from before the fetch, and FORK
    is where to start when a time cannot be answered."""
    when = parse_time(since, date_alone=True)
    if when is None:
        sha = given or commit_of(repo, since)   # an id this checkout lacked before the fetch may be here after it
        if sha is None:
            raise Failed(SINCE_USAGE.format(since))
        return sha, "the commit given" if sha.startswith(since.lower()) else f"the commit given: {plain(since)}"
    if when > datetime.now(UTC):
        raise Failed(f"usage: --since {show(when)} is later than now")
    sha = held_at(repo, f"refs/remotes/{base}", when)
    if sha is not None:
        return sha, f"what this checkout's copy of {base} held at {show(when)}, by its record of fetches"
    if fork is None:
        raise Failed(f"this checkout has no record of what {base} held at {show(when)}: give --since a commit, "
                     "the one the work left the base at, which `base` prints as `fork`")
    return fork, f"where {branch} left {base}: this checkout has no record of what {base} held at {show(when)}"


def changes(repo, old, new, paths=()):
    """[(status letter, file)] that differ between two commits or trees, with every name from the top of the checkout."""
    code, out, err = git(repo, "diff-tree", "-r", "--no-renames", "--name-status", "-z", old, new, "--", *paths)
    if code != 0:
        raise Failed(f"git diff-tree failed in {repo}: {words(repo, err, 'command')}")
    tokens = out.split("\0")
    return list(zip(tokens[0::2], tokens[1::2]))


def uncommitted(repo, branch):
    """The files REPO's checkout holds changed and not committed, new ones included, each named from the top. None
    when REPO has another branch checked out, or no checkout: then nobody here can say what is uncommitted on it."""
    code, out, _ = git(repo, "symbolic-ref", "-q", "HEAD")
    code2, inside, _ = git(repo, "rev-parse", "--is-inside-work-tree")
    if code != 0 or out.strip() != f"refs/heads/{branch}" or code2 != 0 or inside.strip() != "true":
        return None
    # A file monitor that reports no change would hide an edit, so it is not asked.
    code, out, err = git(repo, "-c", "core.fsmonitor=false", "status", "--porcelain=v1", "-z", "--untracked-files=all",
                         "--no-renames", "--ignore-submodules=none")
    if code != 0:
        raise Failed(f"git status failed in {repo}: {words(repo, err, 'command')}")
    return {entry[3:] for entry in out.split("\0") if len(entry) > 3}


def landings(repo, revs, paths=()):
    """[(commit, time, author, subject, [files])], newest first: the commits of revs on the first-parent line, each
    with the files it changes against its first parent, so a merge carries everything it brought in. With paths,
    only the commits that change one of them, and only those files."""
    # Every setting that could change what this prints is named here: the output is parsed.
    code, out, err = git(repo, "log", "--first-parent", "--diff-merges=first-parent", "--no-renames", "--no-relative",
                         "--ignore-submodules=none", "--no-color", "--no-show-signature", "--name-only", "-z",
                         "--format=%x01%H%x09%cI%x09%an%x09%s", *revs, "--", *paths)
    if code != 0:
        raise Failed(f"git log failed in {repo}: {words(repo, err, 'command')}")
    found, after_header = [], False
    for token in out.split("\0"):
        if after_header and token.startswith("\n"):
            token = token[1:]   # git puts one newline between a commit's line and its first file
        m = HEADER.match(token)
        if m:
            found.append((m.group(1), parse_time(m.group(2)), m.group(3), m.group(4), []))
        elif token and found:
            found[-1][4].append(token)
        after_header = bool(m)
    return found


def describe(entry):
    commit, when, author, subject, _ = entry
    return f"{commit[:12]}\t{show(when) if when else 'no date'}\t{plain(author)}\t{plain(subject)}"


def named(files):
    return ", ".join(plain(f) for f in files[:NAMED]) + (f", and {len(files) - NAMED} more" if len(files) > NAMED else "")


def split_arguments(args, flags, dash=""):
    """(the plain arguments, {flag: value}) where each flag takes one value and is given once. DASH is what to say
    of an argument that starts with a dash and is no flag, when the command takes names that may start with one."""
    words, got, rest = [], {}, list(args)
    while rest:
        word = rest.pop(0)
        if word in flags:
            if not rest:
                raise Failed(f"usage: {word} needs a value")
            if word in got:
                raise Failed(f"usage: one {word}")
            got[word] = rest.pop(0)
        elif word.startswith("-"):
            raise Failed(f"usage: unknown argument {word}" + dash.format(word))
        else:
            words.append(word)
    return words, got


def fetch_seconds(got):
    value = got.get("--fetch-timeout")
    if value is None:
        return FETCH_SECONDS
    try:
        seconds = float(value)
    except ValueError:
        seconds = -1.0
    if not 0 < seconds < 1e6:
        raise Failed(f"usage: --fetch-timeout takes a number of seconds above zero, not {value}")
    return seconds


def gone(base):
    print(f"note\t{base} is gone from its remote: the branch was deleted or renamed there")
    print(f"VERDICT: {base} is gone from its remote")
    return 1


def rewritten(repo, base, was, base_sha):
    """Print a note, and say so, when BASE no longer holds the commit this checkout had for it before the fetch."""
    if was is None or was == base_sha or on(repo, was, base_sha):
        return False
    print(f"note\t{base} was rewritten: this checkout had it at {was[:12]}, which it no longer holds")
    return True


def shallow(repo):
    code, out, _ = git(repo, "rev-parse", "--is-shallow-repository")
    if code == 0 and out.strip() == "true":
        print("note\tthis checkout is shallow: counts and lists stop where its history does")


def cmd_base(args):
    words, got = split_arguments(args, ("--since", "--fetch-timeout"))
    if len(words) != 3:
        raise Failed("usage: base REPO BASE BRANCH [--since COMMIT-or-TIME] [--fetch-timeout SECONDS]")
    repo, base, branch = words
    seconds = fetch_seconds(got)
    repository(repo)
    sweep(repo)
    head = branch_head(repo, branch)
    given = since_given(repo, got.get("--since"))
    known, asked, apart, settings_unread = copies(repo, branch, base)
    was, base_sha, lost, unread = refresh(repo, base, asked, seconds)
    if base_sha is None:
        return gone(base)
    print(f"base\t{base}\t{base_sha}")
    shallow(repo)
    code, out, _ = git(repo, "merge-base", base_sha, head)
    if code != 0 or not out.strip():
        raise Failed(f"{branch} and {base} share no history")
    fork = out.split()[0]
    print(f"fork\t{fork}\twhere {branch} left {base}")
    start, how = since_point(repo, base, got["--since"], given, fork, branch) if "--since" in got else (fork, f"where {branch} left {base}")
    print(f"since\t{start}\t{how}")
    found = []   # what moved, for the verdict

    behind, ahead = count(repo, base_sha, "^" + head), count(repo, head, "^" + base_sha)
    print(f"behind\t{behind}\tcommit(s) on {base} that {branch} lacks")
    print(f"ahead\t{ahead}\tcommit(s) on {branch} that {base} lacks")
    moved = count(repo, base_sha, "^" + start)
    print(f"moved\t{moved}\tcommit(s) reached {base} since then, {count(repo, '--first-parent', base_sha, '^' + start)} of them on its first-parent line")
    mine = {name for _, name in changes(repo, fork, head)}
    loose = uncommitted(repo, branch)
    only_here = len((loose or set()) - mine)
    mine |= loose or set()
    print(f"files\t{len(mine)}\tfile(s) {branch} changes" + (f", {only_here} of them not committed" if only_here else ""))
    if loose is None:
        print(f"note\t{repo} does not have {branch} checked out, so files changed and not committed are not counted")
    touching = []
    for entry in landings(repo, [base_sha, "^" + head]):
        shared = [name for name in entry[4] if name in mine]
        if shared:
            touching.append((entry, shared))
    for entry, shared in touching[:SHOWN]:
        print(f"touch\t{describe(entry)}\t{named(shared)}")
    if len(touching) > SHOWN:
        print(f"touch\t{len(touching) - SHOWN} older commit(s) that touch its files are not listed")
    if moved:
        found.append(f"{moved} commit(s) reached {base} since then")
    if touching:
        found.append(f"{len(touching)} commit(s) that {branch} lacks touch files it changes")
    if rewritten(repo, base, was, base_sha):
        found.append(f"{base} was rewritten")
    if not on(repo, start, base_sha):
        print(f"note\t{start[:12]} is not on {base}: {base} was rewritten since, or that commit was never on it")
        found.append(f"{base} does not hold the commit it is counted from")

    there = []    # the copies this run could read
    several = len(set(settings(repo, f"branch.{branch}.merge"))) > 1   # then "its upstream" does not say which
    unsure = list(dict.fromkeys(unread.values()))   # what it could not read: "could not tell" when nothing else moved

    def compare(label, sha, what=None):
        there.append(label)
        extra = count(repo, sha, "^" + head)
        newest = f"\tnewest\t{describe(landings(repo, ['-1', sha])[0])}" if extra else ""
        print(f"pushed\t{label}\t{extra}\tcommit(s) there that {branch} lacks{newest}")
        if extra:
            found.append(f"{extra} commit(s) on {what or label} that {branch} lacks")

    def elsewhere(remote, ref, name, fetched, address=False):
        """(how many of the addresses REMOTE is pushed to, and not fetched from, hold REF; how many could not be
        read). A remote that is pushed to at another address than it is fetched from holds the branch in two
        places, and a push of someone else's lands at the one pushed to. So each such address is read as well,
        whether the fetch found the branch or not, and whether this checkout has a record of it or not. FETCHED
        is None when the fetch gave no answer: a remote that cannot be fetched from may still be read where it is
        pushed to. With ADDRESS, REMOTE is the address the branch has as its remote, and the one place is where a
        push to it goes."""
        addresses, read, failed = pushes_elsewhere(repo, remote, address), 0, 0
        for n, url in enumerate(addresses, 1):
            where = f"{name} at " + ("the address" if len(addresses) == 1 else f"address {n} of the {len(addresses)}") + " this checkout pushes to"
            what = None
            if address:
                where, what = f"{plain(ref)} where a push to the address {branch} has as its remote goes", f"{branch}'s upstream, where a push to its address goes,"
            try:
                sha = fetch_apart(repo, url, ref, seconds, address=True, final=True)
            except Failed as e:
                failed += 1
                said = ("" if fetched is not False else f"{name} is not at the address this checkout fetches from, and ") + f"{where} could not be read ({plain(str(e))})"
                print(f"note\t{said}")
                unsure.append(said)
                continue
            if sha:
                read += 1
                compare(where, sha, what)
        return read, failed

    for value in settings_unread:
        said = (f"a push setting of the remote {branch} is pushed to is one this script cannot read ({plain(value)}), so a copy of {branch} that it "
                "writes under another name is not compared")
        print(f"note\t{said}")
        unsure.append(said)
    for ref in asked:
        remote = remote_of(repo, ref)
        if ref in unread:   # the fetch gave no answer, and the note of that is printed: an address pushed to may give one
            elsewhere(remote, f"refs/heads/{ref[len(remote) + 1:]}", ref, None)
            continue
        fetched = ref not in lost
        if fetched:
            compare(ref, commit_of(repo, f"refs/remotes/{ref}"))
        read, failed = elsewhere(remote, f"refs/heads/{ref[len(remote) + 1:]}", ref, fetched)
        # Gone only when no place has it: not where this checkout fetches from, and at no address it pushes to.
        if ref in known and not fetched and not read and not failed:
            print(f"note\t{ref} is gone from its remote: the branch was deleted there, as a merged pull request's often is")
            found.append(f"{ref} is gone from its remote")
    for remote, ref, label, address, upstream in apart:
        final = address and not upstream   # an address a push goes to: read where git sends a push to it
        try:
            sha = fetch_apart(repo, pushed_at(repo, remote) if final else remote, ref, seconds, address, final)
        except Failed as e:
            said = (f"{branch}'s upstream, {label}," if upstream else label) + f" could not be read ({plain(str(e))})"
            print(f"note\t{said}")
            unsure.append(said)
            if upstream:   # as above: an address pushed to may answer where the one fetched from did not
                elsewhere(remote, ref, label, None, address)
            continue
        its = f"{branch}'s upstream" + (f", {label}," if several else "")
        if sha is not None:
            compare(label, sha, its if upstream else f"the address {branch} is set to be pushed to")
        read, failed = elsewhere(remote, ref, label, sha is not None, address) if upstream else (0, 0)
        if upstream and sha is None and not read and not failed:
            print(f"note\t{branch}'s upstream, {label}, is gone from its remote")
            found.append(f"{its} is gone from its remote")
    if asked and not apart and not there and not unsure and not [ref for ref in asked if ref in known]:
        print(f"note\t{branch} has no copy on a remote: {remote_of(repo, base)} has no branch of that name, and this checkout knows of none elsewhere")

    if found:
        print("VERDICT: " + "; ".join(found))
        return 1
    if unsure:
        raise Failed("nothing was found to have moved, and " + "; and ".join(unsure))
    print(f"VERDICT: nothing reached {base} since then, no commit that {branch} lacks touches its files, and no copy of it on a remote is ahead"
          + (f"; {branch} is {behind} commit(s) behind {base}" if behind else ""))
    return 0


def inside(repo, path):
    """The part of a full path that is inside the checkout, as it is written ("." for the top itself), counted from
    the first part of the path that is the top, or None when no part of it is. The part that leads to the top is
    followed through links. A path that reaches the top, leaves it with .., and comes back is read from where it
    first reached it, so it counts as leading outside."""
    code, top, _ = git(repo, "rev-parse", "--show-toplevel")
    parts = path.split("/")
    for n in range(1, len(parts) + 1) if code == 0 and top.strip() else ():
        try:
            if os.path.samefile("/".join(parts[:n]) or "/", top.strip()):
                return "/".join(parts[n:]) or "."
        except OSError:   # nothing is at this part of the path, so nothing is further along it
            break
    return None


def own_path(repo, path):
    """A path the caller gave, as git names it: from the top of the checkout, with no ./ and no slash at its end.
    An absolute path inside the checkout is taken from its top. The part of it that leads to the top is followed
    through links, and the part inside the checkout is kept as it is written: a link there is a file of the
    repository's own, and what it points at is another file. One that leaves the repository is a usage error, and
    so is one with a .. after a name: where that leads depends on whether the name is a link, which the two
    commits may not agree on."""
    if os.path.isabs(path):
        path = inside(repo, path) or ".."
    if ".." in path.split("/")[1:] and path.split("/")[0] != "..":
        raise Failed("usage: a PATH is a file or folder of this repository, named from its top with no .. after a name")
    path = posixpath.normpath(path) if path else ""
    if not path or path == ".." or path.startswith("../") or os.path.isabs(path):
        raise Failed("usage: a PATH is a file or folder of this repository, named from its top or by its full path inside the checkout")
    return path


def holds(repo, commit, path):
    """Does the commit hold this path? A file, a folder, a link, and a submodule all count: the name is looked up
    in the commit's tree, and what it names is not opened, since a submodule's commit is in another repository."""
    return git(repo, "rev-parse", "--verify", "--quiet", "--end-of-options", f"{commit}:{path}")[0] == 0


def spec(path):
    """One path of the repository as git is to take it: from the top of the checkout, and letter for letter."""
    return ":(top)" if path == "." else f":(top,literal){path}"   # git matches a literal . to nothing


def links_in(repo, commit, paths):
    """[(a link among PATHS in the commit, the text it holds)]. Git keeps a link as a file whose content is where
    it points, so the commit's own tree answers, and nothing in the checkout is read. The tree is compared with
    the empty one, because that comparison takes the same PATHS as the one of the two commits does."""
    code, empty, err = git(repo, "hash-object", "-t", "tree", "--stdin", feed="")
    if code == 0:
        code, out, err = git(repo, "diff-tree", "-r", "--no-renames", "--raw", "--no-abbrev", "-z", empty.strip(), commit, "--", *paths)
    if code != 0:
        raise Failed(f"git could not list the links in {commit[:12]} of {repo}: {words(repo, err, 'command')}")
    found, tokens = [], out.split("\0")
    for entry, name in zip(tokens[0::2], tokens[1::2]):
        fields = entry.split()
        if len(fields) == 5 and fields[1] == "120000":
            code, text, err = git(repo, "cat-file", "blob", fields[3])
            if code != 0:
                raise Failed(f"git could not read the link {plain(name)} in {commit[:12]} of {repo}: {words(repo, err, 'command')}")
            found.append((name, text))
    return found


def folder_of(repo, commit, folder, read):
    """{name: (mode, object)} for what one folder of the commit holds ("" is its top). Each folder asked for is one
    the commit was just seen to hold (a link's own folder, a part listed as a folder, a parent of one, or the top),
    so a listing that fails is git failing, and not a folder that is not there. READ keeps what was asked before."""
    if (commit, folder) not in read:
        code, out, err = git(repo, "ls-tree", "-z", "--end-of-options", f"{commit}:{folder}")
        if code != 0:   # "could not tell", and never "the link leads nowhere"
            raise Failed(f"git could not list {plain(folder) or 'the top'} in {commit[:12]} of {repo}: {words(repo, err, 'command')}")
        held = {}
        for entry in out.split("\0"):
            about, tab, name = entry.partition("\t")
            if tab and len(about.split()) == 3:
                held[name] = (about.split()[0], about.split()[2])
        read[(commit, folder)] = held
    return read[(commit, folder)]


def lead(repo, commit, link, text, read, via):
    """Where a link leads in one commit, worked out from the commit's own folders and from nothing in the checkout,
    as (kind, place, the rest of the way): ("held", path, "") for a file, folder, or link
    the commit holds; ("module", path, rest) when the way goes into a submodule, of which this repository holds a
    commit's id and nothing else, with what the way holds after the submodule, as it is written; ("outside", None,
    rest) when it leaves the repository, with the way from the repository's top as it is written, which begins
    with .., or with the full path a link holds; ("nowhere", path, "") for a path inside the repository that the
    commit does not hold; ("past", name, rest) when the way reaches a name the commit does not hold and has a ..
    somewhere after it, with the rest as it is written; and ("endless", None, "") when the way passes through more
    than LINKS links, as it does when links lead to each other. The rest is all that tells a link moved from one
    file of a submodule to another, or from one place outside the repository to another: nothing of either is here
    to compare.
    A way that goes on past a name the commit does not hold is not followed further. What a checkout has at that
    name is not in git: a folder that is not committed, which a .. leaves again, a link that is not committed, which
    leads somewhere else, a file, or a name the commit holds in another case. No commit says which, so where the
    link leads cannot be told, and the answer is that and no guess.
    A folder on the way that is itself a link is followed, and its path is added to VIA: the commit holds it as a
    link, and a base that points it somewhere else changes what the file at the end says without changing a file.
    A link at the end of the way is a path the commit holds: it is followed in its turn."""
    def way(text, at):
        if not text.startswith("/"):
            return at, [part for part in text.split("/") if part not in ("", ".")]
        # A full path leads inside when it leads into this checkout. The part inside is walked as it is written:
        # a .. after a folder that is a link leaves the folder the link leads to, and not the one it is in.
        rest = inside(repo, text)
        return None if rest is None else ([], [part for part in rest.split("/") if part not in ("", ".")])

    begun = way(text, [part for part in posixpath.dirname(link).split("/") if part]) if text else None
    if begun is None:
        return ("outside", None, text) if text else ("nowhere", "", "")
    (at, todo), links = begun, 0
    while todo:
        part, todo = todo[0], todo[1:]
        if part == "..":
            if not at:
                return "outside", None, "/".join([".."] + todo)
            at = at[:-1]
            continue
        mode, thing = folder_of(repo, commit, "/".join(at), read).get(part, (None, None))
        path = "/".join(at + [part])
        if mode == "160000":
            # A submodule is a folder in the checkout, of which this repository holds nothing. A .. further on
            # leaves it again, as the checkout leaves it: what stands between the two is taken as it is written.
            depth, n = 1, 0
            while depth and n < len(todo):
                depth += -1 if todo[n] == ".." else 1
                n += 1
            if not depth:
                todo = todo[n:]
                continue
            return "module", path, "/".join(todo)
        if mode is None and ".." in todo:
            return "past", path, "/".join(todo)
        if mode == "040000":
            at = at + [part]
        elif mode == "120000" and todo:
            links += 1
            via.append(path)
            if links > LINKS:
                return "endless", None, ""
            code, more, err = git(repo, "cat-file", "blob", thing)
            if code != 0:   # "could not tell", and never "the link leads nowhere"
                raise Failed(f"git could not read the link {plain(path)} in {commit[:12]} of {repo}: {words(repo, err, 'command')}")
            begun = way(more, at) if more else None
            if begun is None:
                return ("outside", None, posixpath.join(more, *todo)) if more else ("nowhere", "/".join([path] + todo), "")
            at, todo = begun[0], begun[1] + todo
        elif mode is None or todo:   # nothing of that name, or a file where a folder is wanted
            return "nowhere", "/".join([path] + todo), ""
        else:
            return "held", path, ""
    return "held", "/".join(at) or ".", ""


def followed(repo, commits, paths):
    """(PATHS, each place a link among them leads to that is compared, and each link passed on the way there;
    [(link, that place)]; [(link, the submodule it leads into)]; [(link, its text) for a link that leads outside
    the repository]; [(link, the path it leads to) for one that leads to nothing either commit holds]; [(link, a
    link it passes through)]; [(link, its text) for one whose way has more than LINKS links]; [(link, what lead()
    gave for it in the first of COMMITS, the same in the second) for a link the two differ on, with None where
    the commit holds no link of that name]; [(link, a name on its way that neither commit holds, the rest of the
    way) for one that goes on past that name in both COMMITS alike]). A link among the
    instruction files is one more name for what it points at, so a change to that is a change to the
    instructions. A link is followed as either of COMMITS holds it, in that commit's own folders, and so is a link
    found where one leads. A link that leads to something in one of the commits and to nothing in the other is
    compared: the file is then one the base added or removed. A link passed on the way is compared as the link it
    is, and is not followed as a place of its own: what is behind it was walked through, and following it would
    compare the whole folder it leads to."""
    paths, new, seen, read = list(paths), list(paths), set(), {}
    leads, modules, outside, nowhere, through, endless, past, ends = [], [], [], [], [], [], [], {}
    while new:
        found = {}
        for commit in commits:
            for link, text in links_in(repo, commit, new):
                if (commit, link, text) not in seen:
                    seen.add((commit, link, text))
                    via = []
                    led = lead(repo, commit, link, text, read, via)
                    found.setdefault((link, text), []).append(led)
                    ends.setdefault(link, {})[commit] = led
                    through += [(link, passed) for passed in dict.fromkeys(via) if (link, passed) not in through]
        places = []
        for (link, text), ways in found.items():
            compared = list(dict.fromkeys(way[:2] for way in ways if way[0] in ("held", "module")))
            for kind, place in compared:
                if (link, place) not in leads + modules:
                    (leads if kind == "held" else modules).append((link, place))
                places.append(spec(place))
            # A way that goes on past a name the commit does not hold is listed as one only where both commits say
            # the same of the link. Where they differ, the note of where the link leads on the base says it of each.
            on_past, others = [way for way in ways if way[0] == "past"], [way for way in ways if way[0] != "past"]
            if not compared and on_past and not others and all(ends[link].get(commit) == on_past[0] for commit in commits):
                past += [(link,) + on_past[0][1:]] if (link,) + on_past[0][1:] not in past else []
            kinds = [way[0] for way in others]
            if not compared and "outside" in kinds:
                outside.append((link, text))
            elif not compared and "endless" in kinds:
                endless.append((link, text))
            elif not compared and others and (link, others[0][1]) not in nowhere:
                nowhere.append((link, others[0][1]))
        new = [place for place in dict.fromkeys(places) if place not in paths]
        paths += new
    paths += [passed for passed in dict.fromkeys(spec(passed) for _, passed in through) if passed not in paths]
    moved = [(link, at.get(commits[0]), at.get(commits[1])) for link, at in ends.items() if at.get(commits[0]) != at.get(commits[1])]
    return tuple(paths), leads, modules, outside, nowhere, through, endless, moved, past


def led_to(way):
    """Where lead() found that a link leads, in words that follow the link's name, or that the commit holds no link of that name."""
    kind, place, rest = way or ("none", None, "")
    return {"none": "is no link", "held": f"leads to {plain(place or '')}",
            "module": f"leads into the submodule {plain(place or '')}" + (f", to {plain(rest)} there" if rest else ""),
            "outside": f"leads outside the repository, to {plain(rest)}", "endless": f"leads through more than {LINKS} links",
            "nowhere": f"leads to {plain(place) if place else 'nothing at all'}, which the commit does not hold",
            "past": f"goes on past {plain(place or '')}, which is not in the commit, so where it leads cannot be told (its way is {plain(f'{place}/{rest}')})"}[kind]


def cmd_rules(args):
    words, got = split_arguments(args, ("--since", "--fetch-timeout"), " (a PATH that starts with a dash is given as ./{})")
    if len(words) < 2 or "--since" not in got:
        raise Failed("usage: rules REPO BASE --since COMMIT-or-TIME [--fetch-timeout SECONDS] [PATH...]")
    repo, base, *more = words
    seconds = fetch_seconds(got)
    repository(repo)
    # A path the caller names is taken as it is written, from the top of the checkout.
    more = [own_path(repo, path) for path in more]
    paths = RULES + tuple(spec(path) for path in more)
    given = since_given(repo, got["--since"])
    was, base_sha, _, _ = refresh(repo, base, [], seconds)
    if base_sha is None:
        return gone(base)
    print(f"base\t{base}\t{base_sha}")
    shallow(repo)
    start, how = since_point(repo, base, got["--since"], given)
    print(f"since\t{start}\t{how}")
    rewritten(repo, base, was, base_sha)
    absent = [path for path in more if path != "." and not any(holds(repo, commit, path) for commit in (start, base_sha))]
    for path in absent:
        print(f"note\t{plain(path)} is in neither commit, so nothing could be compared for it: it is written wrong (a PATH is named from the top of "
              "the repository, in its own case), or the base never held it (a file the branch itself adds, or one that is not committed)")
    if not on(repo, start, base_sha):
        print(f"note\t{start[:12]} is not on {base}: {base} was rewritten since, or that commit was never on it")
    paths, leads, modules, outside, nowhere, through, endless, moved, past = followed(repo, (start, base_sha), paths)
    for links, kind, said, rest in (
            (leads, "to", "which is compared as well", "are followed to what they point at"),
            (through, "that passes through the link", "which is compared as well", "pass through another link"),
            (modules, "into the submodule", "of which the commit it is at is compared, and what is in it is not", "lead into a submodule"),
            (outside, "to", f"outside the repository: what is there is not on {base}, and is not compared", "point outside the repository"),
            (nowhere, "to", "which neither commit holds: it is not compared", "lead to what neither commit holds"),
            (endless, "to", f"by way of more than {LINKS} links, so its end is not looked for (links that lead to each other have none): it is not compared",
             f"pass through more than {LINKS} links")):
        for link, place in links[:SHOWN]:
            print(f"note\t{plain(link)} is a link {kind} {plain(place) or 'nothing at all'}, {said}")
        if len(links) > SHOWN:
            print(f"note\t{len(links) - SHOWN} more link(s) {rest}, and are not listed")
    # What a checkout has at a name that no commit holds is not in git, so such a link is followed no further. Each
    # gets its note, however many there are: the note is all that names the file to read by hand.
    for link, name, rest in past:
        print(f"note\t{plain(link)} is a link that goes on past {plain(name)}, which neither commit holds (its way is {plain(f'{name}/{rest}')}): "
              "what a checkout has at that name is not in git, so where the link leads cannot be told from the commits, and it is not compared")
    # The notes above name where a link leads in either commit. Where the two differ, this one says which is which.
    # Each such link gets one, however many there are: a link with no such note is read as one that leads where it led.
    for link, old, new in moved:
        print(f"note\ton {base}, {plain(link)} {led_to(new)}; at the starting point it {led_to(old)}")
    differ = changes(repo, start, base_sha, paths)
    commits = landings(repo, [base_sha, "^" + start], paths)
    for entry in commits:
        print(f"rule\t{describe(entry)}\t{named(entry[4])}")
    for status, name in differ:
        print(f"{'removed' if status == 'D' else 'reread'}\t{plain(name)}")
    if moved and not differ:   # as when the base puts a file where a folder on the link's way stood: no compared file changed
        print(f"VERDICT: {len(moved)} link(s) among the repository's instructions lead elsewhere on {base}")
        return 1
    if differ:
        print(f"VERDICT: {len(differ)} file(s) of the repository's instructions differ on {base}")
        return 1
    if commits:
        print(f"note\t{len(commits)} commit(s) changed the repository's instructions and left them as they were")
    if absent or past:   # "as they were" is not known of a name written wrong, nor of a link that could not be followed
        raise Failed(f"no instruction file that was read differs on {base}, and " + ", and ".join(
            ([f"{len(absent)} path(s) given are in neither commit: {named(absent)}"] if absent else [])
            + ([f"where {len(past)} link(s) lead could not be told from the commits: {named([link for link, _, _ in past])}"] if past else [])))
    print(f"VERDICT: the repository's instructions on {base} are as they were")
    return 0


def gh(*args):
    """What a gh command printed. Anything else than a clean exit is a failure to tell."""
    asked = next((word for word in args[1:] if not word.startswith("-")), "")   # the address, for the message
    try:
        p = subprocess.run(["gh", *args], capture_output=True, text=True, errors="surrogateescape", timeout=GH_SECONDS,
                           stdin=subprocess.DEVNULL, env={**os.environ, "GH_PROMPT_DISABLED": "1"})
    except FileNotFoundError:
        raise Failed("gh is not installed")
    except subprocess.TimeoutExpired:
        raise Failed(f"gh {args[0]} {asked} did not answer in {GH_SECONDS} seconds")
    if p.returncode != 0:
        failure = Failed(f"gh {args[0]} {asked} failed: {first_line(p.stderr or p.stdout)}")
        failure.printed = p.stdout
        raise failure
    return p.stdout


def read_json(text, what):
    try:
        return json.loads(text)
    except ValueError:
        raise Failed(f"gh printed something that is not JSON for {what}")


def api(path):
    """One JSON document from GitHub's REST API."""
    return read_json(gh("api", path), path)


def api_list(path):
    """(the items of a list from GitHub's REST API, why it stops early or None). gh prints one item on a line, all
    pages of the list. When gh fails, the items it had printed by then are kept: a later page that fails does not
    take the earlier pages with it. Failed when nothing went wrong and what was printed is not JSON."""
    try:
        text, cut = gh("api", "--paginate", path, "--jq", ".[]"), None
    except Failed as e:
        text, cut = e.printed, e
    rows = []
    for line in text.split("\n"):
        if not line.strip():
            continue
        try:
            rows.append(json.loads(line))
        except ValueError:
            if cut is None:
                raise Failed(f"gh printed something that is not JSON for {path}")
            break   # the line the failure cut off, or the page that says what failed
    # After the rows gh may print the answer that says what failed. GitHub's is an object with a message, which the
    # filter above turns into its values: neither that object nor a thing that is no object is a row of the list.
    while cut is not None and rows and (not isinstance(rows[-1], dict) or ("message" in rows[-1] and not ROW_KEYS & rows[-1].keys())):
        rows.pop()
    return rows, cut


def graphql(query, **variables):
    """The `data` of a GraphQL answer. An answer with errors is a failure to tell."""
    args = ["api", "graphql", "-f", "query=" + " ".join(query.split())]
    for name, value in variables.items():
        args += ["-F" if isinstance(value, int) else "-f", f"{name}={value}"]
    answer = read_json(gh(*args), "a GraphQL query")
    if not isinstance(answer, dict) or answer.get("errors") or not isinstance(answer.get("data"), dict):
        errors = answer.get("errors") if isinstance(answer, dict) else None
        raise Failed("GitHub answered a query with an error: "
                     + (first_line(str(errors[0].get("message"))) if errors and isinstance(errors[0], dict) else "no data"))
    return answer["data"]


def asked_thing(args, flags, usage, more=False):
    """(OWNER/REPO, the number, the time given as --since, the other flags, the words after the number)."""
    words, got = split_arguments(args, flags)
    if len(words) < 2 or (len(words) > 2 and not more) or "--since" not in got:
        raise Failed(f"usage: {usage}")
    slug, number = words[:2]
    if not SLUG.match(slug) or not re.fullmatch(r"[1-9][0-9]*", number):
        raise Failed(f"usage: {usage}; {slug} {number} is not a repository and a number")
    since = parse_time(got["--since"], date_alone=True)
    if since is None:
        raise Failed(f"usage: --since takes a time with a zone or a date, not {got['--since']}")
    if since > datetime.now(UTC):
        raise Failed(f"usage: --since {show(since)} is later than now")
    return slug, int(number), since, got, words[2:]


def login(*people):
    """The first of these that names someone: an account's login, or a commit's author name."""
    for person in people:
        if isinstance(person, dict) and (person.get("login") or person.get("name")):
            return plain(str(person.get("login") or person.get("name")))
    return "someone"


def clipped(text, limit=80):
    line = plain(first_line(text)) if isinstance(text, str) and text.strip() else ""
    return line if len(line) <= limit else line[:limit - 3] + "..."


def event_detail(event):
    """What an entry of a timeline is about, from the fields GitHub gives its kinds."""
    parts = []
    def field(*names):
        value = event
        for name in names:
            value = value.get(name) if isinstance(value, dict) else None
        return value if isinstance(value, (str, int)) and not isinstance(value, bool) else None
    if field("label", "name"):
        parts.append(f"label {plain(str(field('label', 'name')))}")
    for who in (field("assignee", "login"), field("requested_reviewer", "login"), field("requested_team", "name")):
        if who:
            parts.append(plain(str(who)))
    if field("rename", "from") is not None:
        parts.append(f"from {clipped(str(field('rename', 'from')))} to {clipped(str(field('rename', 'to')))}")
    if event.get("event") == "reviewed" and field("state"):
        parts.append(str(field("state")).lower().replace("_", " "))
    if field("state_reason"):
        parts.append(str(field("state_reason")).replace("_", " "))
    for commit in (field("commit_id"), field("sha")):
        if commit:
            parts.append(plain(str(commit))[:12])
    other = event.get("source", {}).get("issue") if isinstance(event.get("source"), dict) else None
    if isinstance(other, dict):
        where = field("source", "issue", "repository", "full_name") or "another repository"
        kind = "pull request" if "pull_request" in other else "issue"
        parts.append(f"from {plain(str(where))}#{other.get('number')} ({kind}, {plain(str(other.get('state')))}): {clipped(other.get('title'))}")
    for text in (event.get("message"), event.get("body")):
        if clipped(text):
            parts.append(clipped(text))
    return "; ".join(parts)


def cmd_pr(args):
    usage = "pr OWNER/REPO NUMBER --since TIME [--head COMMIT]"
    slug, number, since, got, _ = asked_thing(args, ("--since", "--head"), usage)
    knew = got.get("--head")
    if knew is not None and not re.fullmatch(r"[0-9a-f]{7,64}", knew):
        raise Failed(f"usage: --head takes a commit id of 7 or more hex digits, not {knew}")
    item = api(f"repos/{slug}/issues/{number}")
    if not isinstance(item, dict):
        raise Failed(f"GitHub did not describe {slug}#{number}")
    pull = api(f"repos/{slug}/pulls/{number}") if "pull_request" in item else None
    if pull is not None and not isinstance(pull, dict):
        raise Failed(f"GitHub did not describe the pull request {slug}#{number}")
    print(f"is\t{'issue' if pull is None else 'pull request'}\t{slug}#{number}\t{clipped(item.get('title'), 120)}")
    if pull is not None and pull.get("merged"):
        print(f"state\tmerged\t{pull.get('merged_at')}\tby {login(pull.get('merged_by'))}\tin {str(pull.get('merge_commit_sha'))[:12]}")
    elif item.get("state") == "closed":
        reason = str(item.get("state_reason") or "no reason given").replace("_", " ")
        print(f"state\tclosed\t{item.get('closed_at')}\tby {login(item.get('closed_by'))}\t{reason}")
    else:
        print(f"state\t{plain(str(item.get('state')))}" + (", a draft" if pull is not None and pull.get("draft") else ""))
    found = 0
    unsure = []   # what could not be read: "could not tell" when nothing else was found
    lines = []    # (time, line): what happened, printed oldest first
    if pull is not None:
        head = pull.get("head") if isinstance(pull.get("head"), dict) else {}
        sha, branch = str(head.get("sha") or ""), head.get("ref")
        source = head.get("repo", {}).get("full_name") if isinstance(head.get("repo"), dict) else None
        print(f"head\t{sha}\t{plain(str(branch))}\t{plain(str(source or 'a repository that is gone'))}")
        if knew is not None and not sha.startswith(knew):
            found += 1
            print(f"note\tthe head is not {knew}: someone pushed to the branch, or it was rebased")
        try:
            if not source or not isinstance(branch, str):
                raise Failed("the branch's repository is gone")
            ref = urllib.parse.quote(f"refs/heads/{branch}", safe="")
            pushes = api(f"repos/{source}/activity?ref={ref}&per_page={PUSHES_READ}")
            if not isinstance(pushes, list) or not all(isinstance(push, dict) and parse_time(push.get("timestamp")) for push in pushes):
                raise Failed("GitHub did not print a list of pushes with their times")
        except Failed as e:
            pushes = []
            print(f"note\tpushes to {plain(str(branch))} could not be read ({plain(str(e))}), so only --head can say whether it moved")
            if knew is None and item.get("state") == "open":
                unsure.append(f"the pushes to {plain(str(branch))} could not be read ({plain(str(e))}), and no --head was given to compare its head with")
        after = [push for push in pushes if parse_time(push["timestamp"]) > since]
        for push in reversed(after):
            when = parse_time(push["timestamp"])
            lines.append((when, f"push\t{show(when)}\t{login(push.get('actor'))}\t{plain(str(push.get('activity_type')))}"
                                f"\t{str(push.get('before'))[:12]}..{str(push.get('after'))[:12]}"))
        if len(pushes) >= PUSHES_READ and len(after) == len(pushes):
            print(f"note\tonly the newest {PUSHES_READ} pushes were read, and all of them are after {show(since)}: there may be earlier ones")

    def rows(address, what):
        """One of GitHub's lists about this thing, or as much of it as could be read. What could not be read is
        said in a note, and what was read before it is still printed: a push that was found, or a review on an
        earlier page of the same list, is not withheld for a later 502."""
        try:
            listed, cut = api_list(address)
        except Failed as e:
            listed, cut = [], e
        if cut is not None:
            said = f"{what} could not be read" + (f" past its first {len(listed)} entry(ies)" if listed else "") + f" ({plain(str(cut))})"
            print(f"note\t{said}")
            unsure.append(said)
        return listed

    undated = odd = 0
    for event in rows(f"repos/{slug}/issues/{number}/timeline?per_page=100", f"the timeline of {slug}#{number}"):
        if not isinstance(event, dict):
            odd += 1
            continue
        kind = event.get("event") if isinstance(event.get("event"), str) else None
        if kind in QUIET:
            continue
        committer = event.get("committer") if isinstance(event.get("committer"), dict) else {}
        when = parse_time(event.get("created_at")) or parse_time(event.get("submitted_at")) or parse_time(committer.get("date"))
        edited = parse_time(event.get("updated_at"))
        if when is None:
            undated += 1
            continue
        if when <= since and (edited is None or edited <= since):
            continue
        at = when if when > since else edited
        who = login(event.get("actor"), event.get("user"), event.get("author"))
        kind = plain(kind or "of a kind GitHub did not name") + ("" if when > since else f", made {show(when)} and edited since")
        lines.append((at, f"event\t{show(at)}\t{who}\t{kind}\t{event_detail(event)}"))
    for comment in rows(f"repos/{slug}/pulls/{number}/comments?per_page=100", f"the comments on the diff of {slug}#{number}") if pull is not None else []:
        if not isinstance(comment, dict):
            odd += 1
            continue
        when, edited = parse_time(comment.get("created_at")), parse_time(comment.get("updated_at"))
        if when is None:
            undated += 1
            continue
        if when <= since and (edited is None or edited <= since):
            continue
        at = when if when > since else edited
        line = comment.get("line") if isinstance(comment.get("line"), int) else comment.get("original_line")
        place = plain(str(comment.get("path"))) + (f":{line}" if isinstance(line, int) else "")
        kind = "comment on the diff" + ("" if when > since else f", made {show(when)} and edited since")
        lines.append((at, f"event\t{show(at)}\t{login(comment.get('user'))}\t{kind}\t{place}; {clipped(comment.get('body'))}"))
    for _, line in sorted(lines, key=lambda entry: entry[0]):
        print(line)
    found += len(lines)
    if undated:
        print(f"note\t{undated} entry(ies) of the timeline or of the comments on the diff carry no time, and are not counted")
        unsure.append(f"{undated} entry(ies) of {slug}#{number} carry no time")
    if odd:
        print(f"note\t{odd} thing(s) in the timeline or in the comments on the diff are not entries, and are not counted")
        unsure.append(f"{odd} thing(s) listed for {slug}#{number} are not entries")
    updated = parse_time(item.get("updated_at"))
    if updated is None:
        unsure.append(f"{slug}#{number} carries no time of its last update")
    if not found and updated is not None and updated > since:
        found += 1
        if unsure:   # what moved it may be a comment or a review in a list that was not read, and not the description
            print(f"note\tGitHub says {slug}#{number} was updated {show(updated)}, and nothing that could be read since {show(since)} accounts for that: "
                  "it may be in what could not be read, which the notes above name, so read the comments and reviews themselves, and the title and description")
        else:
            print(f"note\tGitHub says {slug}#{number} was updated {show(updated)}, and no push, event, or comment since {show(since)} accounts for that: "
                  "read its title and description again")
    if found:
        print(f"VERDICT: {found} thing(s) happened on {slug}#{number} since {show(since)}")
        return 1
    if unsure:
        raise Failed(f"nothing was found on {slug}#{number} since {show(since)}, and " + "; and ".join(unsure))
    print(f"VERDICT: nothing happened on {slug}#{number} since {show(since)}")
    return 0


def node_list(holder, name):
    """(the nodes of a GraphQL connection, how many GitHub says there are), or None when the answer holds no such list."""
    connection = holder.get(name) if isinstance(holder, dict) else None
    nodes = connection.get("nodes") if isinstance(connection, dict) else None
    if not isinstance(nodes, list):
        return None
    nodes = [node for node in nodes if isinstance(node, dict)]
    total = connection.get("totalCount")
    return nodes, total if isinstance(total, int) else len(nodes)


def where(node, slug):
    home = node.get("repository", {}).get("nameWithOwner") if isinstance(node.get("repository"), dict) else None
    return f"{plain(str(home or slug))}#{node.get('number')}"


def files_of(slug, number):
    """(every name a pull request's files have or had, how many files that is, why the list stops early or None),
    from all pages of GitHub's list of them, or from the pages before one that failed."""
    listed, cut = api_list(f"repos/{slug}/pulls/{number}/files?per_page=100")
    rows = [row for row in listed if isinstance(row, dict)]
    return {str(row[key]) for row in rows for key in ("filename", "previous_filename") if row.get(key)}, len(rows), cut


def merged_since(slug, since):
    """(the pull requests merged into SLUG from SINCE on, by GitHub's search, what was not read of them). A page
    that cannot be read ends the reading and is said: it is never a failure of the whole command."""
    merged, unread, cursor, total = [], [], None, None
    for _ in range(MERGED_PAGES):
        try:
            found = graphql(MERGED, q=f"repo:{slug} is:pr is:merged merged:>={show(since)}", **({"c": cursor} if cursor else {})).get("search")
            nodes = found.get("nodes") if isinstance(found, dict) else None
            if not isinstance(nodes, list):
                raise Failed("GitHub printed no list of them")
        except Failed as e:
            # What the pages before this one held is kept, and so is everything read before the search.
            return merged, [f"the pull requests merged into {slug} since {show(since)} could not be read past the first {len(merged)} ({plain(str(e))})"]
        merged += [node for node in nodes if isinstance(node, dict) and node.get("number")]
        total = found.get("issueCount")
        page = found.get("pageInfo") if isinstance(found.get("pageInfo"), dict) else {}
        cursor = page.get("endCursor") if page.get("hasNextPage") else None
        if not isinstance(cursor, str) or not cursor:
            break
    merged = list({node["number"]: node for node in merged}.values())
    if isinstance(total, int) and total > len(merged):
        unread.append(f"only {len(merged)} of the {total} pull requests merged since then were read")
    return merged, unread


def relies(path, relied):
    """The names the caller gave that the path is, or is under: a folder named covers what it holds, and . all."""
    return [name for name in relied if name == "." or path == name or path.startswith(name + "/")]


def in_repository(slug, path, ref):
    """Does the repository hold this file or folder, on the branch REF or on its default branch? True, False, None
    when the repository has no branch REF any more, or the failure's words when the question could not be asked.
    One call, made only for a PATH that no pull request read was found to change, since a name that is written
    wrong matches nothing and would read as "no news"."""
    address = f"repos/{slug}/contents/{urllib.parse.quote(path)}" + (f"?ref={urllib.parse.quote(ref, safe='')}" if ref else "")
    try:
        gh("api", address, "--jq", "type")
    except Failed as e:
        if "HTTP 404" not in str(e):
            return str(e)
        return None if ref and "No commit found for the ref" in str(e) else False   # GitHub's words for a branch that is not there
    return True


def cmd_related(args):
    usage = "related OWNER/REPO NUMBER --since TIME [PATH...]"
    slug, number, since, _, relied = asked_thing(args, ("--since",), usage, more=True)
    for path in relied:
        if not path or path.startswith("/") or posixpath.normpath(path) == ".." or posixpath.normpath(path).startswith("../"):
            raise Failed(f"usage: {usage}; a PATH is a file or folder named from the top of the repository, as GitHub names it")
    relied = [posixpath.normpath(path) for path in relied]
    owner, name = slug.split("/")
    thing = graphql(RELATED, o=owner, r=name, n=number).get("repository")
    thing = thing.get("issueOrPullRequest") if isinstance(thing, dict) else None
    if not isinstance(thing, dict):
        raise Failed(f"GitHub did not describe {slug}#{number}")
    is_pull = thing.get("__typename") == "PullRequest"
    me = f"{slug}#{number}"
    print(f"is\t{'pull request' if is_pull else 'issue'}\t{me}")
    news = set()   # an issue or a pull request is news once, however many lines name it
    unread = []    # lists that were cut short: "could not tell" when there is no news
    closes = node_list(thing, "closingIssuesReferences") if is_pull else ([thing], 1)
    if closes is None:   # the merged pull requests are still searched for the files this one changes
        unread.append(f"GitHub did not list the issues {me} closes")
    issues, total = closes or ([], 0)
    if total > len(issues):
        unread.append(f"only {len(issues)} of the {total} issues it closes were read")
    seen = set()
    for issue in issues:
        closed = parse_time(issue.get("closedAt"))
        state = (f"closed {show(closed)} ({str(issue.get('stateReason') or 'no reason given').lower().replace('_', ' ')})"
                 if closed else plain(str(issue.get("state")).lower()))
        print(f"closes\t{where(issue, slug)}\t{state}\t{clipped(issue.get('title'), 120)}" if is_pull else f"state\t{state}")
        if closed and closed > since:
            news.add(where(issue, slug))
        elif not closed and str(issue.get("state")).upper() == "CLOSED":
            unread.append(f"{where(issue, slug)} is closed with no time of its closing")
        closers = node_list(issue, "closedByPullRequestsReferences")
        if closers is None:   # news that was read for an earlier issue is still printed
            unread.append(f"GitHub did not list the pull requests that close {where(issue, slug)}")
            continue
        others, total = closers
        if total > len(others):
            unread.append(f"only {len(others)} of the {total} pull requests that close {where(issue, slug)} were read")
        for other in others:
            if where(other, slug) == me or (where(other, slug), where(issue, slug)) in seen:
                continue
            seen.add((where(other, slug), where(issue, slug)))
            made, merged, shut = (parse_time(other.get(key)) for key in ("createdAt", "mergedAt", "closedAt"))
            said = str(other.get("state")).upper()
            timeless = said if (said == "MERGED" and not merged) or (said == "CLOSED" and not (shut or merged)) else None
            state = (f"{timeless.lower()}, at a time GitHub did not give" if timeless else f"merged {show(merged)}" if merged
                     else f"closed {show(shut)}, not merged" if shut else f"open since {show(made)}" if made else plain(said.lower()))
            print(f"also\t{where(other, slug)}\t{state}\t{login(other.get('author'))}\tcloses {where(issue, slug)}\t{clipped(other.get('title'), 120)}")
            if any(when and when > since for when in (made, merged, shut)):
                news.add(where(other, slug))
            elif timeless:
                unread.append(f"{where(other, slug)}, which closes {where(issue, slug)}, is {timeless.lower()} with no time of that")
            elif not (made or merged or shut):
                unread.append(f"{where(other, slug)}, which closes {where(issue, slug)}, carries no time")
    mine, read, stopped = set(), 0, None
    try:
        mine, read, stopped = files_of(slug, number) if is_pull else (mine, read, stopped)
    except Failed as e:
        stopped = e
    if stopped is not None:   # the files that were read are still looked for among the merged pull requests
        unread.append(f"the files {me} changes could not be read" + (f" past the first {read}" if read else "") + f" ({plain(str(stopped))})")
    elif isinstance(thing.get("changedFiles"), int) and thing["changedFiles"] > read:
        unread.append(f"only {read} of the {thing['changedFiles']} files {me} changes were read")
    lines, matched = [], set()
    if mine or relied:
        merged, cut = merged_since(slug, since)
        unread += cut
        for other in merged:
            when = parse_time(other.get("mergedAt"))
            if where(other, slug) != me and when is None:
                unread.append(f"{where(other, slug)} is listed as merged with no time, and was not read")
            if where(other, slug) == me or when is None or when <= since:
                continue
            files = node_list(other, "files")
            theirs, count, read = ({str(node.get("path")) for node in files[0]}, files[1], len(files[0])) if files else (set(), 1, 0)
            # GitHub's short list names a moved file by its new name only, and stops at 100 files.
            failed = None
            if count > read or any(node.get("changeType") in ("RENAMED", "COPIED") for node in (files[0] if files else [])):
                try:
                    full, got, stopped = files_of(slug, other.get("number"))
                except Failed as e:
                    full, got, stopped = set(), 0, e
                if stopped is None:
                    theirs, read = full, got
                else:   # the names read before it failed count beside the ones the search gave
                    theirs, failed = theirs | full, plain(str(stopped))
            shared = sorted(mine & theirs)
            beside = sorted(path for path in theirs if relies(path, relied))
            matched.update(name for path in theirs for name in relies(path, relied))
            if shared or beside:
                news.add(where(other, slug))
                lines.append((0 if shared else 1, -len(shared or beside), -when.timestamp(),
                              f"{'touches' if shared else 'relied-on'}\t{where(other, slug)}\tmerged {show(when)}\t{login(other.get('author'))}"
                              f"\t{named(shared or beside)}\t{clipped(other.get('title'), 120)}"))
            elif failed:
                unread.append(f"the files of {where(other, slug)} could not all be read ({failed}), and none of those read is one this work changes or relies on")
            elif count > read:
                unread.append(f"only {read} of the {count} files of {where(other, slug)} were read, and none of those is one this work changes or relies on")
    ref = thing.get("baseRefName") if is_pull and isinstance(thing.get("baseRefName"), str) else None
    for name in relied:
        there = name == "." or name in matched or in_repository(slug, name, ref)
        if there is None:
            unread.append(f"{slug} has no branch {plain(ref)} any more, which {me} merges into, so whether it holds {plain(name)} could not be looked up")
        elif there is False:
            unread.append(f"{plain(name)} is no file or folder of {slug} on {'its branch ' + plain(ref) if ref else 'its default branch'}: it is written wrong "
                          "(a PATH is named from the top of the repository, in its own case), or it is gone from there")
        elif there is not True:
            unread.append(f"whether {slug} holds {plain(name)} could not be read ({there})")
    for line in [line[3] for line in sorted(lines)] + [f"note\t{said}" for said in unread]:
        print(line)
    if news:
        print(f"VERDICT: {len(news)} issue(s) or pull request(s) around {me} are news since {show(since)}")
        return 1
    if unread:
        raise Failed(f"no news was found around {me} since {show(since)}, and " + "; and ".join(unread))
    print(f"VERDICT: nothing around {me} is news since {show(since)}")
    return 0


COMMANDS = {"gap": cmd_gap, "base": cmd_base, "rules": cmd_rules, "pr": cmd_pr, "related": cmd_related}


def main(argv):
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(errors="backslashreplace")   # a name the terminal's encoding lacks is printed escaped, not a crash
    if len(argv) < 2 or argv[1] not in COMMANDS:
        sys.stderr.write(__doc__.split("\n\n", 1)[1].split("\n\nEvery subcommand")[0] + "\n")
        print("VERDICT: error (usage)")
        return 3
    try:
        return COMMANDS[argv[1]](argv[2:])
    except Failed as e:
        sys.stderr.write(f"catch-up-check: {plain(str(e))}\n")
        print(f"VERDICT: error ({plain(str(e))})")
        return 3
    except Exception as e:   # an answer of a shape nothing above expects: "could not tell", and never exit 1
        traceback.print_exc()
        print(f"VERDICT: error (unexpected {type(e).__name__}: {plain(first_line(str(e)))})")
        return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv))
