#!/usr/bin/env bash
# test-fuzz-branches.sh: tests tests/wrap-up/fuzz-branches.py, the check that
# builds random branches and bases and judges each `removable` answer of
# `close-check.py branches`.
#
# Usage: tests/wrap-up/test-fuzz-branches.sh
# Exit 0 if every case passes. A check that passes when it checked nothing, or
# that builds another history each time it is given the same seed, proves
# nothing, so this pins nine things: a seed builds one history whatever
# Python's hash seed is, and an event of its base is called what it did; the
# rule is broken by each thing it names (a line or a
# file that the named commit lacks or still has, from any commit of the
# branch); only a line the base took out and put in elsewhere is excused as the
# stated limit, by git's own account of what moved, only when nothing else is
# wrong, and only when git merges the branch into the named commit, from the
# fork and from the parent of each later commit of the branch, with no conflict
# and no change to it; a script that calls every
# branch removable is caught; a removable that names no commit of the base is
# caught; a script that gives no answer is caught; and a
# run that built no history, could not build one, or judged no `removable`
# answer exits 3 and not 0, while one that skipped some seeds counts them in
# its verdict; a run whose only wrong answers are at the stated limit exits
# 0; and the false alarm that the header of the check states is printed as
# it says. It runs a few dozen seeds and reaches no network. Scratch
# directories are left under the system temp folder.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
F="$ROOT/tests/wrap-up/fuzz-branches.py"
export PYTHONDONTWRITEBYTECODE=1
T="$(mktemp -d "${TMPDIR:-/tmp}/fuzz-branches-test.XXXXXX")"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | tail -n 6 | cut -c1-300 | sed 's/^/    /'; echo "  )"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then fail=$((fail + 1)); echo "FAIL: $1 (a line matches [$3])"; else pass=$((pass + 1)); fi; }
last() { tail -n 1 <<<"$1"; }

# --- a seed builds one history, whatever order Python gives a set this time
digest() { PYTHONHASHSEED="$1" python3 - "$F" <<'EOF'
import collections, hashlib, importlib.util, sys
spec = importlib.util.spec_from_file_location("fuzz", sys.argv[1])
fuzz = importlib.util.module_from_spec(spec); spec.loader.exec_module(fuzz)
h, built, several, squashed, reverted, in_part, own, beside, whole_as_part, revert_in_name, unchanged, one_as_squash = hashlib.sha256(), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
def whole(state, ops):
    # what a base that takes every change of a commit holds afterwards. It is worked out here, and not asked of the builder's own
    # with_all, which is what decides the label under test. apply() changes nothing for a change that does not apply.
    out = {f: list(lines) for f, lines in state.items()}
    for op in ops:
        fuzz.apply(out, op)
    return out
def delta(a, b):
    # what one event did to the base: each line, and each file, it put in ("+") or took out ("-"), and how many times
    d = collections.Counter()
    for f in set(a) | set(b):
        x, y = collections.Counter(a.get(f, [])), collections.Counter(b.get(f, []))
        for t, n in (y - x).items():
            d[(f, t, "+")] += n
        for t, n in (x - y).items():
            d[(f, t, "-")] += n
        if (f in a) != (f in b):
            d[(f, None, "+" if f in b else "-")] += 1
    return d
def takes_back(d, earlier):
    # whether the event took out something an earlier event had put in, or put in something one had taken out. It goes by which lines
    # and files the base holds, and not by their order, so a revert of a change that moved a line is beyond it. 12 of the 10,212
    # revert events of seeds 1 to 30000 take nothing back by this count (counted on 2026-12-28): 7 changed only the order of lines,
    # 4 took out one line that, by this count, no earlier event had put in, and 1 put in a line that none had taken out. None is
    # among the seeds read here.
    return any(d & collections.Counter({(f, t, "-" if side == "+" else "+"): n for (f, t, side), n in e.items()}) for e in earlier)
def near(prev, cur, touched):
    # whether a line that differs between two states of the base is, in either of them, a line the branch changed or the line next to one
    for f in set(prev) | set(cur):
        a, b = prev.get(f, []), cur.get(f, [])
        for lines, other in ((a, b), (b, a)):
            marks = [i for i, t in enumerate(lines) if (f, t) in touched]
            if any(t != fuzz.NOISE and t not in other and any(abs(i - m) <= 1 for m in marks) for i, t in enumerate(lines)):
                return True
    return False
for seed in range(1, 121):
    made = fuzz.build(seed)
    if made:
        built += 1
        h.update(fuzz.stream(*made[:3])[0])
        several += len(made[1]) > 1
        squashed += any(what == "squash" for what, _ in made[2])
        prev, earlier, a_revert, a_part = made[0], [], False, False
        for what, state in made[2]:
            d = delta(prev, state)
            if what == "own":
                own += 1
                beside += near(prev, state, made[3])
            if what == "partial":   # a part of a commit, and so not what a whole commit of the branch would leave
                all_of_one = any(state == whole(prev, ops) for ops, _ in made[1])
                whole_as_part += all_of_one
                a_part = a_part or not all_of_one
            if what == "squash":   # two or more commits joined, and so not what one commit of the branch would leave
                one_as_squash += any(state == whole(prev, ops) for ops, _ in made[1])
            if what == "revert":
                back = takes_back(d, earlier)
                revert_in_name += not back
                a_revert = a_revert or back
            unchanged += state == prev
            earlier.append(d)
            prev = state
        reverted += a_revert
        in_part += a_part
print(built, h.hexdigest(), several, squashed, reverted, in_part, own, beside, whole_as_part, revert_in_name, unchanged, one_as_squash)
EOF
}
one="$(digest 0)"; two="$(digest 1)"; three="$(digest 12345)"
has "the histories of 120 seeds were built" "$one" "^[1-9][0-9]* [0-9a-f]{64} "
has "among them are branches of two or more commits, bases that squash two or more commits into one, bases that take back what an earlier event of theirs did, and bases that land part of a commit and not all of one" "$one" "^[0-9]+ [0-9a-f]{64} [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [0-9]+ [0-9]+ [0-9]+ [0-9]+ [0-9]+ [0-9]+$"
is "no event that is called part of a commit leaves the base as a whole commit of the branch would, none that is called a revert takes nothing back, none leaves the base as it was, and none that is called a squash leaves the base as one commit of the branch would" "$(cut -d' ' -f9,10,11,12 <<<"$one")" "0 0 0 0"
# One seed's events by name. Seed 3 draws a part of a commit twice: the first leaves out a change and stays a part, and the last comes
# to the whole commit, which is a commit landed.
is "seed 3: a part of a commit that comes to all of it is called a commit landed, and a part that leaves a change out is called a part" "$(python3 - "$F" <<'EOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("fuzz", sys.argv[1])
fuzz = importlib.util.module_from_spec(spec); spec.loader.exec_module(fuzz)
print(" ".join(what for what, _ in fuzz.build(3)[2]))
EOF
)" "partial land own own own own land"
# with_all, which decides that label: every change that applies is made, one that does not apply is passed over and the ones after it
# are still made, and the state it was given is left as it was.
is "with_all makes each change that applies, passes over one that does not, and leaves the state it was given alone" "$(python3 - "$F" <<'EOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("fuzz", sys.argv[1])
fuzz = importlib.util.module_from_spec(spec); spec.loader.exec_module(fuzz)
state = {"a.txt": ["x", "y"]}
ops = [("rep", "a.txt", "x", "x2"), ("del", "a.txt", "not-there"), ("del", "b.txt", "y"), ("ins", "a.txt", "y", "w")]
print(fuzz.with_all(state, ops), state)
EOF
)" "{'a.txt': ['x2', 'y', 'w']} {'a.txt': ['x', 'y']}"
is "more than half of the changes a base makes for itself are on or beside a line the branch changed" "$(awk '{print ($8 * 2 > $7) ? "yes" : "no: " $8 " of " $7}' <<<"$one")" "yes"
is "the same 120 seeds build the same histories under another hash seed" "$two" "$one"
is "and under a third" "$three" "$one"

