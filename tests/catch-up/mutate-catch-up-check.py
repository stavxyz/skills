#!/usr/bin/env python3
"""mutate-catch-up-check.py WORKTREE OUT [--run JOBS [--suite-seconds N]]: write one tree under OUT for each mutation
below, each a copy of the files the suite reads with one change to catch-up-check.py. Each change is one a review
found the suite did not notice, or the undoing of one fix, as it applies to the script now. Every tree's
tests/catch-up/test-catch-up-check.sh must fail.

With --run, a tree with no change is written as well, each tree's suite is run, JOBS of them at a time, and a line is
printed for each: CAUGHT (with the suite's last line), MISSED (the suite passed), BROKEN (the suite did not end on its
line of counts, or its exit did not agree with that line, so nothing can be read from it), or HUNG (no answer in N
seconds, 1800 unless given: the suite takes four minutes alone; it is stopped with what it started). The exit is 0
only when the unchanged tree passes and every other one is CAUGHT. A suite's output is kept as suite.out in its tree,
and its scratch repositories under tmp/ there.

OUT must not hold a tree of the same name yet: nothing is overwritten, and nothing outside OUT is written. Exit 2 for
that, for a mutation that no longer applies to the script, and for arguments that are wrong: nothing is written then.

Usage: python3 tests/catch-up/mutate-catch-up-check.py WORKTREE OUT [--run JOBS [--suite-seconds N]]
"""
import argparse, concurrent.futures, os, re, shutil, signal, subprocess, sys

