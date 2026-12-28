#!/usr/bin/env bash
# test-close-check.sh: tests skills/close-out/close-check.py.
#
# Usage: tests/close-out/test-close-check.sh
# Exit 0 if every case passes. It works in scratch repositories and on
# processes it starts itself, reaches no network (gh is a stub on PATH), and
# stops every process it starts, on an interrupt too. Scratch directories are
# left under the system temp folder.

set -uo pipefail
# Under a git hook these would point this test's git commands at the caller's repository.
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/skills/close-out/close-check.py"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then fail=$((fail + 1)); echo "FAIL: $1 (a line matches [$3])"; else pass=$((pass + 1)); fi; }
verdict() { tail -n 1 <<<"$1"; }
S="$(mktemp -d "${TMPDIR:-/tmp}/close-check-test.XXXXXX")" && S="$(cd "$S" && pwd -P)"
started=""
# shellcheck disable=SC2154  # p is the trap's own loop variable
trap 'for p in $started; do kill "$p" 2>/dev/null; done' EXIT
g() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
commit() { echo "$2" >> "$1/$3"; g -C "$1" add -A; g -C "$1" commit -q -m "$2"; }

# --- a repository with a remote
git init -q --bare "$S/remote.git"; git --git-dir="$S/remote.git" symbolic-ref HEAD refs/heads/main
git init -q "$S/repo"; git -C "$S/repo" symbolic-ref HEAD refs/heads/main
commit "$S/repo" one a.txt
git -C "$S/repo" remote add origin "$S/remote.git"; git -C "$S/repo" push -q -u origin main

# --- unpushed
o="$(python3 "$C" unpushed "$S/repo")"; is "level with its remote: exit" "$?" 0; is "level with its remote: verdict" "$(verdict "$o")" "VERDICT: clean"
commit "$S/repo" two a.txt
o="$(python3 "$C" unpushed "$S/repo")"; is "a commit on no remote: exit" "$?" 1
has "a commit on no remote: named" "$o" "^unpushed	.*branch main	1 commit"
git -C "$S/repo" push -q origin main
echo x > "$S/repo/new.txt"
o="$(python3 "$C" unpushed "$S/repo")"; is "an untracked file: exit" "$?" 1; has "an untracked file: named" "$o" "^uncommitted	.*1 path"
g -C "$S/repo" add -A; g -C "$S/repo" stash -q
o="$(python3 "$C" unpushed "$S/repo")"; is "a stash: exit" "$?" 1; has "a stash: named" "$o" "^stash	.*1 stash"
g -C "$S/repo" stash pop -q; g -C "$S/repo" reset -q --hard
git -C "$S/repo" worktree add -q -b side "$S/side" main
commit "$S/side" three b.txt
o="$(python3 "$C" unpushed "$S/repo")"; is "a commit in another worktree: exit" "$?" 1; has "a commit in another worktree: named" "$o" "branch side	1 commit"
echo y >> "$S/side/b.txt"
o="$(python3 "$C" unpushed "$S/repo")"; has "a dirty other worktree: named" "$o" "^uncommitted	$S/side	side"
g -C "$S/side" checkout -q -- b.txt
git -C "$S/side" checkout -q --detach; commit "$S/side" four b.txt
o="$(python3 "$C" unpushed "$S/repo")"; has "a detached HEAD ahead of every branch: named" "$o" "^unpushed	$S/side	detached HEAD	1 commit"
git -C "$S/side" checkout -q side
git init -q "$S/lonely"; commit "$S/lonely" one a.txt
o="$(python3 "$C" unpushed "$S/repo" "$S/lonely")"; has "a repository with no remote: said so" "$o" "$S/lonely.*has no remote"
python3 "$C" unpushed "$S/nowhere" >/dev/null 2>&1; is "not a repository: exit" "$?" 3
o="$(python3 "$C" unpushed 2>/dev/null)"; is "no argument: exit" "$?" 3; has "no argument: a verdict line all the same" "$o" "^VERDICT: error"

