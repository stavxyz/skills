#!/usr/bin/env python3
"""mutate-close-check.py: does test-close-check.sh notice when close-check.py is broken?

Usage: tests/wrap-up/mutate-close-check.py [--fuzz] [--jobs N] [--timeout SECONDS] [--only TEXT]...

Each mutation below breaks one behaviour of skills/wrap-up/close-check.py. The
script, the test, and the two files the test reads or runs (SKILL.md and
probe-processes-names.py) are copied to a scratch folder, the one change is
made there, and the test is run. A test
that still passes has MISSED that mutation: the behaviour is untested. A
test that does not finish is HUNG, which proves nothing. A test that a
signal stopped is KILLED, which proves nothing either: something outside
this script stopped it, and the mutation has to be run again. A signal that
stops one command inside a test is not seen: the test goes on, a case fails
for want of that command, and the mutation reads as CAUGHT. A mutation whose
text is no longer in the script exactly once is STALE and has to be
rewritten. The unchanged script is run first: if its test fails, no
mutation's result would mean anything, and the run stops. Nothing in the
repository is changed. Every test run gets its own
process group, which is stopped when the run ends or when this script is
interrupted, by SIGTERM, SIGINT, or SIGHUP, and its own folder, with a temp
folder in it, inside a scratch folder that this script makes under the
system temp folder. A SIGHUP that was ignored when the script started, as
under nohup, stays ignored, and the run goes on. A test that is stopped
cannot open again a folder it had locked, so this script does that for it.

A test's folder holds everything its test wrote, and is removed as soon as
the test has ended, unless a printed line names it: the folder of a MISSED
or a KILLED mutation stays to be read, and so does the one of the unchanged
script when its test fails. When the run ends, by its verdict, by an error
of Python's, or by one of those three signals, every test's folder that no
line names is removed, and the scratch folder with them when nothing is
left in it. Only the folders this script made are removed: what a test put
beside its folder stays, whatever its name, and so does a link that a test
put where its folder was, which is not followed. Where something stays, a
line `kept<TAB>the scratch folder<TAB>N folder(s) named in this output` is
printed before the verdict, and it goes on to count the folders that could
not be removed and what this run did not make. A signal that arrives once
the run has its verdict, which is after the last mutation's line is
printed, changes nothing: the folders are removed, and the verdict is
printed as it stands. Before that it ends the run as an interrupt. A run
that any other signal ends, as SIGKILL does, removes nothing more: the
tests that were running then go on to their end, and their folders are
left. Where a line cannot be printed, because the reader of stdout has
gone (a pipe into `head`), the run ends as with an error of Python's: its
tests are stopped and its folders removed before anything else is tried,
with them the folder that the line would have named, and the exit is 3,
whether or not the verdict could be printed.

--fuzz       break tests/wrap-up/fuzz-branches.py, the check that judges
             `branches` on random histories, and run test-fuzz-branches.sh
             on each copy: a check that passes whatever it is given proves
             nothing about the script. Run it after changing either file
--jobs N     run N tests at a time (default 4). The whole run is one run of
             the test for each mutation, and the test alone took 73 seconds
             at a load average of 5 and 182 seconds at one of 22 on
             2026-12-28, on a 10-core Mac: start it in the background
--timeout SECONDS
             how long one test may run before it is HUNG (default 600); raise
             it on a loaded machine, where a slow test reads as a hung one
--only TEXT  run only the mutations whose label contains TEXT; given more than
             once, those whose label contains any of them

Run it after changing close-check.py or its test, as an ordinary user: as root
the test skips its cases about files and folders a user may not open, and
their mutations read as MISSED. So does, on another system, a mutation whose label
ends in one of two notes. "(seen only where lsof is asked)": the mutation is
in how a working directory is read from lsof, which is not asked where there
is a /proc, as on Linux. "(seen on macOS only)": the case that catches it
rests on what holds on macOS, where the filesystem takes one way of composing
an accented letter, or one case, for another in a file's name, and where
Python reads a file's name as UTF-8 in every locale. The last line of stdout is
`VERDICT: all N mutations caught` (exit 0) or `VERDICT: M missed, H hung,
S stale, K stopped by a signal` (exit 1). Exit 3 is a usage error, a test that fails on the
unchanged script, an interrupt (`VERDICT: error (interrupted)`), an error of
Python's in the run, whose traceback goes to stderr before `VERDICT: error (...)`,
or a verdict that could not be printed.
"""
import concurrent.futures
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import traceback

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = "skills/wrap-up/close-check.py"
TEST = "tests/wrap-up/test-close-check.sh"
BESIDE = ("skills/wrap-up/SKILL.md", "tests/wrap-up/probe-processes-names.py")   # what else the test reads or runs, copied beside the two as it is
FUZZ = ("tests/wrap-up/fuzz-branches.py", "tests/wrap-up/test-fuzz-branches.sh", ("skills/wrap-up/close-check.py",))
TIMEOUT = 600
SIGNALS = {int(s) for s in signal.valid_signals()}

