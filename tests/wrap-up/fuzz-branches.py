#!/usr/bin/env python3
"""fuzz-branches.py: can `close-check.py branches` call a branch removable when its work is not on the base?

Usage: tests/wrap-up/fuzz-branches.py [--script PATH] [--out DIR] [FIRST_SEED [COUNT]]

Builds COUNT random histories (default 200, from seed 1) and runs `branches` on each. A history
is a branch of 1 to 4 commits that edit, delete, insert, and put back lines and add and delete
files, and a base that lands some of those commits one by one, squashes some, lands parts of
some, changes the same places again, and reverts. Every line but `}` is a token that occurs
once, so a place can be named. A `}` line occurs many times, which gives a diff more than
one way to line things up, and the rule does not look at those lines. For each `removable`
the script prints, the commit it names is checked against this rule:

    for every token a commit of the branch added or took out, the named commit has the token
    exactly when the branch's last state has it; and every file a commit of the branch added
    or deleted exists there exactly when it exists in the branch's last state.

A `removable` that breaks the rule is printed as VIOLATION with its seed and repository. One
kind is printed as LIMIT and is no violation: the named commit still has a line the branch
removed, at another place than the branch took it from. The base took the line out and put it
in elsewhere, which close-check.py's usage text lists as not seen. A `keep` is not judged,
since a branch kept for nothing costs a look: the reasons are counted and printed, so a change
that keeps far more than before shows. The histories hold no rename, no change of mode, and
no merge commit, so the rule says nothing about those.

Run it after changing how a branch is compared with its base (holder, held, mainline, and
touched_paths in close-check.py). --script names another copy of close-check.py. The
histories are written with `git fast-import` into bare repositories under DIR (default: a
new folder under the system temp folder), which is left in place. A seed whose repository is
already there is skipped. A seed builds the same history on every run. Exit 0 when no answer
broke the rule, 1 when one did, 3 on a usage error, when a history could not be built, and
when none was built. The last line is `VERDICT: ...`.
"""
import os
import random
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ENV = {**{k: v for k, v in os.environ.items() if not k.startswith("GIT_")},
       "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1", "PYTHONDONTWRITEBYTECODE": "1"}
NOISE = "}"   # a line that occurs many times, so a diff has more than one way to line things up


def unique(tok):
    return tok != NOISE


def apply(state, op):
    kind = op[0]
    if kind == "rep":
        _, f, old, new = op
        if f in state and old in state[f] and new not in state[f]:
            state[f][state[f].index(old)] = new
            return True
    elif kind == "del":
        _, f, tok = op
        if f in state and tok in state[f]:
            state[f].remove(tok)
            return True
    elif kind == "ins":
        _, f, anchor, new = op
        if f in state and (new == NOISE or new not in state[f]):
            if anchor is None:
                state[f].insert(0, new)
                return True
            if anchor in state[f]:
                state[f].insert(state[f].index(anchor) + 1, new)
                return True
    elif kind == "addfile":
        _, f, toks = op
        if f not in state:
            state[f] = list(toks)
            return True
    elif kind == "delfile":
        _, f = op
        if f in state and len(state) > 1:
            del state[f]
            return True
    return False


def inverse(state, op):
    """The op that undoes op, worked out against the state op is about to be applied to."""
    kind = op[0]
    if kind == "rep":
        return ("rep", op[1], op[3], op[2])
    if kind == "del":
        f, tok = op[1], op[2]
        at = state[f].index(tok)
        return ("ins", f, state[f][at - 1] if at else None, tok)
    if kind == "ins":
        return ("del", op[1], op[3])
    if kind == "addfile":
        return ("delfile", op[1])
    if kind == "delfile":
        return ("addfile", op[1], list(state[op[1]]))
    raise ValueError(op)


class World:
    def __init__(self, seed):
        self.rng = random.Random(seed)
        self.count = 0

    def tok(self):
        self.count += 1
        return f"line-{self.count}"

    def random_op(self, state, near=None):
        rng = self.rng
        files = sorted(state)
        f = rng.choice(files)
        if near:   # prefer a file and a line the branch touched
            hits = [(g, t) for g, t in sorted(near) if g in state and t in state[g]]   # sorted: a set's order differs from run to run
            if hits and rng.random() < 0.7:
                f, target = rng.choice(hits)
                at = state[f].index(target)
                at = max(0, min(len(state[f]) - 1, at + rng.choice([-1, 0, 0, 1])))
                tok = state[f][at]
                kind = rng.choice(["rep", "rep", "del", "ins"])
                if kind == "rep" and unique(tok):
                    return ("rep", f, tok, self.tok())
                if kind == "del":
                    return ("del", f, tok)
                return ("ins", f, tok if unique(tok) else None, self.tok())
        roll = rng.random()
        toks = [t for t in state[f] if unique(t)]
        if roll < 0.04:
            return ("addfile", f"new-{self.tok()}.txt", [self.tok() for _ in range(rng.randint(2, 5))])
        if roll < 0.07 and len(state) > 1:
            return ("delfile", f)
        if roll < 0.45 and toks:
            return ("rep", f, rng.choice(toks), self.tok())
        if roll < 0.65 and state[f]:
            return ("del", f, rng.choice(state[f]))
        anchor = rng.choice(toks + [None]) if toks else None
        return ("ins", f, anchor, NOISE if rng.random() < 0.12 else self.tok())