UNCHANGED = "0-unchanged"
MUTATIONS = {
    # What an earlier review found the suite did not notice
    "1-search-drops-earlier-pages": (
        '''            return merged, [f"the pull requests merged into {slug} since {show(since)} could not be read past the first {len(merged)} ({plain(str(e))})"]''',
        '''            return [], [f"the pull requests merged into {slug} since {show(since)} could not be read past the first {len(merged)} ({plain(str(e))})"]'''),
    "2-unsure-before-found": (
        '''    if found:
        print("VERDICT: " + "; ".join(found))
        return 1
    if unsure:
        raise Failed("nothing was found to have moved, and " + "; and ".join(unsure))
''',
        '''    if unsure:
        raise Failed("nothing was found to have moved, and " + "; and ".join(unsure))
    if found:
        print("VERDICT: " + "; ".join(found))
        return 1
'''),
    "3-top-compared-as-text": (
        '''                if os.path.samefile("/".join(parts[:n]) or "/", top.strip()):''',
        '''                if ("/".join(parts[:n]) or "/") == top.strip():'''),
    "4-path-not-quoted": (
        '''    address = f"repos/{slug}/contents/{urllib.parse.quote(path)}" + (f"?ref={urllib.parse.quote(ref, safe='')}" if ref else "")''',
        '''    address = f"repos/{slug}/contents/{path}" + (f"?ref={urllib.parse.quote(ref, safe='')}" if ref else "")'''),
    "5-non-entry-in-diff-comments-not-counted": (
        '''        if not isinstance(comment, dict):
            odd += 1
            continue''',
        '''        if not isinstance(comment, dict):
            continue'''),
    "6-absent-checks-the-base-only": (
        '''not any(holds(repo, commit, path) for commit in (start, base_sha))]''',
        '''not holds(repo, base_sha, path)]'''),
    # Where a push goes
    "7-no-remote-when-no-setting-names-one": (
        '''    goes = named or (remotes[0] if len(remotes) == 1 else "origin")''',
        '''    goes = named'''),
    "8-origin-though-another-is-the-one-remote": (
        '''    goes = named or (remotes[0] if len(remotes) == 1 else "origin")''',
        '''    goes = named or "origin"'''),
    "9-renamed-ref-not-asked": (
        '''            copy = f"{goes}/{renamed[len('refs/heads/'):]}"''',
        '''            copy = f"{goes}/{branch}"'''),
    "10-renamed-copy-never-known": (
        '''            (found if commit_of(repo, f"refs/remotes/{copy}") else also).append(copy)''',
        '''            also.append(copy)'''),
    "11-upstream-with-no-record-not-known": (
        '''            known.append(name)''',
        '''            pass'''),
    "12-first-ref-to-merge-from-only": (
        '''    for ref in dict.fromkeys(settings(repo, f"branch.{branch}.merge")):''',
        '''    for ref in settings(repo, f"branch.{branch}.merge")[:1]:'''),
    "13-push-address-not-rewritten": (
        '''        apart.append((pushed_at(repo, to), f"refs/heads/{branch}",''',
        '''        apart.append((to, f"refs/heads/{branch}",'''),
    "14-shortest-rewrite-wins": (
        '''        if value and address.startswith(value) and len(value) > len(start):''',
        '''        if value and address.startswith(value) and (not start or len(value) < len(start)):'''),
    # A remote pushed to at another address than it is fetched from
    "15-push-addresses-skipped-when-the-fetch-found-the-branch": (
        '''        addresses, read, failed = pushes_elsewhere(repo, remote), 0, 0''',
        '''        addresses, read, failed = ([] if fetched else pushes_elsewhere(repo, remote)), 0, 0'''),
    "16-first-push-address-only": (
        '''        addresses, read, failed = pushes_elsewhere(repo, remote), 0, 0''',
        '''        addresses, read, failed = pushes_elsewhere(repo, remote)[:1], 0, 0'''),
    "17-gone-though-an-address-could-not-be-read": (
        '''        if ref in known and not fetched and not read and not failed:''',
        '''        if ref in known and not fetched and not read:'''),
    "18-gone-though-an-address-holds-it": (
        '''        if ref in known and not fetched and not read and not failed:''',
        '''        if ref in known and not fetched and not failed:'''),
    # Fetches that fail
    "19-no-fetch-alone-after-a-joint-fetch-fails": (
        '''            if len(branches) == 1 or isinstance(e, TimedOut):''',
        '''            if len(branches) >= 1 or isinstance(e, TimedOut):'''),
    "20-timed-out-fetch-made-again-alone": (
        '''            if len(branches) == 1 or isinstance(e, TimedOut):''',
        '''            if len(branches) == 1:'''),
    "21-lost-lock-not-tried-again": (
        '''    missing, left, again = [], list(branches), True''',
        '''    missing, left, again = [], list(branches), False'''),
    "22-lost-lock-tried-without-end": (
        '''            again = False
            continue''',
        '''            continue'''),
    # --since
    "23-since-first-mark-only": (
        '''    for mark in re.finditer(r"[~^:]|@\\{", since):''',
        '''    for mark in list(re.finditer(r"[~^:]|@\\{", since))[:1]:'''),
    # The run's own refs
    "24-process-number-too-large-not-caught": (
        '''        except (ProcessLookupError, OverflowError):''',
        '''        except ProcessLookupError:'''),
    "25-sweep-not-run-by-base": (
        '''    repository(repo)
    sweep(repo)
''',
        '''    repository(repo)
'''),
    "26-ref-of-the-folders-own-name-swept": (
        '''"--format=%(refname)", f"{OWN_REFS}/")''',
        '''"--format=%(refname)", OWN_REFS)'''),
    "27-ref-in-the-way-not-named": (
        '''        if sha is None and git(repo, "show-ref", "--verify", "--quiet", OWN_REFS)[0] == 0:''',
        '''        if sha is None and git(repo, "show-ref", "--verify", "--quiet", OWN_REFS)[0] == 2:'''),
    # Links among the instruction files
    "28-place-a-link-leads-to-not-compared": (
        '''                    places.append(spec(place))''',
        '''                    pass'''),
    "29-link-to-a-link-not-followed": (
        '''        paths += new
    return tuple(paths), leads, outside''',
        '''        paths += new
        new = []
    return tuple(paths), leads, outside'''),
    "30-absolute-link-read-as-inside": (
        '''if text and not text.startswith("/") else ".."''',
        '''if text and not text.startswith("/") else text'''),
    "31-link-read-from-the-top": (
        '''posixpath.normpath(posixpath.join(posixpath.dirname(link), text))''',
        '''posixpath.normpath(text)'''),
    "32-links-of-the-base-only": (
        '''        for commit in commits:
            for link, text in links_in(repo, commit, new):''',
        '''        for commit in commits[1:]:
            for link, text in links_in(repo, commit, new):'''),
    "33-links-of-the-start-only": (
        '''        for commit in commits:
            for link, text in links_in(repo, commit, new):''',
        '''        for commit in commits[:1]:
            for link, text in links_in(repo, commit, new):'''),
    "34-every-followed-link-listed": (
        '''    for link, place in leads[:SHOWN]:''',
        '''    for link, place in leads:'''),
    "35-every-outside-link-listed": (
        '''    for link, text in outside[:SHOWN]:''',
        '''    for link, text in outside:'''),
    # Arguments
    "36-dash-hint-dropped": (
        '''            raise Failed(f"usage: unknown argument {word}" + dash.format(word))''',
        '''            raise Failed(f"usage: unknown argument {word}")'''),
}