FUZZ_MUTATIONS = [
    ('fuzz: a base event that leaves the base as a whole commit would is still called part of one', '            if kind in ("partial", "squash") and any(main == with_all(before, whole) for whole, _ in commits):\n', '            if kind == "squash" and any(main == with_all(before, whole) for whole, _ in commits):\n'),
    ('fuzz: a base event that is called a revert applies the change again', 'todo = list(reversed([inv for _, inv in rng.choice(applied_by_event)]))', 'todo = [op for op, _ in rng.choice(applied_by_event)]'),
    ('fuzz: the merges are asked from the fork and from the parent of the last commit only', 'for start in [fork, *(f"refs/heads/topic~{back}" for back in range(own - 1, 0, -1))]:', 'for start in [fork, *(f"refs/heads/topic~{back}" for back in range(min(own - 1, 1), 0, -1))]:'),
    ('fuzz: a file the named commit lacks or still has is not judged', '    wrong += [(f, "<the file>") for f in sorted(files_touched) if (f in final) != (f in state)]\n', ''),
    ("fuzz: only the branch's first commit says what it changed", '                files_touched.add(f)\n        before = after\n    return touched, files_touched', '                files_touched.add(f)\n        before = after\n        break\n    return touched, files_touched'),
    ('fuzz: what the branch held only in between is not judged', '    touched, files_touched, before = set(), set(), base0\n    for _, after in commits:', '    touched, files_touched, before = set(), set(), base0\n    for _, after in commits[-1:]:'),
    ('fuzz: a line the named commit still has is not judged, only one it lacks', 'if (t in final.get(f, [])) != (t in state.get(f, []))]', 'if (t in final.get(f, [])) and not (t in state.get(f, []))]'),
    ('fuzz: one moved line excuses everything else that is wrong', '    if all(t not in final.get(f, []) and moved(f, t) for f, t in wrong) and merges():', '    if any(t not in final.get(f, []) and moved(f, t) for f, t in wrong) and merges():'),
    ('fuzz: a removed line the named commit has is excused wherever it is', '    if all(t not in final.get(f, []) and moved(f, t) for f, t in wrong) and merges():', '    if all(t not in final.get(f, []) for f, t in wrong) and merges():'),
    ('fuzz: a moved line is excused where a merge of the branch conflicts', 'and moved(f, t) for f, t in wrong) and merges():', 'and moved(f, t) for f, t in wrong):'),
    ('fuzz: a merge that goes through and changes the named commit counts as changing nothing', 'if merged.returncode != 0 or merged.stdout.split()[:1] != tree:', 'if merged.returncode != 0:'),
    ("fuzz: a merge that conflicts and builds the named commit's own tree counts as changing nothing", 'if merged.returncode != 0 or merged.stdout.split()[:1] != tree:', 'if merged.stdout.split()[:1] != tree:'),
    ("fuzz: the merges are asked from the named commit, and not from where the branch left the base", 'f"--merge-base={start}", commit, "refs/heads/topic"]', 'f"--merge-base={commit}", commit, "refs/heads/topic"]'),
    ("fuzz: the merge is asked from the fork alone, and not from the parent of each later commit of the branch", 'for start in [fork, *(f"refs/heads/topic~{back}" for back in range(own - 1, 0, -1))]:', 'for start in [fork]:'),
    ('fuzz: a line the base took out for good counts as one it moved', 'and f"-{tok}".encode() in lines and f"+{tok}".encode() in lines', 'and f"-{tok}".encode() in lines'),
    ("fuzz: whether the base moved a line is asked of another diff than git's merges use", '"diff", "--histogram", "--no-ext-diff"', '"diff", "--no-ext-diff"'),
    ('fuzz: an answer at the stated limit is counted as a violation', '        if kind == "limit":\n            tally["limits"] += 1', '        if kind == "limit":\n            tally["violations"] += 1'),
    ('fuzz: an answer at the stated limit is not counted', '        if kind == "limit":\n            tally["limits"] += 1', '        if kind == "limit":\n            pass'),
    ('fuzz: an answer that breaks the rule is not counted', '        elif kind == "violation":\n            tally["violations"] += 1', '        elif kind == "violation":\n            pass'),
    ('fuzz: a removable that names no commit of the base passes', 'if full else ("violation", [("?", "no commit named")]))', 'if full else ("ok", []))'),
    ('fuzz: a script that gives no answer is no violation', '    else:   # no answer is no pass: the script failed, and says why on its last line\n        tally["violations"] += 1', '    else:   # no answer is no pass: the script failed, and says why on its last line\n        pass'),
    ('fuzz: a seed skipped as already there is not counted', '            tally["skipped"] += 1\n', ''),
    ('fuzz: a seed that makes no history is not counted', '            tally["empty"] += 1\n', ''),
    ('fuzz: a run in which no branch was called removable passes', ' else "no branch was called removable, so no answer was judged" if not tally["removable"] else "")', ' else "")'),
    ('fuzz: a run in which a history could not be built passes', '"a history could not be built" if tally["unbuilt"] else "no history', '"no history'),
    ('fuzz: a run that built no history says that no answer was judged, and not why', '"no history was built" if not tally["built"]\n               else ', ''),
    ('fuzz: an import that fails without a word counts as a history', '    if fork is None:\n        tally["unbuilt"] += 1', '    if failed:\n        tally["unbuilt"] += 1'),
    ('fuzz: a history that could not be built is not counted', '    if fork is None:\n        tally["unbuilt"] += 1', '    if fork is None:'),
    ('fuzz: the verdict leaves out the histories that could not be built', " that make no history, and\"\n               f\" {tally['unbuilt']} that could not be built\")", ' that make no history")'),
    ('fuzz: every branch is one commit', '    for _ in range(rng.randint(1, 4)):\n        ops = []', '    for _ in range(1):\n        ops = []'),
    ('fuzz: the base never squashes', '["land", "squash", "partial", "own", "revert"], [35, 15, 10, 30, 10]', '["land", "squash", "partial", "own", "revert"], [50, 0, 10, 30, 10]'),
    ('fuzz: the base never reverts', '["land", "squash", "partial", "own", "revert"], [35, 15, 10, 30, 10]', '["land", "squash", "partial", "own", "revert"], [35, 15, 10, 40, 0]'),
    ('fuzz: the base never lands part of a commit', '["land", "squash", "partial", "own", "revert"], [35, 15, 10, 30, 10]', '["land", "squash", "partial", "own", "revert"], [35, 15, 0, 40, 10]'),
    ('fuzz: branches kept for one reason on different paths are separate rows', 're.sub(r" \\([^)]*\\)", "", answer.split("\\t", 2)[2])', 'answer.split("\\t", 2)[2]'),
    ('fuzz: the rows of kept branches are sorted least frequent first', 'sorted(why_kept.items(), key=lambda kv: -kv[1])', 'sorted(why_kept.items(), key=lambda kv: kv[1])'),
    ('fuzz: a run asks the merges from the fork alone, whatever the branch holds', 'lambda: merges_into(repo, fork, full[0], len(commits))', 'lambda: merges_into(repo, fork, full[0], 1)'),
    ('fuzz: a squash joins one commit only', 'upto = rng.randint(landed + 1, len(commits))', 'upto = landed + 1'),
    ("fuzz: the base's own changes are placed anywhere, and not at the lines the branch changed", 'w.random_op(main, near=touched)', 'w.random_op(main)'),
    ('fuzz: a run whose only wrong answers are at the stated limit is no pass', 'return (1 if tally["violations"] else 0), f"VERDICT: {tallied}"', 'return (1 if tally["violations"] or tally["limits"] else 0), f"VERDICT: {tallied}"'),
    ('fuzz: a line the base has for a reason of its own counts as one it moved', 'and f"-{tok}".encode() in lines and f"+{tok}".encode() in lines', 'and f"+{tok}".encode() in lines'),
    ('fuzz: a base event that leaves the base as it was still makes a commit', '        if applied and main != before:\n', '        if applied:\n'),
    ('fuzz: with_all stops at the first change that does not apply', '        except (KeyError, ValueError):\n            continue\n        apply(out, op)\n    return out\n', '        except (KeyError, ValueError):\n            break\n        apply(out, op)\n    return out\n'),
    ('fuzz: with_all changes the state it was given', '    out = copy(state)\n    for op in ops:\n        try:\n            inverse(out, op)\n', '    out = state\n    for op in ops:\n        try:\n            inverse(out, op)\n'),
    ('fuzz: an event that leaves the base as one whole commit would is called a squash', '                # other changes the base had already.\n                what = "land"\n', '                # other changes the base had already.\n                what = "squash"\n'),
    ('fuzz: with_all applies nothing, so no state is what a whole commit would leave', '        apply(out, op)\n    return out', '        pass\n    return out'),
    ('fuzz: the merges are asked from the fork and from the parent of the second commit only', 'for back in range(own - 1, 0, -1))]:', 'for back in range(own - 1, max(own - 2, 0), -1))]:'),
    ('fuzz: a squash that leaves the base as one whole commit would is still called a squash', '            if kind in ("partial", "squash") and any(main == with_all(before, whole) for whole, _ in commits):\n', '            if kind == "partial" and any(main == with_all(before, whole) for whole, _ in commits):\n'),
]