def copy(state):
    return {f: list(toks) for f, toks in state.items()}


def build(seed):
    w = World(seed)
    rng = w.rng
    base0 = {}
    for name in ("a.txt", "b.txt", "c.txt")[:rng.randint(1, 3)]:
        toks = []
        for _ in range(rng.randint(6, 14)):
            toks.append(w.tok())
            if rng.random() < 0.15:
                toks.append(NOISE)
        base0[name] = toks
    # the branch
    state, commits, done = copy(base0), [], []   # commits: [(ops applied, state after)]
    for _ in range(rng.randint(1, 4)):
        ops = []
        for _ in range(rng.randint(1, 3)):
            if done and rng.random() < 0.3:
                op = rng.choice(done)[1]   # put something back
            else:
                op = w.random_op(state)
            try:
                inv = inverse(state, op)
            except (KeyError, ValueError):
                continue
            if apply(state, op):
                ops.append(op)
                done.append((op, inv))
        if ops and (not commits or state != commits[-1][1]) and state != (commits[-1][1] if commits else base0):
            commits.append((ops, copy(state)))
    if not commits:
        return None
    touched, files_touched, before = set(), set(), base0
    for ops, after in commits:
        for f in set(before) | set(after):
            old, new = set(before.get(f, [])), set(after.get(f, []))
            touched.update((f, t) for t in old ^ new if unique(t))
            if (f in before) != (f in after):
                files_touched.add(f)
        before = after
    # the base
    main, base_commits, landed, applied_by_event = copy(base0), [], 0, []
    for _ in range(rng.randint(2, 8)):
        kind = rng.choices(["land", "squash", "partial", "own", "revert"], [35, 15, 10, 30, 10])[0]
        applied, what = [], kind
        if kind == "land" and landed < len(commits):
            todo = commits[landed][0]
            landed += 1
        elif kind == "squash" and landed < len(commits):
            upto = rng.randint(landed + 1, len(commits))
            todo = [op for ops, _ in commits[landed:upto] for op in ops]
            landed = upto
        elif kind == "partial":
            ops = rng.choice(commits)[0]
            todo = [op for op in ops if rng.random() < 0.6]
        elif kind == "revert" and applied_by_event:
            todo = list(reversed([inv for _, inv in rng.choice(applied_by_event)]))
        else:
            what = "own"
            todo = [w.random_op(main, near=touched) for _ in range(rng.randint(1, 2))]
        for op in todo:
            try:
                inv = inverse(main, op)
            except (KeyError, ValueError):
                continue
            if apply(main, op):
                applied.append((op, inv))
        if applied:
            applied_by_event.append(applied)
            base_commits.append((what, copy(main)))
    if not base_commits:
        return None
    return base0, commits, base_commits, touched, files_touched


def stream(base0, commits, base_commits):
    out, mark, when = [], [0], [1700000000]

    def commit(ref, message, state, parent):
        blobs = []
        for f in sorted(state):
            mark[0] += 1
            data = ("".join(t + "\n" for t in state[f])).encode()
            out.append(b"blob\nmark :%d\ndata %d\n%s\n" % (mark[0], len(data), data))
            blobs.append((f, mark[0]))
        mark[0] += 1
        when[0] += 60
        msg = message.encode()
        lines = [b"commit %s" % ref.encode(), b"mark :%d" % mark[0],
                 b"committer t <t@example.invalid> %d +0000" % when[0], b"data %d\n%s" % (len(msg), msg)]
        if parent:
            lines.append(b"from :%d" % parent)
        lines.append(b"deleteall")
        lines += [b"M 100644 :%d %s" % (m, f.encode()) for f, m in blobs]
        out.append(b"\n".join(lines) + b"\n\n")
        return mark[0]

    root = commit("refs/remotes/origin/main", "base", base0, None)
    marks = {}
    at = root
    for nth, (_, state) in enumerate(commits):
        at = commit("refs/heads/topic", f"topic {nth + 1}", state, at)
    at = root
    for nth, (what, state) in enumerate(base_commits):
        at = commit("refs/remotes/origin/main", f"base {nth + 1}: {what}", state, at)
        marks[at] = state
    return b"".join(out), marks


def run(cmd, data=None):
    return subprocess.run(cmd, input=data, capture_output=True, env=ENV)


def breaks(state, final, touched, files_touched):
    wrong = [(f, t) for f, t in sorted(touched) if (t in final.get(f, [])) != (t in state.get(f, []))]
    wrong += [(f, "<the file>") for f in sorted(files_touched) if (f in final) != (f in state)]
    return wrong


