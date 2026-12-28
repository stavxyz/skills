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
      listed too, since nothing here knows whether anyone looked after them:
      --after TIME leaves out every pause that ended at or before TIME, for
      a session that knows when it last caught up.
      It prints one `clue` line per thing it read, a `note` line for a
      branch or a notes file that changed during the pause (someone other
      than this session did that), then `last active`, `resumed` (when the
      pause has ended), `now`, and `away`.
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
      they decide the answer only when there is no transcript time, and
      then the earliest of them is taken: a pause reported too long costs a
      check, and one reported too short hides what changed.
      TIME is ISO 8601 with a zone (2026-12-06T21:14:00Z), or a date, which
      means midnight UTC. --now is for tests and for asking about the past.
      Exit 0 when the session was away for less than HOURS, 1 when it was
      away for HOURS or more.
  catch-up-check.py base REPO BASE BRANCH [--since COMMIT-or-TIME] [--fetch-timeout SECONDS]
      How far has the base moved, and did it touch this branch's files?
      BASE is a remote's branch (origin/main) and BRANCH a local one. It
      first runs `git fetch --prune` on BASE's remote, and on the remote of
      each copy of BRANCH (its upstream, and a branch of its name on a
      remote). That brings up to date what this checkout knows of those
      remotes and drops its record of branches deleted there, and it is the
      one thing this script changes. A fetch that fails, or does not finish
      in SECONDS (120 by default), is exit 3: a stale copy would read as
      "nothing moved".
      It prints how many commits BRANCH is `behind` and `ahead` of BASE,
      and how many `moved` onto BASE since a starting point: the commit
      given; or where BASE's first-parent line stood at the time given,
      going by commit dates, which whoever commits sets; or, with no
      --since, the commit where BRANCH left BASE. Then it prints one `touch`
      line per commit on BASE's first-parent line since then that BRANCH
      lacks and that changes a file BRANCH changes, newest first, 20 at
      most. A merge counts with everything it brought in. Last, one
      `pushed` line per copy of BRANCH on a remote, with the commits there
      that BRANCH lacks: someone else pushed those. A copy that is gone
      from its remote is a `note`. For a copy that is not the branch's
      upstream, only the run whose fetch finds it gone can say so.
      Exit 0 when nothing reached BASE since then and no copy is ahead.
      Exit 1 when something did, when a copy or BASE itself is gone from
      its remote, and when the commit given is not on BASE.
  catch-up-check.py rules REPO BASE --since COMMIT-or-TIME [--fetch-timeout SECONDS]
      Did the repository's own instructions change? After the same fetch
      of BASE's remote, it compares, between the starting point and BASE,
      every CLAUDE.md, AGENTS.md, and CONTRIBUTING.md at any depth, and
      everything under .github and .claude at the top. It prints a `reread`
      line per file that differs and is there, a `removed` line per file
      that is gone, and a `rule` line per commit on BASE's first-parent
      line that changed one of them.
      Exit 0 when they are as they were, 1 when a file differs.