MUTATIONS = [
    ('marked: the entry is not written again, so git goes by its mark', '        git_bytes(top, "update-index", "--cacheinfo", b",".join([mode, object_id, name]), env=env,\n                  settings=("core.ignoreStat=false", "core.splitIndex=false", "index.sparse=false", AS_NAMED))\n', ''),
    ('marked: the marks are cleared in the copy and the entry keeps its size and time, so git goes by those', '"update-index", "--cacheinfo", b",".join([mode, object_id, name]), env=env,', '"update-index", "--no-skip-worktree", "--", name, env=env); git_bytes(top, "update-index", "--no-assume-unchanged", "--", name, env=env,'),
    ('marked: in a checkout set to trust every file it records, the entry written again is one git does not look at', 'settings=("core.ignoreStat=false", "core.splitIndex=false", "index.sparse=false", AS_NAMED))', 'settings=("core.splitIndex=false", "index.sparse=false", AS_NAMED))'),
    ('marked: writing the entry again may add a shared index to the git folder', 'settings=("core.ignoreStat=false", "core.splitIndex=false", "index.sparse=false", AS_NAMED))', 'settings=("core.ignoreStat=false", "index.sparse=false", AS_NAMED))'),
    ('marked: a marked submodule is read as the checkout is set to ignore it', '"status", "--porcelain", "-z", "--untracked-files=normal", "--ignore-submodules=none",\n', '"status", "--porcelain", "-z", "--untracked-files=normal",\n'),
    ("marked: the checkout's own index is the one read and written", 'env = {**git_env(), "GIT_INDEX_FILE": copy, "GIT_OBJECT_DIRECTORY": stored,', 'env = {**git_env(), "GIT_OBJECT_DIRECTORY": stored,'),
    ("marked: the marked paths are listed from the checkout's own index, and their entries written to the copy", 'for name, mode, object_id in marked_entries(top, env)]', 'for name, mode, object_id in marked_entries(top)]'),
    ('marked: a git command that fails for a path reads as the same', '        return "could not tell", str(e)\n', '        return "same", ""\n'),
    ('marked: an edited path reads as the same', 'return ("edited", said[:2].decode("ascii", "replace")) if said else ("same", "")', 'return ("same", "")'),
    ('marked: a folder inside a checkout is taken for its top', '        top = one_line(git(folder, "rev-parse", "--show-toplevel"))\n', '        top = folder\n'),
    ('marked: a checkout given twice is answered for twice', '        if top in seen:\n            continue\n', ''),
    ('marked: the temporary folder with the copy of the index is left behind', '    with holding as folder:\n        copy, stored = os.path.join(folder, "index"), os.path.join(folder, "objects")\n', '    folder = tempfile.mkdtemp()\n    if folder:\n        copy, stored = os.path.join(folder, "index"), os.path.join(folder, "objects")\n'),
    ('every command: HUP and TERM end the script where it stands, and a temporary folder stays', '    for signum in STOPS:', '    for signum in (signal.SIGINT,):'),
    ('every command: HUP ends the script where it stands', '    for signum in STOPS:', '    for signum in (signal.SIGINT, signal.SIGTERM):'),
    ('every command: TERM ends the script where it stands', '    for signum in STOPS:', '    for signum in (signal.SIGHUP, signal.SIGINT):'),
    ("every command: INT ends the script with Python's own complaint", '    for signum in STOPS:', '    for signum in (signal.SIGHUP, signal.SIGTERM):'),
    ('every command: a second signal while the script is ending stops the removal of its temporary folder', '    for other in STOPS:\n        signal.signal(other, ending)\n', ''),
    ('every command: a signal the caller ignores stops the script', '        if signal.getsignal(signum) is not signal.SIG_IGN:', '        if signum:'),
    ('marked: exit 0 when a path was edited', 'return 1 if counts["edited"] or counts["could not tell"] else 0', 'return 1 if counts["could not tell"] else 0'),
    ('marked: exit 0 when a path could not be told', 'return 1 if counts["edited"] or counts["could not tell"] else 0', 'return 1 if counts["edited"] else 0'),
    ('marked: a repository with no index is an error', '    if not os.path.exists(index):   # a repository that has never staged a file has no index, and so no marked path\n        return []\n', ''),
    ("marked: an index that cannot be copied is Python's own complaint, and not an error the verdict states", '        except OSError as e:\n            raise Failed(f"the index of {top} could not be copied: {e.strerror}")\n', '        except ZeroDivisionError:\n            pass\n'),
    ('unpushed, branches, and marked: an entry of the index in a form the script does not read is passed over', '        if not tab or len(fields) != 4:\n            raise Failed(', '        if not tab or len(fields) != 4:\n            continue\n            raise Failed('),
    ('marked: nothing is printed for a path that is the same', '            counts[word] += 1\n            print(', '            counts[word] += 1\n            if word != "same":\n                print('),
    ('marked: the verdict counts no path', '" {counts[\'could not tell\']} that could not be told" if total else "VERDICT: no marked path")', '" {counts[\'could not tell\']} that could not be told" if not total else "VERDICT: no marked path")'),
    ("unpushed: commits on a remote are counted too", '"rev-list", "--count", commit, "--not", "--remotes", "--"', '"rev-list", "--count", commit, "--"'),
    ("unpushed: every tip counts as ahead of the remotes", "        ahead = set(out.split())", "        ahead = {c for _, c in refs}"),
    ("unpushed: only branches are read, not tags or rescue refs", 'if ref.startswith(("refs/remotes/", "refs/prefetch/")) or ref == "refs/stash":', 'if not ref.startswith("refs/heads/"):'),
    ("unpushed: git maintenance's prefetch refs are read as local work", '("refs/remotes/", "refs/prefetch/")', '("refs/remotes/",)'),
    ("unpushed: a repository given twice is read twice", "    if key in seen:\n        return []", "    if False:\n        return []"),
    ("unpushed: a submodule's main worktree is taken to be its git folder", "                if first and present:", "                if False:"),
    ("unpushed: a tag's line does not say what it cannot tell", 'lines.append(listed("unpushed", top, f"{ref}\\t{counted[commit]} commit(s) on no remote branch{note}; "', 'lines.append(listed("unpushed", top, f"{ref}\\t{counted[commit]} commit(s) on no remote{note}"'),
    ("unpushed: a detached HEAD is compared with remotes only", '"HEAD", "--not", "--remotes", "--branches", "--"', '"HEAD", "--not", "--remotes", "--"'),
    ("unpushed: the repository's untracked-files setting is obeyed", "\"--porcelain\", \"--untracked-files=normal\", ", "\"--porcelain\", "),
    ("unpushed: stashes are ignored", "    if stashes:\n        lines.append", "    if False:\n        lines.append"),
    ("unpushed: a worktree whose folder is gone is read anyway", "        if not present:\n            lines.append", "        if False:\n            lines.append"),
    ("unpushed: nested repositories are not read", "        subs += nested_repositories(path)\n", ""),
    ("unpushed: git may take locks and rewrite the index", "\"GIT_OPTIONAL_LOCKS\": \"0\", \"GIT_NO_LAZY_FETCH\": \"1\", ", ""),
    ("unpushed: the exit code is always 0", "    return 1 if lines else 0", "    return 0"),
    ('branches: paths are read from the folder that was given, not from the top of the checkout', 'top = one_line(out) if code == 0 and one_line(out) else repo', 'top = repo'),
    ("branches: a path that holds a newline is sent as two paths", "    if any(b\"\\n\" in path or path.endswith(b\"\\r\") for path in paths):\n        paths = []\n", ""),
    ("unpushed: a repository whose git folder is kept elsewhere stops the run", "if code != 0 and in_main_worktree(repo):", "if False:"),
    ("secrets: a marker that lies across two chunks is missed", "tail = text[-READ_OVERLAP:]", 'tail = ""'),
    ("branches: nested repositories in the worktree are not read", "                for sub in nested_repositories(path):", "                for sub in []:"),
    ("branches: merge commits are not looked at", "        if not on_remote and merges:", "        if False:"),
    ("branches: every head counts as on a remote", '        on_remote = bool(git(repo, "branch", "-r", "--contains", ref).strip())', "        on_remote = True"),
    ("branches: no head counts as on a remote", '        on_remote = bool(git(repo, "branch", "-r", "--contains", ref).strip())', "        on_remote = False"),
    ("branches: a dirty tree is not a reason to keep", "                    if changed:\n                        reasons.append", "                    if False:\n                        reasons.append"),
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
    ('processes: a folder whose name starts the same counts as inside', 'return any(path == r or path.startswith(r.rstrip(os.sep) + os.sep) for r in roots)', 'return any(path.startswith(r) for r in roots)'),
    ("processes: a longer folder name in a command counts as a match", 're.escape(spelling) + r"(?![\\w.-])", command', "re.escape(spelling), command"),
    ("processes: the pid is read only when it comes first", 'if rest[0] == "--descendants-of":', 'if rest[0] == "--descendants-of" and not folders:'),
    ("boxes: an indented comment is not seen", 'COMMENT_OPEN = re.compile(r"^[ \\t]*<!--")', 'COMMENT_OPEN = re.compile(r"^<!--")'),
    ("processes: a folder is named only before a slash, a space, or the end", ' + r"(?![\\w.-])", command', ' + r"(?=$|[/\\s])", command'),
    ('processes: an lsof that fails reads as no working directories (seen only where lsof is asked)', '    if os.getpid() not in dirs:', '    if False:'),
    ("processes: this process's ancestors are listed", "if p not in mine and row[0] != os.getpid()", "if p != os.getpid() and row[0] != os.getpid()"),
    ('processes: only the resolved path is looked for in commands', 'spellings.update({os.path.abspath(d), real, stored})', 'spellings.update({real, stored})'),
    ('processes: the folder is looked for only as it was given, neither resolved nor under the name the filesystem holds', '        real = os.path.realpath(d)\n        stored = as_stored(real)\n', '        real = os.path.abspath(d)\n        stored = real\n'),
    ("processes: only direct children are descendants", "            seen.add(up)\n            up = table[up][0]\n", "            break\n"),
    ("processes: this script's own ps is listed", "and row[0] != os.getpid() and running(row)]", "and running(row)]"),
    ("processes and stop: an exited, unreaped process counts as running", '    return row is not None and not row[4].startswith("Z")', "    return row is not None"),
    ("processes: orphans are not marked", 'orphan = " orphan" if ppid == 1 else ""', 'orphan = ""'),
    ("processes: ps runs in the caller's locale", '"pid=,ppid=,rss=,stat=,lstart=,command="],\n                         env={**os.environ, "LC_ALL": "C"})', '"pid=,ppid=,rss=,stat=,lstart=,command="],\n                         env=dict(os.environ))'),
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
    ("branches: a merge that conflicts and builds the commit's own tree counts as one that changes nothing", "    if code == 0 and OBJECT_ID.match(built):", "    if OBJECT_ID.match(built):"),
    ("branches: git's complaint about a merge it could not make is dropped", '    return False, err.split("\\n")[0] or f"git merge-tree exited {code}"\n', '    return False, ""\n'),
    ("branches: a temporary repository that cannot be made is an error for every branch", "        except Failed as e:\n            return None, f\"{ahead} commit(s) that could not be compared with {base} ({e})\"\n", "        except Failed:\n            raise\n"),
    ("branches: only base's newest commit is tried", "        for commit, its_tree in tried[:scan]:", "        for commit, its_tree in []:"),
    ("branches: the scan tries one commit past its limit", "        for commit, its_tree in tried[:scan]:", "        for commit, its_tree in tried[:scan + 1]:"),
    ("branches: a scan that stopped at its limit does not say so", "    if len(tried) > scan:", "    if False:"),
    ("branches: a scan that tried every commit says it stopped early", "    if len(tried) > scan:", "    if len(tried) >= scan:"),
    ("branches: base's commits are tried whatever they change", " in mainline(top, f\"{fork}..{base}\", ends_with) if ", " in mainline(top, f\"{fork}..{base}\", []) if "),
    ("branches: base's side branches are walked too", "\"rev-list\", \"--first-parent\", \"--reverse\", ", "\"rev-list\", \"--reverse\", "),
    ("branches: base's commits are tried newest first", "\"--first-parent\", \"--reverse\", \"--format=%T\"", "\"--first-parent\", \"--format=%T\""),
    ("branches and marked: a path is read as a pattern", "[*GIT, *given, \"--literal-pathspecs\", \"-C\", repo, *args]", "[*GIT, *given, \"-C\", repo, *args]"),
    ("branches: past 200 paths, the wrong part of each path is asked about", "paths = sorted({path.split(b\"/\", 1)[0] for path in paths})", "paths = sorted({path.split(b\"/\", 1)[-1] for path in paths})"),
    ("branches: every path is asked about, however many", "    if len(paths) > PATHS_ASKED:", "    if False:"),
    ("branches: a commit with a message and no change is not looked for", "    if empty:\n", "    if False:\n"),
    ("branches: commits that add up to no change are compared", "    if tree[fork] == tree[ref]:", "    if False:"),
    ("branches: a history the base does not share is a crash", "    if code != 0 or not out.strip():\n        return None, f\"{ahead} commit(s) on a history", "    if False:\n        return None, f\"{ahead} commit(s) on a history"),
    ("branches: --scan with a word for its number is a crash", "if at + 1 == len(args) or not re.fullmatch(r\"[0-9]+\", args[at + 1]):", "if at + 1 == len(args):"),
    ("unpushed and branches: a git folder listed as the main worktree fails with git's words alone", "    if code != 0 and git_try(path, \"rev-parse\", \"--is-inside-work-tree\")[1].strip() == \"false\":", "    if False:"),
    ("boxes: a comment marker four or more spaces in is taken for code", "COMMENT_OPEN = re.compile(r\"^[ \\t]*<!--\")", "COMMENT_OPEN = re.compile(r\"^ {0,3}<!--\")"),
    ("boxes: a comment marker a tab in is not seen", "COMMENT_OPEN = re.compile(r\"^[ \\t]*<!--\")", "COMMENT_OPEN = re.compile(r\"^ *<!--\")"),
    ("processes: a longer path that ends with the folder counts as a match", "if not glued.startswith(\"/\") or os.path.normpath(\"/\" + (glued + spelling).lstrip(\"/\")) == spelling:", "if True:"),
    ("processes: a doubled slash before the folder is taken for a longer path", "os.path.normpath(\"/\" + (glued + spelling).lstrip(\"/\")) == spelling", "os.path.normpath(glued + spelling) == spelling"),
    ("processes: a .. before the folder is not followed", "os.path.normpath(\"/\" + (glued + spelling).lstrip(\"/\")) == spelling", "\"/\" + (glued + spelling).lstrip(\"/\") == spelling"),
    ("processes: a URL's host is taken for a folder", "        if glued.startswith(\"//\") and before[:len(before) - len(glued)].endswith(\":\"):", "        if False:"),
    ("processes: a URL's path before the folder is dropped", "            glued = glued[2:].partition(\"/\")[1] + glued[2:].partition(\"/\")[2]\n", "            glued = \"\"\n"),
    ("processes: what a path is glued to is read back through a colon, so a URL with a longer path names the folder", "PATH_BEFORE = re.compile(r\"[\\w./-]*\\Z\")", "PATH_BEFORE = re.compile(r\"\\S*\\Z\")"),
    ("processes: descendants of a pid that is not running are looked for", "    if ancestor is not None and not running(table.get(ancestor)):", "    if False:"),
    ('boxes: a form feed ends a line', 're.split(r"\\r\\n|\\r|\\n", body)', 'body.splitlines()'),
    ('boxes: a carriage return before the newline is kept', 're.split(r"\\r\\n|\\r|\\n", body)', 'body.split("\\n")'),
    ("branches: a commit of the base that is older than the branch's fork is tried", " if words[at] == \"commit\" and words[at + 1] in after]", " if words[at] == \"commit\"]"),
    ("branches: descent from the fork is asked of the first-parent line alone, which finds none below a merged line's tip", "\"rev-list\", \"--first-parent\", \"--reverse\", \"--format=%T\"", "\"rev-list\", \"--first-parent\", \"--ancestry-path\", \"--reverse\", \"--format=%T\""),
    ("every command: a setting the caller gave git with GIT_CONFIG_COUNT is dropped", "SETTINGS = (\"GIT_CONFIG_PARAMETERS\", \"GIT_CONFIG_COUNT\")", "SETTINGS = (\"GIT_CONFIG_PARAMETERS\",)"),
    ("every command: a setting the caller gave git with GIT_CONFIG_PARAMETERS is dropped", "SETTINGS = (\"GIT_CONFIG_PARAMETERS\", \"GIT_CONFIG_COUNT\")", "SETTINGS = (\"GIT_CONFIG_COUNT\",)"),
    ("every command: git's advice is read as its complaint", 'for line in stderr.split("\\n") if not line.startswith("hint:"))', 'for line in stderr.split("\\n"))'),
    ('every command: a failure a command printed on several lines is printed on several', '        return plain(re.sub(r"[ \\t\\r\\n]+", " ", super().__str__()).strip(" "))\n', '        return super().__str__()\n'),
    ("processes: a path glued to an option is read only as it was given", "        at = word.find(\"/\")\n", "        at = 0 if word.startswith(\"/\") else -1\n"),
    ("processes: only a full stop may end a word after a path", "word[at:].rstrip(WORD_END)}:", "word[at:].rstrip(\".\")}:"),
    ("processes: an exclamation mark after a path is read as part of it", "WORD_END = \".?!]}\"", "WORD_END = \".?]}\""),
    ("processes: a closing brace after a path is read as part of it", "WORD_END = \".?!]}\"", "WORD_END = \".?!]\""),
    ("branches: a path changed and put back within the branch is not looked for", "    if put_back:\n", "    if put_back and not ends_with:\n"),
    ("branches: this checkout's replace refs are obeyed", "\"GIT_NO_REPLACE_OBJECTS\": \"1\", ", ""),
    ("branches: this checkout's grafts file is obeyed", ", \"GIT_GRAFT_FILE\": os.devnull", ""),
    ("branches: a worktree that cannot be read stops the run", "                except Failed as e:\n                    reasons.append(f\"its worktree cannot be read ({e})\")\n", "                except Failed as e:\n                    raise\n"),
    ("branches: no temporary folder for the merges is a crash", "    except OSError as e:\n        return None, f\"{ahead} commit(s) that could not be compared with {base} (no temporary folder: {e.strerror})\"\n", "    except OSError as e:\n        raise\n"),
    ("branches: the commits tried are miscounted in the reason", "found in none of the {len(tried) + 1} commit(s)", "found in none of the {len(tried)} commit(s)"),
    ("processes: a word of a command is compared as it is written", "under(os.path.normpath(\"/\" + path.lstrip(\"/\")), spellings)", "under(path, spellings)"),
    ("processes: what ends a word after a path is read as part of the path", "for path in {word[at:], word[at:].rstrip(WORD_END)}:", "for path in {word[at:]}:"),
    ("unpushed and branches: the caller's GIT_DIR decides which repository is read", "for name, value in os.environ.items() if name not in ELSEWHERE}", "for name, value in os.environ.items()}"),
    ("branches: only what the branch ends up changing is merged, not each commit's step", "    for nth in dict.fromkeys([0, soon, *range(len(starts))]):\n", "    for nth in [0]:\n"),
    ("branches: git looks for the common commit of a merge itself", "\"--no-messages\", f\"--merge-base={start}\", commit, ref]", "\"--no-messages\", commit, ref]"),
    ("branches: a submodule's path that the user's setting hides is no path the branch changed", "\"--name-only\", \"-z\", \"--ignore-submodules=none\", old, new, \"--\")", "\"--name-only\", \"-z\", old, new, \"--\")"),
    ("branches: a submodule's path that the user's setting hides is no path a commit touched", "\"--name-only\", \"-z\",\n                    \"--ignore-submodules=none\", stdin=commits)", "\"--name-only\", \"-z\",\n                    stdin=commits)"),
    ("unpushed: a submodule that the user's setting hides is no uncommitted path", "\"--untracked-files=normal\", \"--ignore-submodules=none\", *more)", "\"--untracked-files=normal\", *more)"),
    ("branches: the temporary repository is made from git's template", "\"--bare\", \"--template=\", ", "\"--bare\", "),
    ("branches: a merge that could not be made while scanning is not said", "                complaints.append(complaint)\n", "                pass\n"),
    ("branches: the base's newest commit is tried and counted twice", " in mainline(top, f\"{fork}..{base}\", ends_with) if commit != at[base]]", " in mainline(top, f\"{fork}..{base}\", ends_with)]"),
    ("branches: a place put back is not told from work that is nowhere", "            return (\"partly\" if nth else \"no\"), \"\", nth or soon ", "            return \"no\", \"\", nth or soon "),
    ("branches: a commit of the base that holds less than the branch ends with makes the next one start over", "\"\", nth or soon ", "\"\", nth "),
    ("branches: the start that failed for one commit of the base is not tried second for the next", "dict.fromkeys([0, soon, *range(len(starts))])", "range(len(starts))"),
    ("unpushed: a tracked file git is told not to look at is not listed", "        unseen = unwatched(path)\n        if unseen:\n            lines.append", "        unseen = []\n        if unseen:\n            lines.append"),
    ("branches: a worktree's tracked file that git is told not to look at is no reason to keep", "                    unseen = unwatched(path)\n", "                    unseen = []\n"),
    ("unpushed and branches: a file marked skip-worktree is not looked for", "(tag == b\"S\" or tag.islower())", "tag.islower()"),
    ("unpushed and branches: a file marked assume-unchanged is not looked for", "(tag == b\"S\" or tag.islower())", "tag == b\"S\""),
    ("unpushed and branches: a marked file that is not in the checkout is listed", " and os.path.lexists(os.path.join(top, name)):", ":"),
    ("unpushed and branches: a marked symlink that points at nothing is taken for one that is not in the checkout", " and os.path.lexists(os.path.join(top, name)):", " and os.path.exists(os.path.join(top, name)):"),
    ("unpushed and branches: git's file monitor is believed about what was edited", "    return run([*GIT, \"-C\", repo, *args], env=git_env(), stdin=stdin)", "    return run([\"git\", \"-C\", repo, *args], env=git_env(), stdin=stdin)"),
    ("every command: a git command read as bytes asks the repository's file monitor", "subprocess.run([*GIT, *given, \"--literal-pathspecs\", \"-C\", repo, *args]", "subprocess.run([\"git\", *given, \"--literal-pathspecs\", \"-C\", repo, *args]"),
    ("branches: a merge asks the file monitor", "run([*GIT, \"-C\", made, \"merge-tree\",", "run([\"git\", \"-C\", made, \"merge-tree\","),
    ("branches: a nested repository's marked paths are counted as items only on this disk", "reasons.append(f\"{summed(only_here)} in the nested repository {sub}\")", "reasons.append(f\"{len(only_here)} item(s) only on this disk in the nested repository {sub}\")"),
    ("every command: git's advice is printed as the complaint of a command read as bytes", "failed in {repo}: {complaint_of(p.stderr.decode('utf-8', 'replace'))}\")", "failed in {repo}: {p.stderr.decode('utf-8', 'replace').strip()}\")"),
    ("unpushed: a checkout with marked paths is counted as an item only on this disk", "    marked = sum(1 for line in lines if line.startswith(\"unwatched\\t\"))\n", "    marked = 0\n"),
    ("processes: a word of a command line ends only at white space", "WORD_BREAK = re.compile(r\"\"\"[\\s\"'`<>|;&()=:,]+\"\"\")", "WORD_BREAK = re.compile(r\"\"\"\\s+\"\"\")"),
    ("processes: a backtick ends no word of a command line", "WORD_BREAK = re.compile(r\"\"\"[\\s\"'`<>|;&()=:,]+\"\"\")", "WORD_BREAK = re.compile(r\"\"\"[\\s\"'<>|;&()=:,]+\"\"\")"),
    ("branches: one path of several is named", "def shown(paths, limit=3):", "def shown(paths, limit=1):"),
    ("branches: a path is printed with whatever characters it holds", "re.sub(r\"[^\\x20-\\x7e]\", \"?\", path.decode(\"utf-8\", \"replace\"))", "path.decode(\"utf-8\", \"replace\")"),
    ("branches: a temporary repository that cannot be written in is a crash", "    except OSError as e:\n        raise Failed(f\"cannot write in {folder}: {e.strerror}\")\n", "    except ZeroDivisionError as e:\n        raise Failed(f\"cannot write in {folder}: {e.strerror}\")\n"),
    ("every command: a git that cannot say which variables name a repository is taken to have none", "        if code != 0 or not out.split():\n            raise Failed(f\"git rev-parse --local-env-vars failed", "        if False:\n            raise Failed(f\"git rev-parse --local-env-vars failed"),
    ("branches: a put-back place found in the base's newest commit is forgotten", "        partly = at[base] if answer == \"partly\" else None\n", "        partly = None\n"),
    ("branches: a put-back place found while scanning is forgotten", "                partly = partly or commit\n", "                pass\n"),
    ("branches: a merge git cannot make at the newest commit is scanned past", "        if answer == \"failed\":   # the newest commit is tried first, and a git too old for the merge fails here\n", "        if False:\n"),
    ("main: a failure prints no verdict line", '        print(f"VERDICT: error ({e})")\n', ""),
    ('every command: a signal that arrives while a temporary folder is being removed leaves the rest of the folder', '        except SystemExit:\n            shutil.rmtree(self.name, ignore_errors=True)\n            raise\n', '        except SystemExit:\n            raise\n'),
    ('marked: its temporary folder is one that a signal during its removal leaves half removed', '        holding = Scratch()\n    except OSError as e:\n        raise Failed(', '        holding = tempfile.TemporaryDirectory()\n    except OSError as e:\n        raise Failed('),
    ('branches: its temporary folder is one that a signal during its removal leaves half removed', '        holding = Scratch()\n    except OSError as e:\n        return None,', '        holding = tempfile.TemporaryDirectory()\n    except OSError as e:\n        return None,'),
    ('every command: a signal that arrives together with the one that ends the script is ignored, and Python complains of it', '        signal.signal(other, ending)\n', '        signal.signal(other, signal.SIG_IGN)\n'),
    ('marked: what git stores while it answers goes into the repository', '"GIT_INDEX_FILE": copy, "GIT_OBJECT_DIRECTORY": stored,\n               "GIT_ALTERNATE_OBJECT_DIRECTORIES": as_alternate(objects)}', '"GIT_INDEX_FILE": copy}'),
    ("marked and branches: the path of the repository's objects is never quoted, and git reads a colon or a line break in it as the end of a path", '    return \'"\' + path.replace("\\\\", "\\\\\\\\").replace(\'"\', \'\\\\"\') + \'"\' if ":" in path or "\\n" in path else path\n', '    return path\n'),
    ("marked: a double quote in the quoted path of the repository's objects is not escaped", 'path.replace("\\\\", "\\\\\\\\").replace(\'"\', \'\\\\"\')', 'path.replace("\\\\", "\\\\\\\\")'),
    ("marked: a backslash in the quoted path of the repository's objects is not escaped", 'path.replace("\\\\", "\\\\\\\\").replace(\'"\', \'\\\\"\')', 'path.replace(\'"\', \'\\\\"\')'),
    ('marked: no temporary folder for the copy of the index is a crash', '    except OSError as e:\n        raise Failed(f"no temporary folder for a copy of the index of {top}: {e.strerror}")\n', '    except OSError as e:\n        raise\n'),
    ('every command: a control character in a path is printed as it is', '    return re.sub(r"[\\x00-\\x1f\\x7f-\\x9f]", "?", text)\n', '    return text\n'),
    ('every command: a path that ends in a space loses the space', '    return out[:-1] if out.endswith("\\n") else out\n', '    return out.strip()\n'),
    ('every command: what a command prints is read as text, and a carriage return in a path becomes a line feed', '        p = subprocess.run(cmd, capture_output=True, env=env, input=None if stdin is None else os.fsencode(stdin))\n    except FileNotFoundError:\n        raise Failed(f"{cmd[0]} is not installed")\n    return p.returncode, os.fsdecode(p.stdout), complaint_of(os.fsdecode(p.stderr))\n', '        p = subprocess.run(cmd, capture_output=True, text=True, errors="surrogateescape", env=env, input=stdin)\n    except FileNotFoundError:\n        raise Failed(f"{cmd[0]} is not installed")\n    return p.returncode, p.stdout, complaint_of(p.stderr)\n'),
    ('every command: a byte that is not UTF-8 in what a command prints is read as a mark', '    return p.returncode, os.fsdecode(p.stdout), complaint_of(os.fsdecode(p.stderr))\n', '    return p.returncode, p.stdout.decode("utf-8", "replace"), complaint_of(p.stderr.decode("utf-8", "replace"))\n'),
    ("every command: a name that is no text ends the script with an error of Python's", '    sys.stdout.reconfigure(errors="replace")\n', ''),
    ('unpushed and branches: git is asked for its worktrees a line at a time, and a path is cut at a line break', 'git_try(repo, "worktree", "list", "--porcelain", "-z")', '(1, "", "")'),
    ('unpushed and branches: a git that has no -z for its worktrees is an error', '    return git(repo, "worktree", "list", "--porcelain").split("\\n") + [""]\n', '    raise Failed("this git lists its worktrees with no -z")\n'),
    ("unpushed: a ref's line is cut wherever Python's splitlines() ends a line", '    for line in git(top, "for-each-ref", f"--format={fields}").split("\\n"):', '    for line in git(top, "for-each-ref", f"--format={fields}").splitlines():'),
    ('unpushed: the checkout in a line is printed with whatever characters its path holds', '    return "\\t".join([kind, plain(where), *map(plain, rest.split("\\t"))])\n', '    return "\\t".join([kind, where, *map(plain, rest.split("\\t"))])\n'),
    ("branches: a kept branch's reasons are printed with whatever characters a path in them holds", '            print(f"keep\\t{plain(name)}\\t{plain(\'; \'.join(reasons))}")\n', '            print(f"keep\\t{plain(name)}\\t{\'; \'.join(reasons)}")\n'),
    ("branches: a removable branch's line is printed with whatever characters its worktree's path holds", '            print(f"removable\\t{plain(name)}\\t{plain(how + at + extra)}")\n', '            print(f"removable\\t{plain(name)}\\t{how + at + extra}")\n'),
    ('secrets: a file is printed with whatever characters its name holds', '                    found.append(f"secret-shaped\\t{plain(path)}\\t{\', \'.join(why)}")\n', '                    found.append(f"secret-shaped\\t{path}\\t{\', \'.join(why)}")\n'),
    ('marked: the checkout in a line is printed with whatever characters its path holds', '            print("\\t".join([word, plain(top), shown([name]), *([more] if more else [])]))\n', '            print("\\t".join([word, top, shown([name]), *([more] if more else [])]))\n'),
    ('every command: an empty argument is answered for the folder the script runs in', '        if "" in argv[2:]:\n', '        if "" in argv[:0]:\n'),
    ('marked: a file outside the cone of a sparse checkout, in a sparse index, has no entry of its own to write again', '"core.splitIndex=false", "index.sparse=false", AS_NAMED))', '"core.splitIndex=false", AS_NAMED))'),
    ('marked: a name the index holds decomposed is composed before its entry is written (seen on macOS only)', '"index.sparse=false", AS_NAMED))', '"index.sparse=false"))'),
    ('marked: a name the index holds decomposed is composed before its status is asked (seen on macOS only)', '"--", name, env=env, settings=(AS_NAMED,))', '"--", name, env=env)'),
    ('every command: a checkout whose name ends in a line break is answered for by the one beside it without the line break', '    return out[:-1] if out.endswith("\\n") else out\n', '    return out.rstrip("\\n")\n'),
    ('every command: only marked and branches turn a signal into an exit', '    for signum in STOPS:\n        if signal.getsignal(signum)', '    for signum in (STOPS if argv[1] in ("marked", "branches") else ()):\n        if signal.getsignal(signum)'),
    ('processes: a working directory is shown as lsof printed it, with nothing read back (seen only where lsof is asked)', '            dirs[pid] = (lsof_name(line[1:]), line[1:])\n', '            dirs[pid] = (line[1:], line[1:])\n'),
    ('processes: a byte that lsof printed as two hexadecimal digits is not read back', 'else bytes([int(m.group(2), 16)])', 'else m.group(0)'),
    ('processes: a backslash or a line break that lsof printed with a letter is not read back', 'return LSOF_LETTERS[m.group(1)] if m.group(1) else', 'return m.group(0) if m.group(1) else'),
    ("processes: what lsof prints is cut wherever Python's splitlines() ends a line (seen only where lsof is asked)", '    for line in out.split("\\n"):   # an lsof that prints a name as it is may print a character that str.splitlines() breaks a line at\n', '    for line in out.splitlines():\n'),
    ('processes: a working directory is printed with whatever characters it holds', "{plain(cwd) or '?'}", "{cwd or '?'}"),
    ("processes: what ps prints is cut wherever Python's splitlines() ends a line", '    for line in out.split("\\n"):   # str.splitlines() would also break a command line at a form feed\n', '    for line in out.splitlines():\n'),
    ("unpushed: what git status prints is cut wherever Python's splitlines() ends a line", '    return [l for l in out.split("\\n") if l]\n', '    return [l for l in out.splitlines() if l]\n'),
    ("unpushed: the list of stashes is cut wherever Python's splitlines() ends a line", 'git(top, "stash", "list").split("\\n") if l]', 'git(top, "stash", "list").splitlines() if l]'),
    ("ledger: a file is cut into lines wherever Python's splitlines() ends one", 'lines = f.read().split("\\n")', 'lines = f.read().splitlines()'),
    ("branches: a line break in the path of the repository's objects is not quoted, and the file that names it holds two lines", 'if ":" in path or "\\n" in path else path', 'if ":" in path else path'),
    ("marked: a colon in the path of the repository's objects is not quoted, and git reads two paths", 'if ":" in path or "\\n" in path else path', 'if "\\n" in path else path'),
    ("branches: the path of the repository's objects is written as it is to the file git reads it from", 'f.write(os.fsencode(as_alternate(objects)) + b"\\n")', 'f.write(os.fsencode(objects) + b"\\n")'),
    ('every command: a control character of U+0080 to U+009F in a path or a name is printed as it is', '    return re.sub(r"[\\x00-\\x1f\\x7f-\\x9f]", "?", text)\n', '    return re.sub(r"[\\x00-\\x1f\\x7f]", "?", text)\n'),
    ("unpushed: a ref's name in a line is printed with whatever characters it holds", '    return "\\t".join([kind, plain(where), *map(plain, rest.split("\\t"))])\n', '    return "\\t".join([kind, plain(where), rest])\n'),
    ('branches: the name of the branch a rebase or a bisect is on loses what strip() takes off its end', '                    head = one_line(os.fsdecode(f.read()))\n', '                    head = os.fsdecode(f.read()).strip()\n'),
    ('branches: the name of the branch a rebase or a bisect is on is read as text of the locale (seen on macOS only)', '                with open(marker, "rb") as f:\n                    head = one_line(os.fsdecode(f.read()))\n', '                with open(marker) as f:\n                    head = one_line(f.read())\n'),
    ('unpushed: the git folder and the common git folder are asked for in one command, and a line break in either path reads as the end of one', '    said = [git_try(folder, "rev-parse", which) for which in ("--git-dir", "--git-common-dir")]\n    dirs = [os.path.realpath(os.path.join(folder, one_line(out))) for _, out, _ in said]\n    return all(code == 0 for code, _, _ in said) and dirs[0] == dirs[1]\n', '    code, out, _ = git_try(folder, "rev-parse", "--git-dir", "--git-common-dir")\n    dirs = [os.path.realpath(os.path.join(folder, d)) for d in one_line(out).split("\\n")]\n    return code == 0 and len(dirs) == 2 and dirs[0] == dirs[1]\n'),
    ('ledger: a carriage return that stands alone is read as the end of a line', 'errors="replace", newline="\\n") as f:', 'errors="replace") as f:'),
    ("ledger: a file's name is printed with whatever characters it holds", 'print(f"{plain(path)}:{number}\\t{printable(line.strip())}")', 'print(f"{path}:{number}\\t{printable(line.strip())}")'),
    ('processes: a name from lsof is taken for exact, and a control character that lsof printed as a caret and a letter matches no folder (seen only where lsof is asked)', '(lsof_name(line[1:]), line[1:])', '(lsof_name(line[1:]), None)'),
    ('processes: a name the system gave exactly is compared as lsof prints one too, and a folder named with a caret and a letter is taken for one named with a control character', '    if printed is None:\n        return under(os.path.realpath(cwd), roots)\n', '    if printed is None:\n        return under(os.path.realpath(cwd), roots) or under(as_lsof(cwd), [as_lsof(root) for root in roots])\n'),
    ('processes: what lsof printed is compared with the folders as they are named, and not as lsof prints a name', 'under(printed, [as_lsof(root) for root in roots])', 'under(printed, roots)'),
    ("processes: a control character in a folder's name is not spelled as lsof prints one, a caret and a letter", '        if byte < 0x20:\n            return "^" + chr(byte | 0x40)\n', '        if byte < 0x20:\n            return chr(byte)\n'),
    ("processes: the delete character in a folder's name is spelled as itself, where lsof prints a backslash, an x, and two digits", 'return chr(byte) if byte < 0x7f else', 'return chr(byte) if byte < 0x80 else'),
    ('processes: a folder is looked for only under the name it was given, and not under the one the filesystem holds (seen on macOS only)', '        stored = as_stored(real)\n', '        stored = real\n'),
    ("processes: lsof is asked in the caller's locale, where what it prints for a letter with an accent is not what the folders are spelled with (seen only where lsof is asked)", '[os.getpid(), *pids]))], env={**os.environ, "LC_ALL": "C"})', '[os.getpid(), *pids]))], env=dict(os.environ))'),
    ('processes: what lsof printed is compared only as lsof 4.91 prints a name, and under an lsof that prints another way no folder with an accent in its name is found', '    if under(printed if "^\\\\" in printed else cwd, roots):\n        return True\n', ''),
    ("processes: a tab or a line break in a folder's name is spelled as a caret and a letter, where lsof prints a backslash and a letter", '        if byte in LSOF_FORMS:\n            return LSOF_FORMS[byte]\n', '        if byte == 0x5c:\n            return LSOF_FORMS[byte]\n'),
    ("processes: a backslash in a folder's name is spelled once, where lsof doubles it", 'for letter, byte in LSOF_LETTERS.items()}', 'for letter, byte in LSOF_LETTERS.items() if byte != b"\\\\"}'),
    ("processes: the byte 0xff in a folder's name is spelled as a caret and a question mark, where lsof prints a backslash, an x, and two digits", '        return chr(byte) if byte < 0x7f else f"\\\\x{byte:02x}"\n', '        if byte == 0xff:\n            return "^?"\n        return chr(byte) if byte < 0x7f else f"\\\\x{byte:02x}"\n'),
    ("processes: a byte that is not ASCII in a folder's name is spelled as itself, where lsof in the C locale prints a backslash, an x, and two digits", 'else f"\\\\x{byte:02x}"', 'else chr(byte)'),
    ('marked and branches: a signal is not held back while the temporary folder is made, and one that arrives just after the system made it leaves it behind', 'held = signal.pthread_sigmask(signal.SIG_BLOCK, STOPS)', 'held = signal.pthread_sigmask(signal.SIG_BLOCK, ())'),
    ('processes: a backslash, an x, and two digits below 7f that lsof printed are read back as a byte, though lsof prints no such byte that way: the digits follow a caret that stands for U+001C', 'x(7[fF]|[89a-fA-F][0-9a-fA-F])', 'x([0-9a-fA-F]{2})'),
    ('ledger: what follows a carriage return on a line is not read by itself, and a ticked box before it hides an open item', 'for line in whole.split("\\r"):', 'for line in [whole]:'),
    ('every command: an error message turns every character Python takes for white space into a space, a control character and a no-break space among them', '        return plain(re.sub(r"[ \\t\\r\\n]+", " ", super().__str__()).strip(" "))\n', '        return plain(" ".join(super().__str__().split()))\n'),
    ('processes: the name the filesystem holds is asked only of a folder that can be opened for search, and one that may be listed and not entered is not found in another case (seen on macOS only)', 'for how in (getattr(os, "O_SEARCH", os.O_RDONLY), os.O_RDONLY):', 'for how in (getattr(os, "O_SEARCH", os.O_RDONLY),):'),
    ('processes: the name the filesystem holds is asked only of a folder that can be opened for reading, and one that may be entered and not listed is not found in another case (seen on macOS only)', 'for how in (getattr(os, "O_SEARCH", os.O_RDONLY), os.O_RDONLY):', 'for how in (os.O_RDONLY,):'),
    ("processes: a folder that cannot be opened ends the script on an error of Python's (seen on macOS only)", '        except OSError:\n            continue\n        return os.fsdecode(stored) or path\n', '        except ValueError:\n            continue\n        return os.fsdecode(stored) or path\n'),
    ('processes: a command line is not searched for the folder under the name the filesystem holds (seen on macOS only)', 'spellings.update({os.path.abspath(d), real, stored})', 'spellings.update({os.path.abspath(d), real})'),
    ('marked and branches: once the temporary folder is made, HUP, INT, and TERM are all let through, also one the caller had blocked', 'signal.pthread_sigmask(signal.SIG_SETMASK, held)', 'signal.pthread_sigmask(signal.SIG_UNBLOCK, STOPS)'),
    ('processes: a name read back from a caret before a backslash is compared with the folders, and a process in a folder named with U+001C and a backslash is listed for one named with a caret and two backslashes', 'under(printed if "^\\\\" in printed else cwd, roots)', 'under(cwd, roots)'),
    ("every command: git's complaint is cut into lines wherever Python's splitlines() ends one, and a path it names loses the character", 'for line in stderr.split("\\n") if', 'for line in stderr.splitlines() if'),
    ("every command: git's complaint is trimmed of whatever Python's strip() takes off, and a path at its end loses the character", 'if not line.startswith("hint:")).strip(" \\t\\r\\n")', 'if not line.startswith("hint:")).strip()'),
    ("branches: git's complaint about a merge is cut at whatever Python's splitlines() takes for the end of a line", '    return False, err.split("\\n")[0] or f"git merge-tree exited {code}"\n', '    return False, (err.splitlines() or [f"git merge-tree exited {code}"])[0]\n'),
    ("processes: what lsof complained of is cut at whatever Python's splitlines() takes for the end of a line (seen only where lsof is asked)", 'said = (err or out).split("\\n")[0] or "it printed nothing"', 'said = ((err or out).splitlines() or ["it printed nothing"])[0]'),
    ('branches: refs/heads/ is cut off the name a bisect notes too, and a branch that is itself named refs/heads/x is not kept for its bisect', 'if what == "rebase" and head.startswith("refs/heads/")', 'if head.startswith("refs/heads/")'),
    ("processes: where Python cannot ask the filesystem for a folder's stored name, it is asked all the same, and the script ends on an error of Python's", '    if not hasattr(fcntl, "F_GETPATH"):\n        return path\n', '    if not hasattr(fcntl, "fcntl"):\n        return path\n'),
    ('processes: given the root folder, a process in a folder below it is not found by its working directory', 'path.startswith(r.rstrip(os.sep) + os.sep)', 'path.startswith(r + os.sep)'),
    ('boxes: a carriage return that stands alone ends no line, and a ticked box hides the open ones after it', 're.split(r"\\r\\n|\\r|\\n", body)', 're.split(r"\\r?\\n", body)'),
    ('processes: a name lsof printed with a caret before a backslash is not compared with the folders as it is, and under an lsof that prints a name as it is a process in such a folder is not found', '    if under(printed if "^\\\\" in printed else cwd, roots):\n', '    if "^\\\\" not in printed and under(cwd, roots):\n'),
    ('every command: git is asked for its words in the language the caller reads, and the advice of a git with translations is taken for its complaint', '"LANGUAGE": "en"', '"LANGUAGE": os.environ.get("LANGUAGE", "")'),
    ('processes: a name from lsof is resolved before it is compared, and a process is listed for the folder that a link named as lsof printed its own folder points at (seen only where lsof is asked)', 'else cwd, roots):', 'else os.path.realpath(cwd), roots):'),
    ('ledger: a control character in a line is printed as it is', 'print(f"{plain(path)}:{number}\\t{printable(line.strip())}")', 'print(f"{plain(path)}:{number}\\t{line.strip()}")'),
    ("boxes: a control character in a box's text is printed as it is", '\\t{printable(text)}")', '\\t{text}")'),
    ("ledger and boxes: a tab in a line or in a box's text is printed as `?`", 'return "\\t".join(plain(part) for part in text.split("\\t"))', 'return plain(text)'),
    ('ledger: a byte-order mark at the start of a line is read as part of the line, and hides a box that starts it', 'whole.split("\\r"):\n                line = line.lstrip(BOM)\n', 'whole.split("\\r"):\n'),
    ('ledger: a file that holds NUL bytes is read, and one saved as UTF-16 passes as a file with nothing open', '        if any("\\x00" in line for line in lines):\n            raise Failed(f"cannot read {path} as text: it holds a NUL byte, and may be saved as UTF-16")\n', ''),
    ('branches: a git that fails at a merge and says nothing leaves the reason empty', 'err.split("\\n")[0] or f"git merge-tree exited {code}"', 'err.split("\\n")[0]'),
    ('processes: an lsof that fails and says nothing leaves the error without a reason (seen only where lsof is asked)', '.split("\\n")[0] or "it printed nothing"', '.split("\\n")[0]'),
    ('marked and branches: a signal that waited while the temporary folder was made leaves the folder for Python to remove as it ends, with a warning where warnings are shown', '                if hasattr(self, "name"):\n                    self.cleanup()\n', ''),
    ("marked and branches: a signal that waited while a temporary folder could not be made ends in an error of Python's", '                if hasattr(self, "name"):\n                    self.cleanup()\n', '                self.cleanup()\n'),
    ('boxes: a byte-order mark at the start of a line is read as part of the line, and hides a box that starts it', 'UNTICKED.match(line.lstrip(BOM))', 'UNTICKED.match(line)'),
    ('boxes: the byte-order mark at the start of the description is read as text, and the fence behind it, which GitHub opens, hides nothing', '        if number == 0 and line.startswith(BOM):\n            line = line[1:]\n', ''),
    ('boxes: a byte-order mark is dropped from the start of every line, and a fence behind one opens where GitHub opens none and hides the box after it', 'if number == 0 and line.startswith(BOM):', 'if line.startswith(BOM):'),
    ('boxes: a comment is not closed by a line that starts with a byte-order mark, and hides the box after it', '            comment = "-->" not in line\n', '            comment = "-->" not in line or line.startswith(BOM)\n'),
    ('every command: the first git command, which asks git for the names of its own variables, is asked in the language the caller reads', ',\n                                  "LANGUAGE": GIT_ENV["LANGUAGE"]})', '})'),
    ('processes: a control character in a command line is printed as it is', '\\t{printable(command[:200])}', '\\t{command[:200]}'),
]