# A stand-in for close-check.py that calls every branch removable, naming the base's newest commit.
cat > "$T/always.py" <<'EOF'
import subprocess, sys
tip = subprocess.run(["git", "-C", sys.argv[2], "rev-parse", sys.argv[3]], capture_output=True, text=True).stdout.strip()
print(f"removable\t{sys.argv[4]}\t{sys.argv[3]} has it as the branch left it, in {tip[:12]}")
print("VERDICT: 1 removable, 0 to keep")
EOF

# --- whether the base moved a line is git's answer, and it is the answer `branches` gives for a branch that only took the line out
moves="$(python3 - "$F" "$T/moves" "$T/always.py" <<'EOF'
import importlib.util, os, subprocess, sys
spec = importlib.util.spec_from_file_location("fuzz", sys.argv[1])
fuzz = importlib.util.module_from_spec(spec); spec.loader.exec_module(fuzz)
os.makedirs(sys.argv[2])
script = os.path.join(fuzz.ROOT, "skills", "wrap-up", "close-check.py")
N, A, B = fuzz.NOISE, [f"a{i}" for i in range(1, 7)], [f"b{i}" for i in range(1, 7)]
pairs = [
    ("moved-to-the-end", [*A, "n1", "t", "n2", *B], [*A, "n1", "n2", *B, "t"]),
    ("moved-far-up", ["p", *A, "t", *B], ["t", "p", *A, *B]),
    ("stayed-while-a-line-crossed-it", [*A, "x", N, N, N, "t", N, N, N, *B], [*A, N, N, N, "t", N, N, N, "x", *B]),
    ("stayed-while-the-line-above-went-below", [*A, "x", "t", *B], [*A, "t", "x", *B]),
    ("stayed-while-its-neighbours-changed-sides", [*A, "x", N, N, N, "t", N, N, N, "y", *B], [*A, "y", N, N, N, "t", N, N, N, "x", *B]),
    ("stayed-while-a-line-was-added", [*A, "t", *B], [*A, "t", *B, "z"]),
    ("past-lines-that-occur-many-times", [*A, "t", N, N, N, *B], [*A, N, N, N, "t", *B]),
    ("gone", [*A, "t", *B], [*A, *B]),
    ("between-two-lines-that-changed-places", ["u1", "u2", "t", "u4", "u5"], ["u1", "u4", "t", "u2", "u5"]),
]
for name, before, after in pairs:
    repo = os.path.join(sys.argv[2], name + ".git")
    gone = [line for line in before if line != "t"]   # the one commit of the branch takes the line out
    fork, states, failed = fuzz.imported(repo, {"a.txt": before}, [([], {"a.txt": gone})], [("own", {"a.txt": after})])
    (named,) = states
    said = subprocess.run([sys.executable, script, "branches", repo, "origin/main", "topic"], capture_output=True, text=True, env=fuzz.ENV).stdout
    print(name, fuzz.base_moved(repo, fork, named, "a.txt", "t"), said.split("\t")[0])
    print("merges", name, fuzz.merges_into(repo, fork, named, 1))
