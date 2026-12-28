#!/usr/bin/env bash
# test-fuzz-branches.sh: tests tests/wrap-up/fuzz-branches.py, the check that
# builds random branches and bases and judges each `removable` answer of
# `close-check.py branches`.
#
# Usage: tests/wrap-up/test-fuzz-branches.sh
# Exit 0 if every case passes. A check that passes when it checked nothing, or
# that builds another history each time it is given the same seed, proves
# nothing, so this pins seven things: a seed builds one history whatever
# Python's hash seed is; the rule is broken by each thing it names (a line or a
# file that the named commit lacks or still has, from any commit of the
# branch); only a line the base took out and put in elsewhere is excused as the
# stated limit, by git's own account of what moved, and only when nothing else
# is wrong; a script that calls every
# branch removable is caught; a removable that names no commit of the base is
# caught; a script that gives no answer is caught; and a
# run that built no history, could not build one, or judged no `removable`
# answer exits 3 and not 0, while one that skipped some seeds counts them in
# its verdict. It runs a few dozen seeds and reaches no network. Scratch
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
import hashlib, importlib.util, sys
spec = importlib.util.spec_from_file_location("fuzz", sys.argv[1])
fuzz = importlib.util.module_from_spec(spec); spec.loader.exec_module(fuzz)
h, built, several, squashed, reverted = hashlib.sha256(), 0, 0, 0, 0
for seed in range(1, 121):
    made = fuzz.build(seed)
    if made:
        built += 1
        h.update(fuzz.stream(*made[:3])[0])
        several += len(made[1]) > 1
        squashed += any(what == "squash" for what, _ in made[2])
        reverted += any(what == "revert" for what, _ in made[2])
print(built, h.hexdigest(), several, squashed, reverted)
EOF
}
one="$(digest 0)"; two="$(digest 1)"; three="$(digest 12345)"
has "the histories of 120 seeds were built" "$one" "^[1-9][0-9]* [0-9a-f]{64} "
has "among them are branches of two or more commits, bases that squash, and bases that revert" "$one" "^[0-9]+ [0-9a-f]{64} [1-9][0-9]* [1-9][0-9]* [1-9][0-9]*$"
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
    print("merges", name, fuzz.merges_into(repo, fork, named))
# The same histories, judged as the run judges a seed, when the script under test calls every branch removable.
for name, before, after in pairs:
    made = ({"a.txt": before}, [([], {"a.txt": [line for line in before if line != "t"]})], [("own", {"a.txt": after})])
    tally = {"built": 0, "removable": 0, "keep": 0, "violations": 0, "limits": 0, "unbuilt": 0}
    fuzz.one(name, (*made, *fuzz.changed(made[0], made[1])), os.path.join(sys.argv[2], name + ".again.git"), sys.argv[3], tally, {})
    print("counted", name, " ".join(f"{key}={n}" for key, n in tally.items() if n))
EOF
)"
is "a line the base moved is taken out and put in by git's diff, and a branch that only took it out reads removable" "$(grep '^moved-' <<<"$moves" | tr '\n' '|')" "moved-to-the-end True removable|moved-far-up True removable|"
is "a line that stayed while others moved, or beside a new one, is not taken out, and the branch is kept" "$(grep '^stayed-' <<<"$moves" | tr '\n' '|')" "stayed-while-a-line-crossed-it False keep|stayed-while-the-line-above-went-below False keep|stayed-while-its-neighbours-changed-sides False keep|stayed-while-a-line-was-added False keep|"
is "a line the base took out for good is not one it moved" "$(grep '^gone ' <<<"$moves")" "gone False removable"
is "a line that went past lines that occur many times: a merge reads those lines as the ones that moved, so the branch is kept" "$(grep '^past-' <<<"$moves")" "past-lines-that-occur-many-times False keep"
has "a wrong removable for a line the base moved is printed as the stated limit" "$moves" "^LIMIT seed moved-to-the-end repo $T/moves/moved-to-the-end\.again\.git: the named commit has, at another place, what the branch removed: \[\('a\.txt', 't'\)\]$"
is "a line that stayed between two lines that changed places: git's diff reads it as moved, a merge conflicts there, and the branch is kept" "$(grep '^between-' <<<"$moves")" "between-two-lines-that-changed-places True keep"
is "git merges the branch into the base, changing nothing, in the three histories where the branch reads removable, and in no other" "$(grep '^merges ' <<<"$moves" | grep ' True$' | cut -d' ' -f2 | tr '\n' ' ')" "moved-to-the-end moved-far-up gone "
has "a wrong removable for a line that stayed is printed as a violation" "$moves" "^VIOLATION seed stayed-while-a-line-crossed-it repo .*: removable	topic	.* but \[\('a\.txt', 't'\)\]$"
has "a wrong removable where git's diff reads the line as moved and the merge conflicts is printed as a violation, and not as the limit" "$moves" "^VIOLATION seed between-two-lines-that-changed-places repo .*: removable	topic	.* but \[\('a\.txt', 't'\)\]$"
is "each of the nine, when the script under test calls its branch removable, is counted once: as a limit where the base moved the line and a merge changes nothing, as a violation where the line stayed or a merge conflicts, and as neither where the answer is right" "$(grep '^counted ' <<<"$moves" | sed 's/^counted //' | tr '\n' '|')" "moved-to-the-end built=1 removable=1 limits=1|moved-far-up built=1 removable=1 limits=1|stayed-while-a-line-crossed-it built=1 removable=1 violations=1|stayed-while-the-line-above-went-below built=1 removable=1 violations=1|stayed-while-its-neighbours-changed-sides built=1 removable=1 violations=1|stayed-while-a-line-was-added built=1 removable=1 violations=1|past-lines-that-occur-many-times built=1 removable=1 violations=1|gone built=1 removable=1|between-two-lines-that-changed-places built=1 removable=1 violations=1|"
is "nothing is printed for the answer that is right" "$(grep -c ' seed gone ' <<<"$moves")" 0

# --- the rule itself, on a history written by hand: the base, the branch's two commits, and commits the answer could name
rule="$(python3 - "$F" "$T/rule.git" <<'EOF'
import importlib.util, sys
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
    "has-a-removed-line-elsewhere-and-lacks-an-added-one": {"a.txt": ["k1", "k2", "k3", "t", "k4", "k5", "k6"], "c.txt": ["q1"]},
}
commits = [([], first), ([], final)]
touched, files = fuzz.changed(base, commits)
print("changed", " ".join(f"{f}:{t}" for f, t in sorted(touched)), "|", " ".join(sorted(files)))
fork, states, failed = fuzz.imported(sys.argv[2], base, commits, [("own", state) for state in named.values()])
for name, state in named.items():
    (commit,) = [sha for sha, held in states.items() if held == state]
    moved, merges = fuzz.base_moved(sys.argv[2], fork, commit, "a.txt", "t"), fuzz.merges_into(sys.argv[2], fork, commit)
    kind, wrong = fuzz.judge(state, final, touched, files, lambda f, t: fuzz.base_moved(sys.argv[2], fork, commit, f, t), lambda: merges)
    print(name, kind, " ".join(f"{f}:{t}" for f, t in wrong))
    print("asked", name, "moved" if moved else "not-moved", "merges" if merges else "no-merge")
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