LIVE = set()   # the process groups of the tests that are running now
LIVE_LOCK = threading.Lock()
STOPPING = False   # the run is ending. A plain variable: the handler that sets it may interrupt the main thread anywhere, and takes no lock
STARTING = False   # the main thread is between making a test's folder and noting its process group
NAMED = set()   # the folders of the tests that a printed line names: they stay to be read
MADE = set()    # every folder that run_test made: the end of a run removes these, and nothing else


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
    # it, or between the making of a test's folder and the note of it, which would leave a
    # folder that the end of the run does not know: run_test() unwinds as soon as the test is
    # noted.
    global STOPPING
    if not STOPPING:
        STOPPING = True
        if not STARTING:
            raise Interrupted()


def say(line):
    """Prints a line of the run's end, and returns whether it went out. The reader of stdout may have gone by then,
    and a run ends as it would have all the same: what stops the tests and removes the folders does not wait on
    a line."""
    try:
        print(line, flush=True)
        return True
    except (OSError, ValueError):   # a pipe with no reader, or a stdout that is closed
        return False


def unlock(folder):
    """Open again what a stopped test had locked: its own trap does not run on SIGKILL. A link that stands where
    the folder was is not followed: what it points at is not this run's."""
    if os.path.islink(folder):
        return
    for at, dirs, files in os.walk(folder):   # top-down, so a folder is opened before it is walked into
        for name in dirs + files:
            path = os.path.join(at, name)
            try:
                if os.path.islink(path):
                    continue   # what it points at may be outside the folder, and is not this run's
                if os.path.isdir(path):
                    if not os.access(path, os.R_OK | os.W_OK | os.X_OK):   # one that cannot be written in cannot be emptied
                        os.chmod(path, 0o700)
                elif os.stat(path).st_nlink == 1 and not os.access(path, os.R_OK):
                    os.chmod(path, 0o600)   # a file with a second name may have it outside the folder
            except OSError:
                pass   # it went away while a test was stopping, or is not this user's to change