# The same histories, judged as the run judges a seed, when the script under test calls every branch removable.
for name, before, after in pairs:
    made = ({"a.txt": before}, [([], {"a.txt": [line for line in before if line != "t"]})], [("own", {"a.txt": after})])
    tally = {"built": 0, "removable": 0, "keep": 0, "violations": 0, "limits": 0, "unbuilt": 0}
    fuzz.one(name, (*made, *fuzz.changed(made[0], made[1])), os.path.join(sys.argv[2], name + ".again.git"), sys.argv[3], tally, {})
    print("counted", name, " ".join(f"{key}={n}" for key, n in tally.items() if n))
# A base that landed the first commit of a branch, which moved a line, and not the second, which took the line out. From the fork alone
# git merges the branch into that commit and changes nothing. From the parent of the second commit it does not, and that is the question
# that tells this history from one at the stated limit: so a run must ask it for a branch of two commits.
start, moved, taken_out = {"a.txt": [*A, "n1", "t", "n2", *B]}, {"a.txt": [*A, "n1", "n2", *B, "t"]}, {"a.txt": [*A, "n1", "n2", *B]}
steps, landed = [([], moved), ([], taken_out)], [("own", moved)]
repo = os.path.join(sys.argv[2], "first-commit-landed.git")
fork, states, failed = fuzz.imported(repo, start, steps, landed)
(named,) = states
said = subprocess.run([sys.executable, script, "branches", repo, "origin/main", "topic"], capture_output=True, text=True, env=fuzz.ENV).stdout
print("first-commit-landed", said.split("\t")[0], "from-the-fork-alone", fuzz.merges_into(repo, fork, named, 1), "from-each-start", fuzz.merges_into(repo, fork, named, 2))
tally = {"built": 0, "removable": 0, "keep": 0, "violations": 0, "limits": 0, "unbuilt": 0}
fuzz.one("first-commit-landed", (start, steps, landed, *fuzz.changed(start, steps)), os.path.join(sys.argv[2], "first-commit-landed.again.git"), sys.argv[3], tally, {})
print("judged first-commit-landed", " ".join(f"{key}={n}" for key, n in tally.items() if n))
# A branch of three commits, where git refuses from the parent of the second commit alone. The first commit moved a line, the second
# took it out, and the third added a line at the top. The base landed the first and added that same line itself. From the fork, and
# from the parent of the third commit, git merges the branch there and changes nothing. So a run must ask from every start.
top_added = {"a.txt": ["z", *A, "n1", "n2", *B, "t"]}
steps, landed = [([], moved), ([], taken_out), ([], {"a.txt": ["z", *A, "n1", "n2", *B]})], [("own", top_added)]
repo = os.path.join(sys.argv[2], "middle-start-refuses.git")
fork, states, failed = fuzz.imported(repo, start, steps, landed)
(named,) = states
tree = fuzz.run(["git", "-C", repo, "rev-parse", "--verify", "--quiet", named + "^{tree}"]).stdout.split()
def from_start(at):
    merged = fuzz.run(["git", "-C", repo, "merge-tree", "--write-tree", "--no-messages", "--merge-base=" + at, named, "refs/heads/topic"])
    return merged.returncode == 0 and merged.stdout.split()[:1] == tree
said = subprocess.run([sys.executable, script, "branches", repo, "origin/main", "topic"], capture_output=True, text=True, env=fuzz.ENV).stdout
print("middle-start-refuses", said.split("\t")[0], "from-the-fork", from_start(fork), "from-the-parent-of-the-second", from_start("refs/heads/topic~2"),
      "from-the-parent-of-the-third", from_start("refs/heads/topic~1"), "from-each-start", fuzz.merges_into(repo, fork, named, 3))
tally = {"built": 0, "removable": 0, "keep": 0, "violations": 0, "limits": 0, "unbuilt": 0}
fuzz.one("middle-start-refuses", (start, steps, landed, *fuzz.changed(start, steps)), os.path.join(sys.argv[2], "middle-start-refuses.again.git"), sys.argv[3], tally, {})
print("judged middle-start-refuses", " ".join(f"{key}={n}" for key, n in tally.items() if n))
# A branch of three commits, where git refuses from the parent of the third commit alone. The first commit added a line at the top, the
# second moved a line, and the third took it out. The base landed the first two. From the fork, and from the parent of the second
# commit, git merges the branch there and changes nothing. So the last start is asked too.
top_first = {"a.txt": ["z", *A, "n1", "t", "n2", *B]}
then_moved, then_out = {"a.txt": ["z", *A, "n1", "n2", *B, "t"]}, {"a.txt": ["z", *A, "n1", "n2", *B]}
steps, landed = [([], top_first), ([], then_moved), ([], then_out)], [("own", then_moved)]
repo = os.path.join(sys.argv[2], "last-start-refuses.git")
fork, states, failed = fuzz.imported(repo, start, steps, landed)
(named,) = states
tree = fuzz.run(["git", "-C", repo, "rev-parse", "--verify", "--quiet", named + "^{tree}"]).stdout.split()
said = subprocess.run([sys.executable, script, "branches", repo, "origin/main", "topic"], capture_output=True, text=True, env=fuzz.ENV).stdout
print("last-start-refuses", said.split("\t")[0], "from-the-fork", from_start(fork), "from-the-parent-of-the-second", from_start("refs/heads/topic~2"),
      "from-the-parent-of-the-third", from_start("refs/heads/topic~1"), "from-each-start", fuzz.merges_into(repo, fork, named, 3))