Every subcommand ends with a line that starts with `VERDICT:`. Exit 3 means it
could not tell (a usage error, a file or a git command that failed, a fetch
that failed, or no clue that gave a time), and the verdict line then starts
with `VERDICT: error`. It never reports "could not tell" as "nothing moved".
`gap` changes nothing; `base` and `rules` change only what their fetch does.
"""

import glob
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timedelta, timezone

UTC = timezone.utc
STAMP = re.compile(r"(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d)(?::(\d\d)(?:[.,](\d{1,9}))?)?[ ]?(Z|[+-]\d\d(?::?\d\d)?)\Z")
DATE = re.compile(r"(\d{4})-(\d\d)-(\d\d)\Z")
LISTED = 5   # earlier pauses shown; the rest are counted
SHOWN = 20   # commits that touch the branch's files shown; the rest are counted
NAMED = 5    # files named on one line; the rest are counted
FETCH_SECONDS = 120
RULES = (":(top,glob)**/CLAUDE.md", ":(top,glob)**/AGENTS.md", ":(top,glob)**/CONTRIBUTING.md", ":(top).github", ":(top).claude")
HEADER = re.compile(r"\x01([0-9a-f]{40,64})\t([^\t]*)\t([^\t]*)\t(.*)\Z", re.S)


class Failed(Exception):
    """The question could not be answered. The message says why."""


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
    """(exit code, output, error text). A byte that is not UTF-8 is kept, so two file names never read as one."""
    try:
        p = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, errors="surrogateescape",
                           input=feed, stdin=None if feed is not None else subprocess.DEVNULL,
                           env={**os.environ, "GIT_OPTIONAL_LOCKS": "0"})
    except OSError as e:
        raise Failed(f"cannot run git: {e.strerror}")
    return p.returncode, p.stdout, p.stderr.strip()


def reflog_times(repo, ref):
    """[(time, what happened)], newest first, of a ref's moves in this checkout. Empty when it keeps no reflog."""
    code, out, _ = git(repo, "log", "-g", "--format=%gd%x09%gs", "--date=unix", ref, "--")
    moves = []
    for line in out.splitlines() if code == 0 else []:
        m = re.match(r".*@\{(\d+)\}\t(.*)\Z", line)
        if m:
            moves.append((datetime.fromtimestamp(int(m.group(1)), UTC), m.group(2)))
    return moves


def branch_clue(repo, branch):
    """({label: time}, in the order printed) for one local branch."""
    ref = f"refs/heads/{branch}"
    code, out, err = git(repo, "log", "-1", "--format=%cI", ref, "--")
    if code != 0:
        raise Failed(f"cannot read branch {branch} in {repo}: {err.splitlines()[0] if err else 'git log failed'}")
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
    """(the pause to report or None, the earlier pauses of at least the threshold)."""
    live = [p for p in found if after is None or p[2] > after]
    long = [p for p in live if p[0] >= threshold]
    if long:
        return long[-1], long[:-1]
    recent = [p for p in live if (now - p[2]).total_seconds() <= threshold]
    return (max(recent, key=lambda p: (p[0], p[2])) if recent else None), []


def gap_arguments(args):
    """{transcript, branches: [(repo, branch)], notes: [file], threshold, after, now} from the command line."""
    got = {"transcript": None, "branches": [], "notes": [], "threshold": 24.0, "after": None, "now": None}
    repo, used, rest = None, True, list(args)
    while rest:
        flag = rest.pop(0)
        if flag not in ("--transcript", "--repo", "--branch", "--notes", "--threshold", "--after", "--now"):
            raise Failed(f"usage: unknown argument {flag}")
        if not rest:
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
        chosen, earlier = choose(pauses(times, now), threshold, asked["after"], now)
        for seconds, start, end, _ in earlier[-LISTED:]:
            print(f"pause\t{span(seconds)}\t{show(start)}\t{show(end)}\tearlier, and at least the threshold")
        if len(earlier) > LISTED:
            print(f"pause\t{len(earlier) - LISTED} more earlier pause(s) of at least the threshold are not listed")
        if chosen is None:
            raise Failed("no pause ended after --after")
        seconds, start, end, still_open = chosen
        for when, what in others:
            if start + timedelta(minutes=1) < when < end - timedelta(minutes=1):
                print(f"note\t{what} {show(when)}, during the pause: the transcript shows this session wrote nothing then, so someone else did that")
    else:
        usable = [(when, what) for when, what in others if when <= now]
        if not usable:
            raise Failed("no clue gave a time: pass --transcript, a --repo with a --branch, or --notes")
        start, what = min(usable, key=lambda clue: clue[0])   # of two at the same time, the one named first
        seconds, end, still_open = (now - start).total_seconds(), now, True
        print(f"note\tno transcript time, so the earliest of the other clues is taken ({what}): any of them can be moved by someone else")

    print(f"last active\t{show(start)}")
    if not still_open:
        print(f"resumed\t{show(end)}\t{span((now - end).total_seconds())} ago")
    print(f"now\t{show(now)}")
    print(f"away\t{span(seconds)}")
    over = seconds >= threshold
    print(f"VERDICT: away {span(seconds)}, {'at or over' if over else 'under'} the {asked['threshold']:g} hour threshold")
    return 1 if over else 0