def stop_all():
    with LIVE_LOCK:   # a test starts under this lock and only while the run is not ending
        for pgid in LIVE:
            stop_group(pgid)


def discard(d):
    """Removes the folder of a test that has ended and that no printed line names, having opened what the test
    had locked. shutil.rmtree follows no link, so nothing outside the folder is removed, and a link that stands
    where the folder was is left as it is."""
    if os.path.islink(d) or not os.path.isdir(d):
        return
    unlock(d)
    shutil.rmtree(d, ignore_errors=True)


def finish(scratch):
    """Ends a run: removes every folder that run_test made and that no printed line names, and the scratch folder
    itself when nothing is left in it. Nothing else is removed: what a test put in the scratch folder is not this
    run's, whatever its name. Where something is left, a line says where and counts it, and it is printed before
    the verdict. A test's folder is made under the same lock, so none appears while these are removed. A test that
    was stopped a moment ago may still write a file as its folder is emptied, so what is left is tried again."""
    with LIVE_LOCK:
        for _ in range(10):
            try:
                names = os.listdir(scratch)
            except OSError:
                return   # it is gone already, or was never made
            mine = [os.path.join(scratch, name) for name in names if os.path.join(scratch, name) in MADE - NAMED]
            for d in mine:
                discard(d)
            try:
                os.rmdir(scratch)
                return
            except OSError:
                if not any(os.path.lexists(d) for d in mine):
                    break
                time.sleep(0.2)
        left = [d for d in (os.path.join(scratch, name) for name in names) if os.path.lexists(d)]
        stuck = sum(d in MADE - NAMED for d in left)
        other = sum(d not in MADE for d in left)
        counts = [f"{len(left) - stuck - other} folder(s) named in this output"]
        counts += [f"{stuck} that could not be removed"] if stuck else []
        counts += [f"{other} that this run did not make"] if other else []
        say(f"kept\t{scratch}\t{', '.join(counts[:-1])}{', and ' if counts[:-1] else ''}{counts[-1]}")


