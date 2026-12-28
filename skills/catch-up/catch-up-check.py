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

Every subcommand ends with a line that starts with `VERDICT:`. Exit 3 means it
could not tell (a usage error, a file or a git command that failed, or no clue
that gave a time), and the verdict line then starts with `VERDICT: error`. It
never reports "could not tell" as "nothing moved". It changes nothing.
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


def git(repo, *args):
    try:
        p = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, errors="replace",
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


COMMANDS = {"gap": cmd_gap}


def main(argv):
    if len(argv) < 2 or argv[1] not in COMMANDS:
        sys.stderr.write(__doc__.split("\n\n", 1)[1].split("\n\nEvery subcommand")[0] + "\n")
        print("VERDICT: error (usage)")
        return 3
    try:
        return COMMANDS[argv[1]](argv[2:])
    except Failed as e:
        sys.stderr.write(f"catch-up-check: {e}\n")
        print(f"VERDICT: error ({e})")
        return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv))