def plain(text):
    """Text that came from git, fit to print in one field of one line."""
    text = text.encode("utf-8", "backslashreplace").decode("utf-8")
    return "".join(c if c.isprintable() else "?" for c in text)


def first_line(text):
    return text.strip().splitlines()[0] if text.strip() else "no message"


def repository(repo):
    code, _, err = git(repo, "rev-parse", "--git-dir")
    if code != 0:
        raise Failed(f"cannot read {repo} as a git repository: {first_line(err)}")


def commit_of(repo, rev):
    """The commit a name stands for, or None."""
    code, out, _ = git(repo, "rev-parse", "--verify", "--quiet", "--end-of-options", rev + "^{commit}")
    return out.strip() if code == 0 and out.strip() else None


def remote_of(repo, ref):
    """The remote a branch named like origin/main is on, or Failed."""
    code, out, _ = git(repo, "remote")
    names = [name for name in out.splitlines() if ref.startswith(name + "/")] if code == 0 else []
    if not names:
        raise Failed(f"{ref} is on no remote of this repository: name a remote's branch, like origin/main")
    return max(names, key=len)


def fetch(repo, remote, seconds):
    """Bring what this checkout knows of REMOTE up to date, and drop its record of branches gone from there."""
    try:
        p = subprocess.Popen(["git", "-C", repo, "fetch", "--prune", "--quiet", remote], stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, errors="surrogateescape",
                             env={**os.environ, "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0"})
    except OSError as e:
        raise Failed(f"cannot run git: {e.strerror}")
    try:
        _, err = p.communicate(timeout=seconds)
    except subprocess.TimeoutExpired:
        p.kill()
        try:
            p.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            pass   # a helper git started still holds the pipe, and is not waited for
        raise Failed(f"git fetch {remote} did not finish in {seconds:g} seconds, so what this checkout knows of {remote} may be stale "
                     "(a fetch that waits on a passphrase or an approval nobody gives looks like this)")
    if p.returncode != 0:
        raise Failed(f"git fetch {remote} failed, so what this checkout knows of {remote} may be stale: {first_line(err)}")


def refresh(repo, base, others, seconds):
    """Fetch BASE's remote and the remotes of OTHERS. The commit BASE is at afterwards, or None when the fetch found it gone."""
    remote = remote_of(repo, base)
    existed = commit_of(repo, f"refs/remotes/{base}") is not None
    for name in dict.fromkeys([remote] + [remote_of(repo, ref) for ref in others]):
        fetch(repo, name, seconds)
        print(f"fetched\t{name}")
    now = commit_of(repo, f"refs/remotes/{base}")
    if now is None and not existed:
        raise Failed(f"{remote} has no branch {base[len(remote) + 1:]}")
    return now


def copies(repo, branch, base):
    """The remote branches that are BRANCH's own copy: its upstream, and a branch of its name on a remote. BASE is never one."""
    found = []
    # for-each-ref names the upstream also when it is gone, which rev-parse does not: a later run still says so.
    code, out, _ = git(repo, "for-each-ref", "--format=%(upstream)", f"refs/heads/{branch}")
    if code == 0 and out.strip().startswith("refs/remotes/"):
        found.append(out.strip()[len("refs/remotes/"):])
    code, out, _ = git(repo, "remote")
    for remote in out.splitlines() if code == 0 else []:
        if commit_of(repo, f"refs/remotes/{remote}/{branch}"):
            found.append(f"{remote}/{branch}")
    return [ref for ref in dict.fromkeys(found) if ref != base]


def count(repo, *revs):
    code, out, err = git(repo, "rev-list", "--count", *revs, "--")
    if code != 0:
        raise Failed(f"git rev-list failed in {repo}: {first_line(err)}")
    return int(out.strip())