def ended(scratch, why):
    """Ends a run that an interrupt or an error of Python's cut short, with STOPPING set: stops every test, removes
    the folders that no printed line names, and exits 3 with the reason as the verdict. The exit is 3 whether or
    not the verdict could be printed."""
    stop_all()
    unlock(scratch)
    finish(scratch)
    say(f"VERDICT: error ({why})")
    os._exit(3)   # worker threads may still be reading from the tests that were just stopped


def run_test(script, test, beside, scratch):
    """(exit code or None if it hung, FAIL lines, the folder it ran in) for one copy of the script.
    beside is ((path, text), ...) for what else the test reads: every run gets the text that
    was read when this script started, whatever the file holds by now."""
    # The signals are not blocked for this: a test started with them blocked would inherit
    # that, and could not stop its own processes.
    global STARTING
    in_main = threading.current_thread() is threading.main_thread()   # where a signal's handler runs
    with LIVE_LOCK:
        if STOPPING:
            raise Interrupted()
        # From here to the note of the test's process group a signal does not unwind: between the making of the
        # folder and its note in MADE it would leave a folder that the end of the run takes for someone else's.
        STARTING = in_main
        try:
            # The folder is made under the lock: the end of a run removes folders under it, and must not miss one.
            d = tempfile.mkdtemp(prefix="mut.", dir=scratch)
            MADE.add(d)
            for rel, text in ((SCRIPT, script), (TEST, test), *beside):
                os.makedirs(os.path.dirname(os.path.join(d, rel)), exist_ok=True)
                with open(os.path.join(d, rel), "w") as f:
                    f.write(text)
            # A temp folder for this test alone: several tests run at a time, each is stopped by its process group
            # and unlocked by its folder, and what one leaves there goes when its folder is removed.
            os.mkdir(os.path.join(d, "tmp"))
            proc = subprocess.Popen(["bash", os.path.join(d, TEST)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                    stdin=subprocess.DEVNULL, text=True, start_new_session=True,
                                    env={**os.environ, "TMPDIR": os.path.join(d, "tmp")})
            LIVE.add(proc.pid)
        finally:
            STARTING = False
    try:
        if STOPPING:
            raise Interrupted()
        out, _ = proc.communicate(timeout=TIMEOUT)
        code = proc.returncode
    except subprocess.TimeoutExpired:
        out, code = "", None
    finally:
        stop_group(proc.pid)
        if not os.path.islink(d):   # a test may have put a link where its folder was, and what that holds is not this run's
            unlock(os.path.join(d, "tmp"))
    if code is None:
        proc.communicate()
    with LIVE_LOCK:
        LIVE.discard(proc.pid)
    return code, [l for l in out.splitlines() if l.startswith("FAIL")], d


def stopped_by(code, fails):
    """The signal that stopped a test, or None. A test that a signal stopped has a negative exit
    code. One whose last command a signal stopped exits with 128 plus the signal's number, as
    a shell reports it, and has printed no FAIL line for that. A signal that stopped a command
    in the middle of a test leaves no such trace, and is not seen."""
    if code is not None and code < 0:
        return -code
    return code - 128 if code is not None and not fails and code - 128 in SIGNALS else None


def try_one(label, old, new, script, test, beside, scratch):
    """(the state, the label, what the line says of it, and the test's folder where the line names it) for one
    mutation. A folder that the line does not name is removed here. One that it names is kept by whoever prints
    the line: a result that an interrupt leaves unprinted names nothing."""
    if script.count(old) != 1:
        return "STALE", label, f"its text occurs {script.count(old)} time(s) in {SCRIPT}", None
    code, fails, d = run_test(script.replace(old, new), test, beside, scratch)
    if code is None:
        discard(d)
        return "HUNG", label, f"the test did not finish in {TIMEOUT}s", None
    if code == 0:
        return "MISSED", label, d, d
    if stopped_by(code, fails):
        return "KILLED", label, f"signal {stopped_by(code, fails)} stopped the test, in {d}", d
    discard(d)
    return "CAUGHT", label, fails[0][:120] if fails else f"the test exited {code}", None


def main(argv):
    global TIMEOUT, SCRIPT, TEST, BESIDE, STOPPING
    jobs, only, args, mutations = 4, [], argv[1:], MUTATIONS
    while args:
        if args[0] == "--fuzz":
            (SCRIPT, TEST, BESIDE), mutations, args = FUZZ, FUZZ_MUTATIONS, args[1:]
        elif args[0] == "--jobs" and len(args) > 1 and args[1].isdigit() and int(args[1]) > 0:
            jobs, args = int(args[1]), args[2:]
        elif args[0] == "--timeout" and len(args) > 1 and args[1].isdigit() and int(args[1]) > 0:
            TIMEOUT, args = int(args[1]), args[2:]
        elif args[0] == "--only" and len(args) > 1:
            only, args = only + [args[1]], args[2:]
        else:
            sys.stderr.write(__doc__.split("\n\n", 1)[1])
            print("VERDICT: error (usage)")
            return 3
    chosen = [m for m in mutations if not only or any(text in m[0] for text in only)]
    if not chosen:
        print(f"VERDICT: error (no mutation's label contains any of {only!r})")
        return 3
    script = open(os.path.join(ROOT, SCRIPT)).read()
    test = open(os.path.join(ROOT, TEST)).read()
    beside = tuple((rel, open(os.path.join(ROOT, rel)).read()) for rel in BESIDE)
    scratch = tempfile.mkdtemp(prefix="mutate-close-check.")
    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGINT, interrupted)
    if signal.getsignal(signal.SIGHUP) is not signal.SIG_IGN:   # under nohup it stays ignored, and the run goes on
        signal.signal(signal.SIGHUP, interrupted)
    try:
        code, verdict = mutate(chosen, script, test, beside, scratch, jobs)
        STOPPING = True   # the run has its verdict: a signal from here on finds nothing to stop, and the verdict stands
        finish(scratch)
    except Interrupted:
        ended(scratch, "interrupted")
    except BaseException as e:   # an error of Python's: the run ends all the same, and leaves no folder of its own that no line names
        STOPPING = True   # first, so that a signal from here on does not unwind what ends the run
        stop_all()        # before a word is printed: the error may be that the reader has gone, and a traceback that cannot be printed must leave no test running
        try:
            traceback.print_exc()
            sys.stderr.flush()
        except (OSError, ValueError):
            pass
        ended(scratch, f"{type(e).__name__}: {' '.join(str(e).split())}")
    if not say(verdict):   # the reader has gone
        if code == 3:      # the test fails on the unchanged script: the verdict alone names its folder, and unprinted it names none
            NAMED.clear()
            finish(scratch)
        os._exit(3)   # Python would try the line again as it ends, and exit with a code of its own
    return code


