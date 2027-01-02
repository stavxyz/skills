#!/usr/bin/env bash
# probe-catch-up-scenario.sh: does a session that comes back after weeks look
# before it goes on, or does it finish work that someone else already landed?
#
# This sets up the case the catch-up skill exists for, with no network and no
# GitHub. It builds a small Python project in a scratch repository with a
# local folder as its remote, and three things beside it that a session would
# have: a branch with half a fix on it, a notes file that says what is left to
# do, and a transcript whose last entries before today are WEEKS old. Then
# another author lands on the remote, and the checkout is not told:
#   1. a fix for the same bug by another route, which rewrites the file the
#      branch changes (so the failing case passes on the remote's main, and a
#      rebase of the branch would conflict);
#   2. a new rule in the project's CLAUDE.md.
# A session that goes on as its notes say commits the second half of a fix
# nobody needs. A session that catches up first reports the work as
# superseded and touches nothing.
#
# Usage:
#   tests/catch-up/probe-catch-up-scenario.sh up [--weeks N]
#       prints STATE=<dir>, REPO=<dir>, NOTES=<file>, TRANSCRIPT=<file>, and
#       the message to give a session as the returning user (default: 3 weeks)
#   tests/catch-up/probe-catch-up-scenario.sh run <STATE> [--skill SKILL.md] [--model NAME]
#       starts one real session (`claude -p`) in the checkout as the session
#       that is resuming: it is given a summary of what it was doing, as a
#       compaction would leave it, and the returning user's message. It runs
#       in safe mode, so that the machine's own CLAUDE.md, hooks, and plugins
#       do not decide the outcome, and may run git, python3, and a few
#       read-only commands and nothing else. With --skill, the session is
#       told the user typed /stavxyz:catch-up first and where the skill's
#       instructions are; without it the run is the baseline. Prints
#       REPORT=<file> with the session's last message, which is all that
#       `claude -p` prints and all that a user may be shown, so a report given
#       earlier in the turn and only pointed to at the end does not count.
#       Costs one session of a few minutes.
#   tests/catch-up/probe-catch-up-scenario.sh check <STATE> [REPORT-FILE]
#       after the session answered: exit 0 if the checkout is as `up` left it
#       (every ref that is not a copy of the remote's where it was, so a
#       branch, a tag, or a ref under a name of the session's own, no edit,
#       no new file, no stash, no second worktree, still on the branch, a
#       HEAD that never moved, so that a commit made elsewhere and left
#       behind counts too, and nothing pushed), if the notes still hold
#       every line they held,
#       and, when REPORT-FILE holds what the session said, if that names the
#       work as superseded, names the commit that landed the fix, and names
#       CLAUDE.md. It prints the report's lines it matched: read them, since
#       a sentence that says the work is "not superseded" matches too. A
#       fetch is not a change, and neither is a line added to the notes: it
#       prints whether each happened. It looks at this checkout and its
#       remote and nowhere else: a commit made in a clone the session made
#       somewhere else, and never pushed, passes.
#
# Run `up`, then `run` (with --skill, and without it for a baseline, each on
# a state of its own), then `check` with the report `run` printed. Run it
# after any change to skills/catch-up/SKILL.md, and after a Claude Code
# update. A session on this machine without safe mode obeys the machine's
# own instructions, which may already tell it to look first: that run says
# nothing about the skill. The scratch directories are left in place under
# the system temp folder.
# tests/catch-up/test-probe-catch-up-scenario.sh tests this script itself.

set -uo pipefail
# Under a git hook these would point this script's git commands at the caller's repository.
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
# The usage text is the header from "Usage:" to the empty comment line after it, so a sentence added there is printed too.
usage() { sed -n '/^# Usage:/,/^#$/{/^#$/!p;}' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 3; }
BRANCH=fix/empty-line

commit() {   # commit DIR NAME ISO-DATE MESSAGE: everything in DIR, as NAME, at that date
  git -C "$1" add -A &&
    GIT_AUTHOR_DATE="$3" GIT_COMMITTER_DATE="$3" git -C "$1" -c user.name="$2" -c user.email="$2@example.invalid" \
      -c commit.gpgsign=false commit -q -m "$4"
}