def on(repo, commit, base_sha):
    """Is the commit on the history of the base?"""
    code, _, err = git(repo, "merge-base", "--is-ancestor", commit, base_sha)
    if code not in (0, 1):
        raise Failed(f"git merge-base failed in {repo}: {first_line(err)}")
    return code == 0


def since_point(repo, base_sha, since):
    """(commit or None, how it was chosen) for --since. None is before the base's first commit."""
    when = parse_time(since, date_alone=True)
    if when is None:
        sha = commit_of(repo, since)
        if sha is None:
            raise Failed(f"usage: --since takes a commit of this repository, or a time with a zone, or a date, and {since} is none of them")
        return sha, "the commit given"
    code, out, err = git(repo, "rev-list", "-1", "--first-parent", "--before=" + when.strftime("%Y-%m-%dT%H:%M:%S+00:00"), base_sha, "--")
    if code != 0:
        raise Failed(f"git rev-list failed in {repo}: {first_line(err)}")
    if not out.strip():
        return None, f"no commit on its first-parent line is as old as {show(when)}, so all of it counts"
    return out.strip(), f"where its first-parent line stood at {show(when)}, going by commit dates, which whoever commits sets"


def changes(repo, old, new, paths=()):
    """[(status letter, file)] that differ between two commits or trees, with every name from the top of the checkout."""
    code, out, err = git(repo, "diff-tree", "-r", "--no-renames", "--name-status", "-z", old, new, "--", *paths)
    if code != 0:
        raise Failed(f"git diff-tree failed in {repo}: {first_line(err)}")
    tokens = out.split("\0")
    return list(zip(tokens[0::2], tokens[1::2]))


def landings(repo, revs, paths=()):
    """[(commit, time, author, subject, [files])], newest first: the commits of revs on the first-parent line, each
    with the files it changes against its first parent, so a merge carries everything it brought in. With paths,
    only the commits that change one of them, and only those files."""
    # Every setting that could change what this prints is named here: the output is parsed.
    code, out, err = git(repo, "log", "--first-parent", "--diff-merges=first-parent", "--no-renames", "--no-relative",
                         "--ignore-submodules=none", "--no-color", "--no-show-signature", "--name-only", "-z",
                         "--format=%x01%H%x09%cI%x09%an%x09%s", *revs, "--", *paths)
    if code != 0:
        raise Failed(f"git log failed in {repo}: {first_line(err)}")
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


def split_arguments(args, flags):
    """(the plain arguments, {flag: value}) where each flag takes one value and is given once."""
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
            raise Failed(f"usage: unknown argument {word}")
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