tally = {"built": 0, "removable": 0, "keep": 0, "violations": 0, "limits": 0, "unbuilt": 0}
fuzz.one("last-start-refuses", (start, steps, landed, *fuzz.changed(start, steps)), os.path.join(sys.argv[2], "last-start-refuses.again.git"), sys.argv[3], tally, {})
print("judged last-start-refuses", " ".join(f"{key}={n}" for key, n in tally.items() if n))
EOF
)"
is "a line the base moved is taken out and put in by git's diff, and a branch that only took it out reads removable" "$(grep '^moved-' <<<"$moves" | tr '\n' '|')" "moved-to-the-end True removable|moved-far-up True removable|"
is "a line that stayed while others moved, or beside a new one, is not taken out, and the branch is kept" "$(grep '^stayed-' <<<"$moves" | tr '\n' '|')" "stayed-while-a-line-crossed-it False keep|stayed-while-the-line-above-went-below False keep|stayed-while-its-neighbours-changed-sides False keep|stayed-while-a-line-was-added False keep|"
is "a line the base took out for good is not one it moved" "$(grep '^gone ' <<<"$moves")" "gone False removable"
is "a line that went past lines that occur many times: a merge reads those lines as the ones that moved, so the branch is kept" "$(grep '^past-' <<<"$moves")" "past-lines-that-occur-many-times False keep"
has "a wrong removable for a line the base moved is printed as the stated limit" "$moves" "^LIMIT seed moved-to-the-end repo $T/moves/moved-to-the-end\.again\.git: the named commit has, at another place, what the branch removed: \[\('a\.txt', 't'\)\]$"
is "a line that stayed between two lines that changed places: git's diff reads it as moved, a merge conflicts there, and the branch is kept" "$(grep '^between-' <<<"$moves")" "between-two-lines-that-changed-places True keep"
is "git merges the branch into the base, changing nothing, in the three histories where the branch reads removable, and in no other" "$(grep '^merges ' <<<"$moves" | grep ' True$' | cut -d' ' -f2 | tr '\n' ' ')" "moved-to-the-end moved-far-up gone "
is "a base that landed the first of a branch's two commits, which moved a line, and not the second, which took it out: the script keeps the branch, and git merges the branch there without a change from the fork alone and not from each start" "$(grep '^first-commit-landed ' <<<"$moves")" "first-commit-landed keep from-the-fork-alone True from-each-start False"
is "a run asks the merges from each start of a branch of two commits: a wrong removable in that history is counted as a violation, and not as the limit" "$(grep '^judged first-' <<<"$moves")" "judged first-commit-landed built=1 removable=1 violations=1"
is "a branch of three commits whose second took out a line that the base still has: the script keeps it, and git merges it into the base without a change from the fork and from the parent of the third commit, and not from the parent of the second" "$(grep '^middle-start-refuses ' <<<"$moves")" "middle-start-refuses keep from-the-fork True from-the-parent-of-the-second False from-the-parent-of-the-third True from-each-start False"
is "a run asks the merges from every start of a branch of three commits: a wrong removable in that history is counted as a violation, and not as the limit" "$(grep '^judged middle-' <<<"$moves")" "judged middle-start-refuses built=1 removable=1 violations=1"
is "a branch of three commits whose third took out a line that the base still has: the script keeps it, and git merges it into the base without a change from the fork and from the parent of the second commit, and not from the parent of the third" "$(grep '^last-start-refuses ' <<<"$moves")" "last-start-refuses keep from-the-fork True from-the-parent-of-the-second True from-the-parent-of-the-third False from-each-start False"
is "a run asks the merges from the last start of a branch of three commits: a wrong removable in that history is counted as a violation, and not as the limit" "$(grep '^judged last-' <<<"$moves")" "judged last-start-refuses built=1 removable=1 violations=1"
has "a wrong removable for a line that stayed is printed as a violation" "$moves" "^VIOLATION seed stayed-while-a-line-crossed-it repo .*: removable	topic	.* but \[\('a\.txt', 't'\)\]$"
has "a wrong removable where git's diff reads the line as moved and the merge conflicts is printed as a violation, and not as the limit" "$moves" "^VIOLATION seed between-two-lines-that-changed-places repo .*: removable	topic	.* but \[\('a\.txt', 't'\)\]$"
is "each of the nine, when the script under test calls its branch removable, is counted once: as a limit where the base moved the line and a merge changes nothing, as a violation where the line stayed or a merge conflicts, and as neither where the answer is right" "$(grep '^counted ' <<<"$moves" | sed 's/^counted //' | tr '\n' '|')" "moved-to-the-end built=1 removable=1 limits=1|moved-far-up built=1 removable=1 limits=1|stayed-while-a-line-crossed-it built=1 removable=1 violations=1|stayed-while-the-line-above-went-below built=1 removable=1 violations=1|stayed-while-its-neighbours-changed-sides built=1 removable=1 violations=1|stayed-while-a-line-was-added built=1 removable=1 violations=1|past-lines-that-occur-many-times built=1 removable=1 violations=1|gone built=1 removable=1|between-two-lines-that-changed-places built=1 removable=1 violations=1|"
is "nothing is printed for the answer that is right" "$(grep -c ' seed gone ' <<<"$moves")" 0