# --- branches
git -C "$S/repo" branch landed-by-rebase main~1
commit "$S/repo" five c.txt; git -C "$S/repo" push -q origin main
git -C "$S/repo" checkout -q -b topic main~1; commit "$S/repo" topic-work d.txt; tip="$(git -C "$S/repo" rev-parse HEAD)"
git -C "$S/repo" checkout -q main; g -C "$S/repo" cherry-pick "$tip" >/dev/null   # lands the patch under a new commit id, as a rebase merge does
git -C "$S/repo" push -q origin main
git -C "$S/repo" branch local-only main; git -C "$S/repo" checkout -q local-only; commit "$S/repo" only-here e.txt; git -C "$S/repo" checkout -q main
git -C "$S/repo" branch pushed main; git -C "$S/repo" checkout -q pushed; commit "$S/repo" pushed-work f.txt; git -C "$S/repo" push -q origin pushed; git -C "$S/repo" checkout -q main
o="$(python3 "$C" branches "$S/repo" origin/main topic local-only pushed side nosuch)"; is "branches: exit" "$?" 0
has "landed under another commit id: removable" "$o" "^removable	topic	all commits on origin/main"
is "git's own merged test would have kept it" "$(git -C "$S/repo" branch --merged origin/main | grep -c ' topic$')" 0
has "commits nowhere else: keep" "$o" "^keep	local-only	1 commit\(s\) not on origin/main by patch"
has "head on a remote: removable" "$o" "^removable	pushed	head is on a remote"
has "checked out with unpushed work: keep" "$o" "^keep	side	"
has "no such branch: keep" "$o" "^keep	nosuch	no such local branch"
is "branches: verdict" "$(verdict "$o")" "VERDICT: 2 removable, 3 to keep"
git -C "$S/side" push -q origin side; echo z >> "$S/side/b.txt"
o="$(python3 "$C" branches "$S/repo" origin/main side)"; has "pushed but dirty where it is checked out: keep" "$o" "^keep	side	1 uncommitted path"
is "nothing was removed" "$(git -C "$S/repo" for-each-ref refs/heads | wc -l | tr -d ' ')" 6
python3 "$C" branches "$S/repo" origin/nosuch topic >/dev/null 2>&1; is "an unknown base: exit" "$?" 3

# --- boxes (gh is a stub that prints a canned description)
mkdir "$S/bin"
cat > "$S/bin/gh" <<'GH'
#!/bin/sh
[ "$GH_REPO" = "o/r" ] || { echo "wrong repo: $GH_REPO" >&2; exit 1; }
case "$3" in
  7) cat <<'J'
{"state":"MERGED","body":"## Test plan\n- [x] ran the suite\n- [ ] post-merge smoke\n* [ ] [manual] look at the page\n```\n- [ ] inside a code fence\n```\n"}
J
  ;;
  8) printf '%s\n' '{"state":"OPEN","body":"- [x] all done\n"}' ;;
  9) printf '%s\n' '{"state":"OPEN","body":null}' ;;
  10) printf '%s\n' 'not json' ;;
  *) echo "no such pull request" >&2; exit 1 ;;
esac
GH
chmod +x "$S/bin/gh"
o="$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 7 8 9)"; is "boxes owed: exit" "$?" 1
has "an unticked box: named with its pull request and state" "$o" "^unticked	#7 \(merged\)	post-merge smoke"
has "a manual box is listed too" "$o" "\[manual\] look at the page"
hasnt "a box inside a code fence is not one" "$o" "inside a code fence"
is "boxes owed: verdict" "$(verdict "$o")" "VERDICT: 2 unticked box(es)"
o="$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 8 9)"; is "all ticked, and an empty description: exit" "$?" 0
PATH="$S/bin:$PATH" python3 "$C" boxes o/r 99 >/dev/null 2>&1; is "a pull request gh cannot read: exit" "$?" 3
o="$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 10 2>/dev/null)"; is "an answer from gh that is not JSON: exit" "$?" 3; has "an answer from gh that is not JSON: a verdict line" "$o" "^VERDICT: error"