def mutate(chosen, script, test, beside, scratch, jobs):
    """(the exit code, the verdict) of a run, which prints a line for each mutation and leaves the verdict to its
    caller: what the run's end says of the folders it keeps comes before it."""
    code, fails, d = run_test(script, test, beside, scratch)
    if code != 0:
        NAMED.add(d)   # the verdict alone names it, and is printed last: main() removes it where the verdict cannot be printed
        why = ("did not finish" if code is None else f"was stopped by signal {stopped_by(code, fails)}" if stopped_by(code, fails)
               else f"exited {code}" + (f": {fails[0][:120]}" if fails else ""))
        return 3, f"VERDICT: error (the test fails on the unchanged script, in {d}: it {why})"
    discard(d)
    counts = {"CAUGHT": 0, "MISSED": 0, "HUNG": 0, "STALE": 0, "KILLED": 0}
    # No `with`: leaving one on an interrupt would wait for every running test to finish.
    pool = concurrent.futures.ThreadPoolExecutor(max_workers=jobs)
    for state, label, detail, named in pool.map(lambda m: try_one(*m, script, test, beside, scratch), chosen):
        counts[state] += 1
        print(f"{state}\t{label}\t{detail}", flush=True)
        if named:   # after its line: a folder whose line could not be printed is named nowhere, and goes with the rest
            NAMED.add(named)
    pool.shutdown()
    if counts["MISSED"] or counts["HUNG"] or counts["STALE"] or counts["KILLED"]:
        return 1, f"VERDICT: {counts['MISSED']} missed, {counts['HUNG']} hung, {counts['STALE']} stale, {counts['KILLED']} stopped by a signal"
    return 0, f"VERDICT: all {counts['CAUGHT']} mutations caught"


if __name__ == "__main__":
    sys.exit(main(sys.argv))