# --- the rule itself, on a history written by hand: the base, the branch's two commits, and commits the answer could name
rule="$(python3 - "$F" "$T/rule.git" "$T/later.git" "$T/alarm.git" <<'EOF'
import importlib.util, os, subprocess, sys
spec = importlib.util.spec_from_file_location("fuzz", sys.argv[1])
fuzz = importlib.util.module_from_spec(spec); spec.loader.exec_module(fuzz)
K = ["k2", "k3", "k4", "k5", "k6"]
base = {"a.txt": ["k1", "t", *K], "b.txt": ["m1"]}
first = {"a.txt": ["k1", "n", *K], "b.txt": ["m1"]}       # takes t out and puts n in
final = {"a.txt": ["k1", *K, "z"], "c.txt": ["q1"]}       # takes n out again, adds z, deletes b.txt, adds c.txt
named = {
    "as-the-branch-left-it": final,
    "lacks-an-added-line": {"a.txt": ["k1", *K], "c.txt": ["q1"]},
    "has-a-removed-line-in-place": {"a.txt": ["k1", "t", *K, "z"], "c.txt": ["q1"]},
    "has-a-line-held-in-between": {"a.txt": ["k1", "n", *K, "z"], "c.txt": ["q1"]},
    "lacks-an-added-file": {"a.txt": ["k1", *K, "z"]},
    "has-a-deleted-file": {"a.txt": ["k1", *K, "z"], "b.txt": ["m1"], "c.txt": ["q1"]},
    "has-a-removed-line-elsewhere": {"a.txt": ["k1", "k2", "k3", "t", "k4", "k5", "k6", "z"], "c.txt": ["q1"]},
    "has-a-removed-line-beside-an-added-one": {"a.txt": ["k1", *K, "z", "t"], "c.txt": ["q1"]},   # a merge conflicts at the end
    "has-a-deleted-file-the-base-changed": {"a.txt": ["k1", *K, "z"], "b.txt": ["m1", "m2"], "c.txt": ["q1"]},   # a merge conflicts, and builds the tree of this commit
    "has-a-removed-line-elsewhere-and-lacks-an-added-one": {"a.txt": ["k1", "k2", "k3", "t", "k4", "k5", "k6"], "c.txt": ["q1"]},
}
commits = [([], first), ([], final)]
touched, files = fuzz.changed(base, commits)
print("changed", " ".join(f"{f}:{t}" for f, t in sorted(touched)), "|", " ".join(sorted(files)))
fork, states, failed = fuzz.imported(sys.argv[2], base, commits, [("own", state) for state in named.values()])
for name, state in named.items():
    (commit,) = [sha for sha, held in states.items() if held == state]
    moved, merges = fuzz.base_moved(sys.argv[2], fork, commit, "a.txt", "t"), fuzz.merges_into(sys.argv[2], fork, commit, len(commits))
    kind, wrong = fuzz.judge(state, final, touched, files, lambda f, t: fuzz.base_moved(sys.argv[2], fork, commit, f, t), lambda: merges)
    print(name, kind, " ".join(f"{f}:{t}" for f, t in wrong))
    print("asked", name, "moved" if moved else "not-moved", "merges" if merges else "no-merge")
# The rule in its own words, with the two answers of git given by hand: git gives no history in which they come apart like this.
both, elsewhere = named["has-a-removed-line-elsewhere-and-lacks-an-added-one"], named["has-a-removed-line-elsewhere"]
print("by-hand one-moved-line-beside-a-missing-one", fuzz.judge(both, final, touched, files, lambda f, t: t == "t", lambda: True)[0])
print("by-hand a-line-git-does-not-read-as-moved", fuzz.judge(elsewhere, final, touched, files, lambda f, t: False, lambda: True)[0])
print("by-hand a-moved-line-and-a-merge-that-changes-nothing", fuzz.judge(elsewhere, final, touched, files, lambda f, t: True, lambda: True)[0])
# A branch that puts a line in and takes it out again: merged from the fork, it changes nothing in a commit that still has the line.
before, put_in, taken_out = {"a.txt": ["k1", *K]}, {"a.txt": ["k1", "n", *K]}, {"a.txt": ["k1", *K, "z"]}
fork2, states2, failed2 = fuzz.imported(sys.argv[3], before, [([], put_in), ([], taken_out)], [("own", {"a.txt": ["k1", "n", *K, "z"]})])
(holds,) = states2
print("later-start", "merges" if fuzz.merges_into(sys.argv[3], fork2, holds, 2) else "no-merge", "and from the fork alone",
      "merges" if fuzz.merges_into(sys.argv[3], fork2, holds, 1) else "no-merge")
# The false alarm the header states: the base has, at another place and for a reason of its own, the line that branch put in and took out.
alarm, steps = {"a.txt": ["k1", "k2", "k3", "n", "k4", "k5", "k6", "z"]}, [([], put_in), ([], taken_out)]
fork3, states3, failed3 = fuzz.imported(sys.argv[4], before, steps, [("own", alarm)])
(has_it,) = states3
said = subprocess.run([sys.executable, os.path.join(fuzz.ROOT, "skills", "wrap-up", "close-check.py"), "branches", sys.argv[4], "origin/main", "topic"],
                      capture_output=True, text=True, env=fuzz.ENV).stdout
kind3, wrong3 = fuzz.judge(alarm, taken_out, *fuzz.changed(before, steps), lambda f, t: fuzz.base_moved(sys.argv[4], fork3, has_it, f, t),
                            lambda: fuzz.merges_into(sys.argv[4], fork3, has_it, 2))