# --- ledger
printf '%s\n' "- [x] parked the release (done)" "- [ ] the migration is PARKED until the vendor answers" "open the file and read it" "carried: the flaky test" "nothing here" "UNVERIFIED: the rate limit" > "$S/ledger.md"
o="$(python3 "$C" ledger "$S/ledger.md")"; is "ledger: exit" "$?" 0
is "ledger: verdict" "$(verdict "$o")" "VERDICT: 4 line(s) to read"
has "a marked line carries its file and line" "$o" "^$S/ledger.md:2	"
hasnt "a ticked box is skipped" "$o" "ledger.md:1	"
python3 "$C" ledger "$S/no-such-file" >/dev/null 2>&1; is "a missing ledger: exit" "$?" 3

# --- processes and stop
mkdir "$S/work" "$S/elsewhere"
(cd "$S/work" && exec sleep 300) & in_dir=$!; started="$started $in_dir"
python3 -c 'import time; time.sleep(301)' "$S/work/a-file-named-in-the-command" & by_cmd=$!; started="$started $by_cmd"
(cd "$S/elsewhere" && exec sleep 302) & other=$!; started="$started $other"
sleep 0.5
o="$(python3 "$C" processes "$S/work")"; is "processes running: exit" "$?" 1
has "a process whose directory is under the folder" "$o" "^$in_dir	.*	cwd	"
has "a process that names the folder in its command" "$o" "^$by_cmd	.*	command	"
hasnt "a process elsewhere is not listed" "$o" "^$other	"
hasnt "this test's own shell is not listed" "$o" "^$$	"
o2="$(python3 "$C" processes --descendants-of $$ "$S/work")"; has "a descendant of the given pid" "$o2" "^$other	.*descendant"
hasnt "the given pid's own line of ancestors is not listed" "$o2" "^$PPID	"
start="$(awk -F'\t' -v p="$in_dir" '$1 == p {print $2}' <<<"$o")"
o="$(python3 "$C" stop "$in_dir" "Mon Jan  1 00:00:00 2001")"; is "stop with another start time: exit" "$?" 1
has "stop with another start time: refused" "$o" "^VERDICT: refused .*reused"
is "stop with another start time: still alive" "$(kill -0 "$in_dir" 2>/dev/null && echo yes || echo no)" yes
o="$(python3 "$C" stop $$ "anything")"; is "stop this shell: exit" "$?" 1; has "stop this shell: refused" "$o" "^VERDICT: refused .*ancestors"
o="$(python3 "$C" stop "$in_dir" "$start")"; is "stop with the printed start time: exit" "$?" 0
is "stop with the printed start time: verdict" "$(verdict "$o")" "VERDICT: stopped (pid $in_dir)"
wait "$in_dir" 2>/dev/null
is "the others were left alone" "$(kill -0 "$by_cmd" 2>/dev/null && kill -0 "$other" 2>/dev/null && echo yes || echo no)" yes
o="$(python3 "$C" stop "$in_dir" "$start")"; is "stop a pid that has gone: exit" "$?" 0; has "stop a pid that has gone: said so" "$o" "^VERDICT: gone"
kill "$by_cmd" "$other"; wait "$by_cmd" "$other" 2>/dev/null
o="$(python3 "$C" processes "$S/work")"; is "none left: exit" "$?" 0; is "none left: verdict" "$(verdict "$o")" "VERDICT: clean"
python3 "$C" processes "$S/no-such-dir" >/dev/null 2>&1; is "a folder that does not exist: exit" "$?" 3
python3 "$C" processes >/dev/null 2>&1; is "no folder and no pid: exit" "$?" 3

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
