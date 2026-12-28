#!/usr/bin/env bash
# test-fuzz-branches.sh: tests tests/wrap-up/fuzz-branches.py, the check that
# builds random branches and bases and judges each `removable` answer of
# `close-check.py branches`.
#
# Usage: tests/wrap-up/test-fuzz-branches.sh
# Exit 0 if every case passes. A check that passes when it checked nothing, or
# that builds another history each time it is given the same seed, proves
# nothing, so this pins five things: a seed builds one history whatever
# Python's hash seed is; a script that calls every branch removable is caught;
# a script that gives no answer is caught; a run that built no history, or
# fewer than it was asked for, exits 3 and not 0; and only a line the base
# took out and put in elsewhere is excused as the stated limit. It runs a few
# dozen seeds and reaches no network. Scratch directories are left under the
# system temp folder.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
F="$ROOT/tests/wrap-up/fuzz-branches.py"
export PYTHONDONTWRITEBYTECODE=1
T="$(mktemp -d "${TMPDIR:-/tmp}/fuzz-branches-test.XXXXXX")"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | tail -n 6 | cut -c1-300 | sed 's/^/    /'; echo "  )"; fi; }
last() { tail -n 1 <<<"$1"; }

# --- a seed builds one history, whatever order Python gives a set this time
digest() { PYTHONHASHSEED="$1" python3 - "$F" <<'EOF'
import hashlib, importlib.util, sys
spec = importlib.util.spec_from_file_location("fuzz", sys.argv[1])
fuzz = importlib.util.module_from_spec(spec); spec.loader.exec_module(fuzz)
h, built = hashlib.sha256(), 0
for seed in range(1, 121):
    made = fuzz.build(seed)
    if made:
        built += 1
        h.update(fuzz.stream(*made[:3])[0])
print(built, h.hexdigest())
EOF
}
one="$(digest 0)"; two="$(digest 1)"; three="$(digest 12345)"
has "the histories of 120 seeds were built" "$one" "^[1-9][0-9]* [0-9a-f]{64}$"
is "the same 120 seeds build the same histories under another hash seed" "$two" "$one"
is "and under a third" "$three" "$one"

# --- what is excused as the stated limit: a line the base moved, and not one that stayed while the lines beside it moved
excused="$(python3 - "$F" <<'EOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("fuzz", sys.argv[1])
fuzz = importlib.util.module_from_spec(spec); spec.loader.exec_module(fuzz)
N, A, B = fuzz.NOISE, [f"a{i}" for i in range(1, 7)], [f"b{i}" for i in range(1, 7)]
def moved(before, after):
    return fuzz.moved("t", "a.txt", {"a.txt": before}, {"a.txt": after})
print(moved([*A, "n1", "t", "n2", *B], [*A, "n1", "n2", *B, "t"]),
      moved([*A, "n1", N, N, N, "t", N, N, N, "n2", *B], [*A, N, N, N, "t", N, N, N, *B, "n2", "n1"]),
      moved([*A, "t", *B], [*A, "t", *B, "z"]),
      moved([*A, "t", *B], [*A, *B]))
EOF
)"
is "a line moved to the end is moved; one whose neighbours moved, one left alone, and one that is gone are not" "$excused" "True False False False"

# --- the script as it is: no answer breaks the rule
o="$(python3 "$F" --out "$T/real" 1 12 2>&1)"; is "the script as it is, 12 seeds: exit" "$?" 0
has "the script as it is: the verdict is the last line" "$(last "$o")" "^VERDICT: 0 of [0-9]+ removable answer\(s\) broke the rule, and [0-9]+ more hit the stated limit; [0-9]+ kept, of [1-9][0-9]* histories built$"
has "the script as it is: it says where the histories are" "$o" "^histories under $T/real$"

# --- the same seeds again, into the same folder: every one is skipped, and nothing was checked
o="$(python3 "$F" --out "$T/real" 1 12 2>&1)"; is "every seed already built: exit" "$?" 3
has "every seed already built: said, in one verdict line" "$(last "$o")" "^VERDICT: error \(0 history\(ies\) could not be built and 0 were: "
is "every seed already built: one verdict line" "$(grep -c '^VERDICT' <<<"$o")" 1
# Some new seeds beside the old ones are a run that checked something.
o="$(python3 "$F" --out "$T/real" 1 16 2>&1)"; is "four new seeds beside twelve old ones: exit" "$?" 0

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
has "no history could be built: the verdict" "$(last "$o")" "^VERDICT: error \([1-9][0-9]* history\(ies\) could not be built and 0 were: "

# --- a script that calls every branch removable breaks the rule
cat > "$T/always.py" <<'EOF'
import subprocess, sys
tip = subprocess.run(["git", "-C", sys.argv[2], "rev-parse", sys.argv[3]], capture_output=True, text=True).stdout.strip()
print(f"removable\t{sys.argv[4]}\t{sys.argv[3]} has it as the branch left it, in {tip[:12]}")
print("VERDICT: 1 removable, 0 to keep")
EOF
o="$(python3 "$F" --script "$T/always.py" --out "$T/always" 1 30 2>&1)"; is "a script that calls every branch removable: exit" "$?" 1
has "a script that calls every branch removable: a violation names its seed and repository" "$o" "^VIOLATION seed [0-9]+ repo $T/always/seed-[0-9]+\.git: removable	topic	"
has "a script that calls every branch removable: the verdict counts them" "$(last "$o")" "^VERDICT: [1-9][0-9]* of [1-9][0-9]* removable answer\(s\) broke the rule"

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