print("alarm", said.split("\t")[0], kind3, " ".join(f"{f}:{t}" for f, t in wrong3))
# The end of a run, from counts given by hand.
print("only-limits", *fuzz.verdict({"built": 5, "removable": 3, "keep": 2, "violations": 0, "limits": 2, "unbuilt": 0, "empty": 0, "skipped": 0}, 5))
EOF
)"
is "what the branch changed: a line of each commit, one it held only in between, and the files it added and deleted" "$(grep '^changed ' <<<"$rule")" "changed a.txt:n a.txt:t a.txt:z b.txt:m1 c.txt:q1 | b.txt c.txt"
is "a commit that has the work as the branch left it breaks nothing" "$(grep '^as-the-branch-left-it ' <<<"$rule")" "as-the-branch-left-it ok "
is "a commit that lacks a line the branch added breaks the rule" "$(grep '^lacks-an-added-line ' <<<"$rule")" "lacks-an-added-line violation a.txt:z"
is "a commit that still has a line the branch removed, where it was, breaks the rule" "$(grep '^has-a-removed-line-in-place ' <<<"$rule")" "has-a-removed-line-in-place violation a.txt:t"
is "a commit that has a line the branch held only in between breaks the rule" "$(grep '^has-a-line-held-in-between ' <<<"$rule")" "has-a-line-held-in-between violation a.txt:n"
is "a commit that lacks a file the branch added breaks the rule" "$(grep '^lacks-an-added-file ' <<<"$rule")" "lacks-an-added-file violation c.txt:q1 c.txt:<the file>"
is "a commit that still has a file the branch deleted breaks the rule" "$(grep '^has-a-deleted-file ' <<<"$rule")" "has-a-deleted-file violation b.txt:m1 b.txt:<the file>"
is "a commit that has a removed line at another place, into which the branch merges without changing it, is the stated limit" "$(grep '^has-a-removed-line-elsewhere ' <<<"$rule")" "has-a-removed-line-elsewhere limit a.txt:t"
is "a commit that has a removed line at another place where a merge conflicts breaks the rule, though git's diff reads the line as moved" "$(grep -E '^(asked )?has-a-removed-line-beside-an-added-one ' <<<"$rule" | tr '\n' '|')" "has-a-removed-line-beside-an-added-one violation a.txt:t|asked has-a-removed-line-beside-an-added-one moved no-merge|"
is "a merge that goes through and changes the commit is no merge that changes nothing" "$(grep '^asked lacks-an-added-line ' <<<"$rule")" "asked lacks-an-added-line not-moved no-merge"
is "git merges the branch without a change into the commit that has its work, and into the one at the limit, and into no other" "$(grep '^asked .* merges$' <<<"$rule" | cut -d' ' -f2 | tr '\n' ' ')" "as-the-branch-left-it has-a-removed-line-elsewhere "
is "the limit excuses nothing when something else is wrong too" "$(grep '^has-a-removed-line-elsewhere-and-lacks-an-added-one ' <<<"$rule")" "has-a-removed-line-elsewhere-and-lacks-an-added-one violation a.txt:t a.txt:z"
is "a commit that changed a file the branch deleted breaks the rule, and the merge that conflicts there is no merge that changes nothing, though it builds that commit's own tree" "$(grep -E '^(asked )?has-a-deleted-file-the-base-changed ' <<<"$rule" | tr '\n' '|')" "has-a-deleted-file-the-base-changed violation b.txt:m1 b.txt:<the file>|asked has-a-deleted-file-the-base-changed not-moved no-merge|"
is "the rule, with git's two answers given by hand: one moved line does not excuse a missing one, a line git does not read as moved is not excused, and a moved line that a merge leaves alone is" "$(grep '^by-hand ' <<<"$rule" | cut -d' ' -f3 | tr '\n' ' ')" "violation violation limit "
is "a branch that put a line in and took it out again: from the fork alone git merges it into a commit that still has the line and changes nothing, and from the parent of its second commit it does not" "$(grep '^later-start ' <<<"$rule")" "later-start no-merge and from the fork alone merges"
is "the false alarm the header states: where the base has, at another place, a line the branch put in and took out again, the script says removable and the check prints a violation" "$(grep '^alarm ' <<<"$rule")" "alarm removable violation a.txt:n"
is "a run whose only wrong answers are at the stated limit: exit 0, with a verdict that counts them" "$(grep '^only-limits ' <<<"$rule")" "only-limits 0 VERDICT: 0 of 3 removable answer(s) broke the rule, and 2 more hit the stated limit; 2 kept, of 5 histories built from 5 seed(s): 0 already there and skipped, 0 that make no history, and 0 that could not be built"

# --- the script as it is: no answer breaks the rule
o="$(python3 "$F" --out "$T/real" 1 12 2>&1)"; is "the script as it is, 12 seeds: exit" "$?" 0
has "the script as it is: the verdict is the last line" "$(last "$o")" "^VERDICT: 0 of [1-9][0-9]* removable answer\(s\) broke the rule, and [0-9]+ more hit the stated limit; [0-9]+ kept, of [1-9][0-9]* histories built from 12 seed\(s\): 0 already there and skipped, [0-9]+ that make no history, and 0 that could not be built$"
counts() { sed -n 's/.* of \([0-9]*\) histories built from \([0-9]*\) seed(s): \([0-9]*\) already there and skipped, \([0-9]*\) that make no history, and \([0-9]*\) that could not be built.*/\1 \2 \3 \4 \5/p' <<<"$1"; }
read -r built seeds skipped empty unbuilt <<<"$(counts "$(last "$o")")"
is "the script as it is: every seed is built or makes no history" "$((built + empty)) $skipped $unbuilt" "12 0 0"; first_built="$built"
kept="$(sed -n 's/.*; \([0-9]*\) kept, of .*/\1/p' <<<"$(last "$o")")"
has "the script as it is: each reason for keeping is one row" "$(grep '^  kept ' <<<"$o" | head -n 1)" "^  kept +[0-9]+  [^ ].+$"
if grep '^  kept ' <<<"$o" | grep -q ' ('; then fail=$((fail + 1)); echo "FAIL: a row of kept branches names the paths of one branch"; else pass=$((pass + 1)); fi
is "the script as it is: the rows add up to the branches kept, most frequent first" "$(grep '^  kept ' <<<"$o" | awk '{n += $2} END {print n + 0}') $(grep '^  kept ' <<<"$o" | awk '{print $2}' | sort -rn | tr '\n' ' ')" "$kept $(grep '^  kept ' <<<"$o" | awk '{print $2}' | tr '\n' ' ')"
has "the script as it is: it says where the histories are" "$o" "^histories under $T/real$"

