#!/usr/bin/env python3
"""mutate-catch-up-check.py WORKTREE OUT: write six trees under OUT, each a copy of the files the suite reads with one line of
catch-up-check.py changed. They are the six changes a review found the suite did not notice, as they apply to the
script now. Run each tree's tests/catch-up/test-catch-up-check.sh: every one must fail. OUT must not hold a tree of the same name
yet: nothing is overwritten.

Usage: python3 tests/catch-up/mutate-catch-up-check.py WORKTREE OUT
"""
import os, shutil, sys
root, out = sys.argv[1], sys.argv[2]
script = open(f"{root}/skills/catch-up/catch-up-check.py").read()
MUTATIONS = {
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
}
for name, (old, new) in MUTATIONS.items():
    assert script.count(old) == 1, (name, script.count(old))
    tree = f"{out}/{name}"
    os.makedirs(f"{tree}/skills/catch-up"); os.makedirs(f"{tree}/tests/catch-up")
    open(f"{tree}/skills/catch-up/catch-up-check.py", "w").write(script.replace(old, new))
    shutil.copy(f"{root}/skills/catch-up/SKILL.md", f"{tree}/skills/catch-up/SKILL.md")
    shutil.copy(f"{root}/README.md", f"{tree}/README.md")
    shutil.copy(f"{root}/tests/catch-up/test-catch-up-check.sh", f"{tree}/tests/catch-up/test-catch-up-check.sh")
    print(tree)