def write(root, out, name, script):
    tree = f"{out}/{name}"
    os.makedirs(f"{tree}/skills/catch-up"); os.makedirs(f"{tree}/tests/catch-up")
    with open(f"{tree}/skills/catch-up/catch-up-check.py", "w") as f:
        f.write(script)
    shutil.copy(f"{root}/skills/catch-up/SKILL.md", f"{tree}/skills/catch-up/SKILL.md")
    shutil.copy(f"{root}/README.md", f"{tree}/README.md")
    shutil.copy(f"{root}/tests/catch-up/test-catch-up-check.sh", f"{tree}/tests/catch-up/test-catch-up-check.sh")
    return tree


def run(tree, seconds):
    """(what happened, the suite's last line) for the suite of one tree."""
    os.makedirs(f"{tree}/tmp")
    with open(f"{tree}/suite.out", "w") as log:
        # Its own process group, so that what it started is stopped with it.
        p = subprocess.Popen(["bash", f"{tree}/tests/catch-up/test-catch-up-check.sh"], stdin=subprocess.DEVNULL, stdout=log,
                             stderr=subprocess.STDOUT, start_new_session=True,
                             env={**os.environ, "TMPDIR": f"{tree}/tmp", "PYTHONDONTWRITEBYTECODE": "1"})
        try:
            code = p.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except OSError:
                p.kill()
            p.wait()
            return "HUNG", f"no answer in {seconds} seconds"
    with open(f"{tree}/suite.out", errors="replace") as f:
        last = (f.read().strip().split("\n") or [""])[-1]
    counted = re.fullmatch(r"(\d+) passed, (\d+) failed", last)
    if not counted or (code == 0) != (counted.group(2) == "0"):
        return "BROKEN", f"exit {code}, last line: {last[:200]}"
    return ("PASSED" if code == 0 else "FAILED"), last


def at_least_one(text):
    if not re.fullmatch(r"[1-9]\d{0,5}", text):
        raise argparse.ArgumentTypeError(f"{text} is not a whole number from 1 up")
    return int(text)


def main(args):
    parser = argparse.ArgumentParser(prog="mutate-catch-up-check.py", usage=__doc__.strip().split("Usage: ")[-1], add_help=False)
    parser.add_argument("root", metavar="WORKTREE"); parser.add_argument("out", metavar="OUT")
    parser.add_argument("--run", type=at_least_one, default=0)
    parser.add_argument("--suite-seconds", type=at_least_one, default=1800)
    given = parser.parse_args(args)   # exit 2 with the usage line when they are wrong
    root, out, jobs = given.root, given.out, given.run
    with open(f"{root}/skills/catch-up/catch-up-check.py") as f:
        script = f.read()
    for name, (old, _) in MUTATIONS.items():
        if script.count(old) != 1:
            print(f"mutate-catch-up-check: the line that {name} changes is in the script {script.count(old)} times, and not once: "
                  "the mutation no longer applies as it is written", file=sys.stderr)
            return 2
    names = ([UNCHANGED] if jobs else []) + list(MUTATIONS)
    taken = [name for name in names if os.path.lexists(f"{out}/{name}")]
    if taken:
        print(f"mutate-catch-up-check: {out} already holds {', '.join(taken)}. Nothing is overwritten: give an OUT that holds none of them",
              file=sys.stderr)
        return 2
    trees = {name: write(root, out, name, script if name == UNCHANGED else script.replace(*MUTATIONS[name])) for name in names}
    if not jobs:
        print("\n".join(trees.values()))
        return 0
    wrong = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as pool:
        for name, (what, last) in zip(names, pool.map(lambda tree: run(tree, given.suite_seconds), trees.values())):
            if name == UNCHANGED:
                good, word = what == "PASSED", {"PASSED": "PASSES", "FAILED": "FAILS"}.get(what, what)
            else:
                good, word = what == "FAILED", {"PASSED": "MISSED", "FAILED": "CAUGHT"}.get(what, what)
            wrong += not good
            print(f"{word}\t{name}\t{last}", flush=True)
    if wrong:
        print(f"VERDICT: {wrong} of {len(names)} tree(s) did not answer as they must")
        return 1
    print(f"VERDICT: the unchanged suite passes, and all {len(MUTATIONS)} mutations are caught")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