# --- the same seeds again, into the same folder: every one is skipped, and nothing was checked
o="$(python3 "$F" --out "$T/real" 1 12 2>&1)"; is "every seed already built: exit" "$?" 3
has "every seed already built: said, in one verdict line" "$(last "$o")" "^VERDICT: error \(no history was built: .* of 0 histories built from 12 seed\(s\): $first_built already there and skipped, [0-9]+ that make no history, and 0 that could not be built\)$"
is "every seed already built: one verdict line" "$(grep -c '^VERDICT' <<<"$o")" 1
# Some new seeds beside the old ones are a run that checked something.
o="$(python3 "$F" --out "$T/real" 1 16 2>&1)"; is "four new seeds beside twelve old ones: exit" "$?" 0
read -r built seeds skipped empty unbuilt <<<"$(counts "$(last "$o")")"
is "four new seeds beside twelve old ones: the verdict counts the seeds that were skipped" "$skipped $((built + skipped + empty)) $seeds $unbuilt" "$first_built 16 16 0"

# --- a seed that makes no history is counted, and a run of that seed alone judged nothing
none="$(python3 - "$F" <<'EOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("fuzz", sys.argv[1])
fuzz = importlib.util.module_from_spec(spec); spec.loader.exec_module(fuzz)
print(next(seed for seed in range(1, 2000) if not fuzz.build(seed)))
EOF
)"
has "some seed below 2000 makes no history" "$none" "^[0-9]+$"
o="$(python3 "$F" --out "$T/none" "$none" 1 2>&1)"; is "a seed that makes no history, alone: exit" "$?" 3
has "a seed that makes no history, alone: the verdict counts it" "$(last "$o")" "^VERDICT: error \(no history was built: .* of 0 histories built from 1 seed\(s\): 0 already there and skipped, 1 that make no history, and 0 that could not be built\)$"

# --- a git that cannot import: the history is not built, and the run is no pass
mkdir -p "$T/bin"; real_git="$(command -v git)"
cat > "$T/bin/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do [[ "\$a" == fast-import ]] && { cat >/dev/null; echo "fatal: no space
left on device" >&2; exit 128; }; done
exec "$real_git" "\$@"
EOF
chmod +x "$T/bin/git"
o="$(PATH="$T/bin:$PATH" python3 "$F" --out "$T/unbuilt" 1 4 2>&1)"; is "no history could be built: exit" "$?" 3
has "no history could be built: each seed is named, with git's words on one line" "$o" "^UNBUILT seed [0-9]+: fast-import failed: fatal: no space left on device$"
has "no history could be built: the verdict says so, and counts them" "$(last "$o")" "^VERDICT: error \(a history could not be built: 0 of 0 removable .* of 0 histories built from 4 seed\(s\): 0 already there and skipped, [0-9]+ that make no history, and [1-9][0-9]* that could not be built\)$"
# A git that fails every second import, and one that fails without a word: the histories it did write are judged, and the run is still no pass.
mkdir -p "$T/half" "$T/mute"
cat > "$T/half/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do [[ "\$a" == fast-import ]] && { echo x >> "$T/half/calls"; (( \$(grep -c . "$T/half/calls") % 2 )) || { cat >/dev/null; echo "fatal: no space left on device" >&2; exit 128; }; }; done
exec "$real_git" "\$@"
EOF
cat > "$T/mute/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do [[ "\$a" == fast-import ]] && { cat >/dev/null; exit 1; }; done
exec "$real_git" "\$@"
EOF
chmod +x "$T/half/git" "$T/mute/git"
o="$(PATH="$T/half:$PATH" python3 "$F" --out "$T/halved" 1 30 2>&1)"; is "every second history could not be built, and the others were judged: exit" "$?" 3
read -r built seeds skipped empty unbuilt <<<"$(counts "$(last "$o")")"
has "every second history could not be built: the verdict says so, after judging the others" "$(last "$o")" "^VERDICT: error \(a history could not be built: 0 of [1-9][0-9]* removable answer\(s\) broke the rule"
is "every second history could not be built: each seed is built, could not be built, or makes no history, and each UNBUILT line is one of the second kind" "$((built + unbuilt + empty)) $(( built > 0 && unbuilt > 0 )) $(grep -c '^UNBUILT seed ' <<<"$o")" "30 1 $unbuilt"
: > "$T/half/calls"
o="$(PATH="$T/half:$PATH" python3 "$F" --script "$T/always.py" --out "$T/halved-always" 1 30 2>&1)"; is "every second history could not be built, and an answer broke the rule: exit" "$?" 1
has "every second history could not be built, and an answer broke the rule: the verdict counts both" "$(last "$o")" "^VERDICT: [1-9][0-9]* of [1-9][0-9]* removable answer\(s\) broke the rule, .* that make no history, and [1-9][0-9]* that could not be built$"
o="$(PATH="$T/mute:$PATH" python3 "$F" --out "$T/muted" 1 4 2>&1)"; is "a git whose import fails without a word: exit" "$?" 3
has "a git whose import fails without a word: each seed is named as not built" "$o" "^UNBUILT seed [0-9]+: fast-import failed: git gave no reason$"
hasnt "a git whose import fails without a word: no history is counted as built, and none is judged" "$o" "^VIOLATION|^LIMIT|^  kept "
has "a git whose import fails without a word: the verdict" "$(last "$o")" "^VERDICT: error \(a history could not be built: 0 of 0 removable .* of 0 histories built from 4 seed"