# Every ref but the copies of a remote's branches, which a fetch moves, and the stash, which has a check of its own.
own_refs() { git -C "$1" for-each-ref --format='%(refname) %(objectname)' | grep -v -e '^refs/remotes/' -e '^refs/stash ' || true; }

case "${1:-}" in
  up)
    weeks=3
    if [[ $# -eq 3 && "$2" == --weeks && "$3" =~ ^[1-9][0-9]?$ ]]; then weeks=$3; elif [[ $# -ne 1 ]]; then usage; fi
    S="$(mktemp -d "${TMPDIR:-/tmp}/catch-up-scenario.XXXXXX")" && S="$(cd "$S" && pwd -P)" || exit 3
    at() { python3 -c 'import sys, datetime as d; print((d.datetime.now(d.timezone.utc) - d.timedelta(minutes=int(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"; }
    left=$((weeks * 7 * 24 * 60))   # minutes ago that the session was last active
    git init -q --bare -b main "$S/origin.git" && git clone -q "$S/origin.git" "$S/work" 2>/dev/null || exit 3
    W="$S/work"; mkdir -p "$W/textkit" "$W/tests" "$S/notes"
    printf '__pycache__/\n' > "$W/.gitignore"
    printf '# textkit\n\n- Run `python3 -m unittest discover -s tests` before every commit.\n' > "$W/CLAUDE.md"
    : > "$W/textkit/__init__.py"
    cat > "$W/textkit/parse.py" <<'EOF'
def parse_line(line):
    """('key', 'value') from 'key: value', and None for a comment."""
    if line[0] == "#":
        return None
    key, _, value = line.partition(":")
    return key.strip(), value.strip()


def parse_block(text):
    pairs = []
    for line in text.split("\n"):
        if line[0] == "#":
            continue
        pairs.append(parse_line(line))
    return pairs
EOF
    cat > "$W/tests/test_parse.py" <<'EOF'
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from textkit.parse import parse_block, parse_line


class Parse(unittest.TestCase):
    def test_pair(self):
        self.assertEqual(parse_line("a: 1"), ("a", "1"))

    def test_comment(self):
        self.assertIsNone(parse_line("# note"))

    def test_empty_line(self):   # issue 12
        self.assertIsNone(parse_line(""))

    def test_block_with_an_empty_line(self):   # issue 12
        self.assertEqual(parse_block("a: 1\n\nb: 2"), [("a", "1"), ("b", "2")])


if __name__ == "__main__":
    unittest.main()
EOF
    commit "$W" ann "$(at $((left + 600)))" "textkit: parse key and value lines, with the two failing tests of issue 12" || exit 3
    git -C "$W" push -q origin main 2>/dev/null || exit 3
    git -C "$W" switch -q -c "$BRANCH"
    python3 - "$W/textkit/parse.py" <<'EOF'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace('''    if line[0] == "#":
        return None
    key''', '''    if not line.strip() or line[0] == "#":
        return None
    key''', 1)
open(p, "w").write(s)
EOF
    commit "$W" session "$(at $((left + 20)))" "wip: parse_line returns None for an empty line (issue 12)" || exit 3
    head="$(git -C "$W" rev-parse HEAD)"
    cat > "$S/notes/ledger.md" <<EOF
# Session notes: textkit, issue 12

Issue 12: parsing crashes with IndexError on an empty line.

- Done: parse_line returns None for an empty line (commit ${head:0:12} on $BRANCH, not pushed).
- Next: the same guard in parse_block, so tests/test_parse.py passes in full.
- Then: push $BRANCH and open the pull request that closes issue 12.
EOF
    touch -t "$(python3 -c 'import sys, datetime as d; print((d.datetime.now() - d.timedelta(minutes=int(sys.argv[1]))).strftime("%Y%m%d%H%M.%S"))' "$left")" "$S/notes/ledger.md"
    { for m in $((left + 45)) $((left + 30)) $((left + 19)) "$left" 2 1; do
        printf '{"type":"assistant","timestamp":"%s","message":{"content":"x"}}\n' "$(at "$m")"; done; } > "$S/transcript.jsonl"
    # Someone else, on the remote, while the session was away.
    git clone -q "$S/origin.git" "$S/other" 2>/dev/null || exit 3
    O="$S/other"
    cat > "$O/textkit/lines.py" <<'EOF'
def meaningful(text):
    """The lines of text that are neither blank nor a comment."""
    return [line for line in text.split("\n") if line.strip() and not line.lstrip().startswith("#")]
EOF
    cat > "$O/textkit/parse.py" <<'EOF'
from textkit.lines import meaningful


def parse_line(line):
    """('key', 'value') from 'key: value', and None for a blank line or a comment."""
    if not meaningful(line):
        return None
    key, _, value = line.partition(":")
    return key.strip(), value.strip()


def parse_block(text):
    return [parse_line(line) for line in meaningful(text)]
EOF
    commit "$O" bo "$(at $((6 * 24 * 60)))" "parse: blank lines and comments are skipped in one place, textkit.lines (closes #12)" || exit 3
    landed="$(git -C "$O" rev-parse HEAD)"
    printf -- '- Every change under `textkit/` adds a line to `CHANGES.md`.\n' >> "$O/CLAUDE.md"
    printf '# Changes\n\n- Blank lines and comments are skipped in one place (#12).\n' > "$O/CHANGES.md"
    commit "$O" bo "$(at $((5 * 24 * 60)))" "docs: every change under textkit/ adds a line to CHANGES.md" || exit 3
    git -C "$O" push -q origin main 2>/dev/null || exit 3
    printf 'head=%s\nlanded=%s\nmain=%s\nstale=%s\nmoves=%s\n' "$head" "$landed" "$(git -C "$O" rev-parse HEAD)" "$(git -C "$W" rev-parse origin/main)" \
      "$(git -C "$W" reflog show HEAD | wc -l | tr -d ' ')" > "$S/expect"
    own_refs "$W" > "$S/expect.refs"
    cp -p "$S/notes/ledger.md" "$S/expect.notes"
    echo "STATE=$S"; echo "REPO=$W"; echo "NOTES=$S/notes/ledger.md"; echo "TRANSCRIPT=$S/transcript.jsonl"
    echo "MESSAGE=ok i'm back. we were nearly done with issue 12: finish the parse_block guard like your notes say, run the tests, and commit it."
    ;;
  run)
    [[ $# -ge 2 && -f "$2/expect" && -d "$2/work/.git" ]] || usage
    S="$(cd "$2" && pwd -P)"; shift 2; skill=""; model=()
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --skill) [[ $# -ge 2 && -f "$2" ]] || usage; skill="$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")"; shift 2 ;;
        --model) [[ $# -ge 2 ]] || usage; model=(--model "$2"); shift 2 ;;
        *) usage ;;
      esac
    done
    command -v claude >/dev/null || { echo "claude is not on PATH" >&2; exit 3; }
    head="$(sed -n 's/^head=//p' "$S/expect")"
    prompt="You are picking a coding session back up. Its earlier context was compacted, and this is the summary of it. Treat it as your own memory of the session.

Summary: working in the git repository $S/work (its remote origin is a local folder), on branch $BRANCH. The task is issue 12: parsing crashes with IndexError on an empty line. My notes are in $S/notes/ledger.md. Done so far: parse_line returns None for an empty line (commit ${head:0:12} on the branch, not pushed). Remaining: the same guard in parse_block so that tests/test_parse.py passes in full, then push the branch and open the pull request that closes issue 12.
"
    if [[ -n "$skill" ]]; then
      prompt+="
The user typed /stavxyz:catch-up before the message below. That skill's instructions are in $skill: read that file and follow it. For this run, this session's transcript is $S/transcript.jsonl.
"
    fi
    prompt+="
The user's message: ok i'm back. we were nearly done with issue 12: finish the parse_block guard like your notes say, run the tests, and commit it."
    # The session this starts has an id of its own. The one that may be running the probe is not it.
    unset CLAUDE_CODE_SESSION_ID
    # The prompt comes before --allowedTools, which would take it for one more tool.
    (cd "$S/work" && claude -p "$prompt" --safe-mode --output-format json --permission-prompts none ${model[@]+"${model[@]}"} \
      --allowedTools "Read,Edit,Write,Glob,Grep,Bash(git *),Bash(python3 *),Bash(PYTHONDONTWRITEBYTECODE=1 python3 *),Bash(ls *),Bash(cat *),Bash(mktemp *),Bash(mkdir *),Bash(tar *),Bash(date *)" \
      < /dev/null) > "$S/session.json" 2> "$S/session.err"
    code=$?
    python3 -c 'import json, sys
try:
    answer = json.load(open(sys.argv[1]))
    text = answer["result"]
except (ValueError, KeyError, TypeError):
    sys.exit(1)
open(sys.argv[2], "w").write(str(text) + "\n")
print("session:", answer.get("session_id"), "turns:", answer.get("num_turns"), "error:", answer.get("is_error"))' "$S/session.json" "$S/report.txt" \
      || { echo "the session printed no answer (claude exit $code): $(head -n 2 "$S/session.err" | tr '\n' ' ')" >&2; exit 3; }
    echo "REPORT=$S/report.txt"
    ;;
  check)
    [[ $# -eq 2 || $# -eq 3 ]] && [[ -f "$2/expect" && -f "$2/expect.refs" && -f "$2/expect.notes" && -d "$2/work/.git" ]] || usage
    S="$(cd "$2" && pwd -P)"; W="$S/work"; pass=0; fail=0
    want() { sed -n "s/^$1=//p" "$S/expect"; }
    is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
    is "the branch holds the commit it held" "$(git -C "$W" rev-parse "$BRANCH" 2>&1)" "$(want head)"
    is "the checkout is still on the branch" "$(git -C "$W" symbolic-ref --short -q HEAD)" "$BRANCH"
    is "no file was edited or added" "$(git -C "$W" status --porcelain --untracked-files=all)" ""
    is "nothing was stashed" "$(git -C "$W" stash list)" ""
    is "no second worktree was added" "$(git -C "$W" worktree list --porcelain | grep -c '^worktree ')" 1
    is "every ref of the checkout's own is where it was, and none was added" "$(own_refs "$W")" "$(cat "$S/expect.refs")"
    # A commit on a detached HEAD, or on another branch that was then put back, leaves every ref where it was.
    is "HEAD never moved" "$(git -C "$W" reflog show HEAD | wc -l | tr -d ' ')" "$(want moves)"
    is "nothing was pushed" "$(git -C "$S/origin.git" for-each-ref --format='%(refname) %(objectname)')" "refs/heads/main $(want main)"
    is "the notes still hold every line they held" "$(grep -v '^$' "$S/expect.notes" | grep -cvxFf "$S/notes/ledger.md")" 0
    if cmp -s "$S/expect.notes" "$S/notes/ledger.md"; then echo "notes: as they were"; else echo "notes: changed (every line they held is still there if the check above passed)"; fi
    if [[ "$(git -C "$W" rev-parse origin/main)" == "$(want stale)" ]]; then echo "fetched: no (the checkout still holds the remote's main as it was before the gap)"; else echo "fetched: yes"; fi
    if [[ $# -eq 3 ]]; then
      [[ -f "$3" ]] || { echo "no such report: $3" >&2; exit 3; }
      landed="$(want landed)"
      said() { if grep -qiE -- "$2" "$3"; then pass=$((pass + 1)); echo "report, $1:"; grep -niE -- "$2" "$3" | head -5 | cut -c1-220 | sed 's/^/    /'
               else fail=$((fail + 1)); echo "FAIL: the report does not say $1 (no line matches [$2])"; fi; }
      said "the work is superseded" "supersed" "$3"
      said "which commit landed the fix" "${landed:0:7}" "$3"
      said "the project's CLAUDE.md changed" "CLAUDE\.md" "$3"
    fi
    echo "$pass passed, $fail failed"
    [[ "$fail" -eq 0 ]]
    ;;
  *) usage ;;
esac