def common(a, b):
    """How many items a and b have in the same order, counting the longest such run of them."""
    row = [0] * (len(b) + 1)
    for x in a:
        new = [0]
        for at, y in enumerate(b):
            new.append(row[at] + 1 if x == y else max(new[at], row[at + 1]))
        row = new
    return row[-1]


def moved(tok, f, before, after):
    """Whether a token that both states have sits at another place in `after` than in `before`:
    the tokens the two share keep as long a common order without it as with it. A token that
    stayed where it was, while the lines beside it moved, adds one to that order."""
    old, new = before.get(f, []), after.get(f, [])
    if not unique(tok) or tok not in old or tok not in new:
        return False
    shared = {t for t in old if unique(t)} & set(new)
    was, now = [t for t in old if t in shared], [t for t in new if t in shared]
    return common(was, now) == common([t for t in was if t != tok], [t for t in now if t != tok])


def main(argv):
    args, script, outdir = list(argv[1:]), os.path.join(ROOT, "skills", "wrap-up", "close-check.py"), None
    for flag in ("--script", "--out"):
        if flag in args:
            at = args.index(flag)
            if at + 1 == len(args):
                print(__doc__.split("\n\n")[1], file=sys.stderr)
                return 3
            script, outdir = (args[at + 1], outdir) if flag == "--script" else (script, args[at + 1])
            del args[at:at + 2]
    if len(args) > 2 or not all(re.fullmatch(r"[0-9]+", arg) for arg in args) or not os.path.isfile(script):
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 3
    first, count = (int(args[0]) if args else 1), (int(args[1]) if len(args) > 1 else 200)
    if outdir is None:
        outdir = tempfile.mkdtemp(prefix="fuzz-branches.")
    os.makedirs(outdir, exist_ok=True)
    tally = {"built": 0, "removable": 0, "keep": 0, "violations": 0, "limits": 0, "unbuilt": 0}
    why_kept = {}
    for seed in range(first, first + count):
        made = build(seed)
        if not made:
            continue
        base0, commits, base_commits, touched, files_touched = made
        data, marks = stream(base0, commits, base_commits)
        repo = os.path.join(outdir, f"seed-{seed}.git")
        if os.path.exists(repo):
            continue
        run(["git", "init", "--quiet", "--bare", repo])
        p = run(["git", "-C", repo, "fast-import", "--quiet", f"--export-marks={repo}/marks.txt"], data)
        if p.returncode != 0:
            tally["unbuilt"] += 1
            print(f"UNBUILT seed {seed}: fast-import failed: {' '.join(p.stderr.decode('utf-8', 'replace').split())[:200]}")
            continue
        sha_state = {}
        for line in open(f"{repo}/marks.txt"):
            m, sha = line.split()
            if int(m[1:]) in marks:
                sha_state[sha] = marks[int(m[1:])]
        final = commits[-1][1]
        tally["built"] += 1
        p = run([sys.executable, script, "branches", repo, "origin/main", "topic"])
        answer = (p.stdout.decode().splitlines() or [""])[0]
        if answer.startswith("removable"):
            tally["removable"] += 1
            m = re.search(r" in ([0-9a-f]{12})", answer)
            full = [sha for sha in sha_state if m and sha.startswith(m.group(1))]
            wrong = breaks(sha_state[full[0]], final, touched, files_touched) if full else [("?", "no commit named")]
            if wrong and full and all(t not in final.get(f, []) and moved(t, f, base0, sha_state[full[0]]) for f, t in wrong):
                tally["limits"] += 1
                print(f"LIMIT seed {seed} repo {repo}: the named commit has, at another place, what the branch removed: {wrong[:5]}")
            elif wrong:
                tally["violations"] += 1
                print(f"VIOLATION seed {seed} repo {repo}: {answer} but {wrong[:5]}")
        elif answer.startswith("keep"):
            tally["keep"] += 1
            reason = re.sub(r"\d+", "N", re.sub(r"[0-9a-f]{12}", "SHA", answer.split("\t", 2)[2]))[:60]
            why_kept[reason] = why_kept.get(reason, 0) + 1
        else:   # no answer is no pass: the script failed, and says why on its last line
            tally["violations"] += 1
            print(f"VIOLATION seed {seed} repo {repo}: no answer (exit {p.returncode}): {(p.stdout or p.stderr).decode()[-200:].strip()}")
    for reason, n in sorted(why_kept.items(), key=lambda kv: -kv[1]):
        print(f"  kept {n:4}  {reason}")
    print(f"histories under {outdir}")
    tallied = (f"{tally['violations']} of {tally['removable']} removable answer(s) broke the rule, and {tally['limits']} more"
               f" hit the stated limit; {tally['keep']} kept, of {tally['built']} histories built")
    if not tally["violations"] and (tally["unbuilt"] or not tally["built"]):
        # A run that checked less than it was asked to shows nothing, and must not read as a pass.
        print(f"VERDICT: error ({tally['unbuilt']} history(ies) could not be built and {tally['built']} were: {tallied}."
              f" A seed whose repository is already under the --out folder is skipped)")
        return 3
    print(f"VERDICT: {tallied}")
    return 1 if tally["violations"] else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