# --- a script that calls every branch removable breaks the rule
o="$(python3 "$F" --script "$T/always.py" --out "$T/always" 1 30 2>&1)"; is "a script that calls every branch removable: exit" "$?" 1
has "a script that calls every branch removable: a violation names its seed and repository" "$o" "^VIOLATION seed [0-9]+ repo $T/always/seed-[0-9]+\.git: removable	topic	"
has "a script that calls every branch removable: the verdict counts them" "$(last "$o")" "^VERDICT: [1-9][0-9]* of [1-9][0-9]* removable answer\(s\) broke the rule"

# --- a script that keeps every branch gives no answer to judge, and a git whose merges all fail makes the script one
printf '%s\n' 'import os, sys' 'print(f"keep\t{sys.argv[4]}\t1 path(s) it put back ({os.path.basename(sys.argv[2])}), it said so")' 'print("VERDICT: 0 removable, 1 to keep")' > "$T/keeps.py"
o="$(python3 "$F" --script "$T/keeps.py" --out "$T/keeps" 1 6 2>&1)"; is "a script that keeps every branch: exit" "$?" 3
is "branches kept for one reason on different paths are one row, without the paths" "$(grep '^  kept ' <<<"$o" | sed 's/[0-9][0-9]*/N/')" "  kept    N  N path(s) it put back, it said so"
has "a script that keeps every branch: the verdict says nothing was judged" "$(last "$o")" "^VERDICT: error \(no branch was called removable, so no answer was judged: 0 of 0 removable answer\(s\) broke the rule, and 0 more hit the stated limit; [1-9][0-9]* kept, of "
mkdir -p "$T/nomerge"
cat > "$T/nomerge/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do [[ "\$a" == merge-tree ]] && { echo "usage: git merge-tree <base-tree> <branch1> <branch2>" >&2; exit 129; }; done
exec "$real_git" "\$@"
EOF
chmod +x "$T/nomerge/git"
o="$(PATH="$T/nomerge:$PATH" python3 "$F" --out "$T/nomerged" 1 6 2>&1)"; is "a git that cannot make a merge, so every branch is kept: exit" "$?" 3
has "a git that cannot make a merge: the verdict says nothing was judged" "$(last "$o")" "^VERDICT: error \(no branch was called removable, so no answer was judged: "

# --- a removable that names no commit of the base cannot be checked, and is no pass
printf '%s\n' 'import sys' 'print(f"removable\t{sys.argv[4]}\tall commits on {sys.argv[3]}")' 'print("VERDICT: 1 removable, 0 to keep")' > "$T/unnamed.py"
o="$(python3 "$F" --script "$T/unnamed.py" --out "$T/unnamed" 1 6 2>&1)"; is "a script that calls a branch removable and names no commit: exit" "$?" 1
has "a script that names no commit: each answer is a violation that says so" "$o" "^VIOLATION seed [0-9]+ repo $T/unnamed/seed-[0-9]+\.git: removable	topic	all commits on origin/main but \[\('\?', 'no commit named'\)\]$"
is "a script that names no commit: every answer is counted as a violation" "$(sed -n 's/^VERDICT: \([0-9]*\) of \([0-9]*\) removable.*/\1 \2/p' <<<"$(last "$o")" | awk '{print ($1 == $2 && $1 > 0) ? "all" : "not all: " $0}')" "all"
cat > "$T/own-tip.py" <<'EOF'
import subprocess, sys
tip = subprocess.run(["git", "-C", sys.argv[2], "rev-parse", sys.argv[4]], capture_output=True, text=True).stdout.strip()
print(f"removable\t{sys.argv[4]}\t{sys.argv[3]} has it as the branch left it, in {tip[:12]}")
print("VERDICT: 1 removable, 0 to keep")
EOF
o="$(python3 "$F" --script "$T/own-tip.py" --out "$T/own-tip" 1 6 2>&1)"; is "a script that names the branch's own commit, which the base does not hold: exit" "$?" 1
has "a script that names the branch's own commit: a violation, since no commit of the base was named" "$o" "^VIOLATION seed [0-9]+ repo .*: removable	topic	origin/main has it as the branch left it, in [0-9a-f]{12} but \[\('\?', 'no commit named'\)\]$"

# --- a script that gives no answer is no pass
printf '%s\n' 'import sys' 'print("VERDICT: error (it broke)")' 'sys.exit(3)' > "$T/silent.py"
o="$(python3 "$F" --script "$T/silent.py" --out "$T/silent" 1 4 2>&1)"; is "a script that gives no answer: exit" "$?" 1
has "a script that gives no answer: said, with what the script printed" "$o" "^VIOLATION seed [0-9]+ repo .*: no answer \(exit 3\): VERDICT: error \(it broke\)$"

# --- arguments
o="$(python3 "$F" --out 2>&1)"; is "--out without a value: exit" "$?" 3
has "--out without a value: the usage line" "$o" "^Usage: tests/wrap-up/fuzz-branches.py "
o="$(python3 "$F" one 2>&1)"; is "a seed that is no number: exit" "$?" 3
o="$(python3 "$F" --script "$T/no-such.py" 1 1 2>&1)"; is "a script that is not there: exit" "$?" 3

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