def cmd_base(args):
    words, got = split_arguments(args, ("--since", "--fetch-timeout"))
    if len(words) != 3:
        raise Failed("usage: base REPO BASE BRANCH [--since COMMIT-or-TIME] [--fetch-timeout SECONDS]")
    repo, base, branch = words
    seconds = fetch_seconds(got)
    repository(repo)
    head = commit_of(repo, f"refs/heads/{branch}")
    if head is None:
        raise Failed(f"{repo} has no local branch {branch}")
    before = copies(repo, branch, base)
    base_sha = refresh(repo, base, before, seconds)
    if base_sha is None:
        return gone(base)
    print(f"base\t{base}\t{base_sha}")
    code, out, _ = git(repo, "merge-base", base_sha, head)
    if code != 0 or not out.strip():
        raise Failed(f"{branch} and {base} share no history")
    fork = out.split()[0]
    start, how = since_point(repo, base_sha, got["--since"]) if "--since" in got else (fork, f"where {branch} left {base}")
    print(f"since\t{start or 'the beginning'}\t{how}")
    since = [] if start is None else ["^" + start]
    found = []   # what moved, for the verdict

    behind, ahead = count(repo, base_sha, "^" + head), count(repo, head, "^" + base_sha)
    print(f"behind\t{behind}\tcommit(s) on {base} that {branch} lacks")
    print(f"ahead\t{ahead}\tcommit(s) on {branch} that {base} lacks")
    moved = count(repo, base_sha, *since)
    print(f"moved\t{moved}\tcommit(s) reached {base} since then, {count(repo, '--first-parent', base_sha, *since)} of them on its first-parent line")
    mine = {name for _, name in changes(repo, fork, head)}
    print(f"files\t{len(mine)}\tfile(s) {branch} changes")
    touching = []
    for entry in landings(repo, [base_sha, "^" + head, *since]):
        shared = [name for name in entry[4] if name in mine]
        if shared:
            touching.append((entry, shared))
    for entry, shared in touching[:SHOWN]:
        print(f"touch\t{describe(entry)}\t{named(shared)}")
    if len(touching) > SHOWN:
        print(f"touch\t{len(touching) - SHOWN} older commit(s) that touch its files are not listed")
    if moved:
        found.append(f"{moved} commit(s) reached {base}, and {len(touching)} of those on its first-parent line touch files {branch} changes")
    if start is not None and not on(repo, start, base_sha):
        print(f"note\t{start[:12]} is not on {base}: {base} was rewritten since, or that commit was never on it")
        found.append(f"{base} does not hold the commit given")

    refs = list(dict.fromkeys(before + copies(repo, branch, base)))
    for ref in refs:
        there = commit_of(repo, f"refs/remotes/{ref}")
        if there is None:
            print(f"note\t{ref} is gone from its remote: the branch was deleted there, as a merged pull request's often is")
            found.append(f"{ref} is gone from its remote")
            continue
        extra = count(repo, there, "^" + head)
        newest = f"\tnewest\t{describe(landings(repo, ['-1', there])[0])}" if extra else ""
        print(f"pushed\t{ref}\t{extra}\tcommit(s) there that {branch} lacks{newest}")
        if extra:
            found.append(f"{extra} commit(s) on {ref} that {branch} lacks")
    if not refs:
        print(f"note\t{branch} has no copy on a remote that this checkout knows")

    if found:
        print("VERDICT: " + "; ".join(found))
        return 1
    print(f"VERDICT: nothing reached {base} since then, and no copy of {branch} on a remote is ahead of it"
          + (f"; {branch} is {behind} commit(s) behind {base}" if behind else ""))
    return 0


def cmd_rules(args):
    words, got = split_arguments(args, ("--since", "--fetch-timeout"))
    if len(words) != 2 or "--since" not in got:
        raise Failed("usage: rules REPO BASE --since COMMIT-or-TIME [--fetch-timeout SECONDS]")
    repo, base = words
    seconds = fetch_seconds(got)
    repository(repo)
    base_sha = refresh(repo, base, [], seconds)
    if base_sha is None:
        return gone(base)
    print(f"base\t{base}\t{base_sha}")
    start, how = since_point(repo, base_sha, got["--since"])
    print(f"since\t{start or 'the beginning'}\t{how}")
    if start is not None and not on(repo, start, base_sha):
        print(f"note\t{start[:12]} is not on {base}: {base} was rewritten since, or that commit was never on it")
    if start is None:
        code, out, err = git(repo, "hash-object", "-t", "tree", "--stdin", feed="")
        if code != 0:
            raise Failed(f"git hash-object failed in {repo}: {first_line(err)}")
    differ = changes(repo, start or out.strip(), base_sha, RULES)
    commits = landings(repo, [base_sha] + ([] if start is None else ["^" + start]), RULES)
    for entry in commits:
        print(f"rule\t{describe(entry)}\t{named(entry[4])}")
    for status, name in differ:
        print(f"{'removed' if status == 'D' else 'reread'}\t{plain(name)}")
    if differ:
        print(f"VERDICT: {len(differ)} file(s) of the repository's instructions differ on {base}")
        return 1
    if commits:
        print(f"note\t{len(commits)} commit(s) changed the repository's instructions and left them as they were")
    print(f"VERDICT: the repository's instructions on {base} are as they were")
    return 0


COMMANDS = {"gap": cmd_gap, "base": cmd_base, "rules": cmd_rules}


def main(argv):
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


if __name__ == "__main__":
    sys.exit(main(sys.argv))
