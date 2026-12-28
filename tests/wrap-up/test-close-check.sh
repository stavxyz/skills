#!/usr/bin/env bash
# test-close-check.sh: tests skills/wrap-up/close-check.py.
#
# Usage: tests/wrap-up/test-close-check.sh
# Exit 0 if every case passes. It works in scratch repositories and on
# processes it starts itself, reaches no network (gh is a stub on PATH), and
# stops every process it starts, on an interrupt too. Scratch directories are
# left under the system temp folder, readable again if it locked one.

set -uo pipefail
# Under a git hook these would point this test's git commands at the caller's repository.
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/skills/wrap-up/close-check.py"
PY="$(python3 -c 'import sys; print(sys.executable)')"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then fail=$((fail + 1)); echo "FAIL: $1 (a line matches [$3])"; else pass=$((pass + 1)); fi; }
verdict() { tail -n 1 <<<"$1"; }
started_at() { LC_ALL=C ps -o lstart= -p "$1" | xargs; }   # as `processes` prints it: single spaces
S="$(mktemp -d "${TMPDIR:-/tmp}/close-check-test.XXXXXX")" && S="$(cd "$S" && pwd -P)"
started=""
# shellcheck disable=SC2154  # p is the trap's own loop variable
trap 'for p in $started; do kill -KILL "$p" 2>/dev/null; done; chmod 700 "$S/sec/locked" 2>/dev/null; chmod 600 "$S/sec/sealed.txt" 2>/dev/null' EXIT
g() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c protocol.file.allow=always "$@"; }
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
git -C "$S/repo" config status.showUntrackedFiles no
o="$(python3 "$C" unpushed "$S/repo")"; has "an untracked file that the repository's own status setting hides" "$o" "^uncommitted	.*1 path"
git -C "$S/repo" config --unset status.showUntrackedFiles
sleep 1; touch "$S/repo/a.txt"   # a changed timestamp is what makes git want to refresh the index
before="$(cksum < "$S/repo/.git/index")"; python3 "$C" unpushed "$S/repo" >/dev/null; is "the index file is not rewritten" "$(cksum < "$S/repo/.git/index")" "$before"
g -C "$S/repo" add -A; g -C "$S/repo" stash -q
o="$(python3 "$C" unpushed "$S/repo")"; is "a stash: exit" "$?" 1; has "a stash: named" "$o" "^stash	.*1 stash"
g -C "$S/repo" stash pop -q; g -C "$S/repo" reset -q --hard
loose="$(g -C "$S/repo" commit-tree 'HEAD^{tree}' -p HEAD -m kept-aside)"
git -C "$S/repo" update-ref refs/rescue/aside "$loose"
o="$(python3 "$C" unpushed "$S/repo")"; is "a commit held only by a rescue ref: exit" "$?" 1; has "a commit held only by a rescue ref: named" "$o" "^unpushed	.*	refs/rescue/aside	1 commit"
git -C "$S/repo" update-ref -d refs/rescue/aside; git -C "$S/repo" tag kept "$loose"
o="$(python3 "$C" unpushed "$S/repo")"; is "a commit held only by a local tag: exit" "$?" 1; has "a commit held only by a local tag: named, with what a tag's line cannot tell" "$o" "	refs/tags/kept	1 commit\(s\) on no remote branch; a tag pushed by itself"
git -C "$S/repo" tag -d kept >/dev/null; git -C "$S/repo" update-ref refs/prefetch/remotes/origin/x "$loose"
o="$(python3 "$C" unpushed "$S/repo")"; is "git maintenance's own copy of a remote is not local work" "$(verdict "$o")" "VERDICT: clean"
git -C "$S/repo" update-ref -d refs/prefetch/remotes/origin/x
git -C "$S/repo" worktree add -q -b side "$S/side" main
commit "$S/side" three b.txt
o="$(python3 "$C" unpushed "$S/repo")"; is "a commit in another worktree: exit" "$?" 1; has "a commit in another worktree: named" "$o" "branch side	1 commit"
echo y >> "$S/side/b.txt"
o="$(python3 "$C" unpushed "$S/repo")"; has "a dirty other worktree: named" "$o" "^uncommitted	$S/side	side"
is "a repository given twice, by two of its worktrees, is read once" "$(verdict "$(python3 "$C" unpushed "$S/repo" "$S/side")")" "$(verdict "$o")"
g -C "$S/side" checkout -q -- b.txt
git -C "$S/side" checkout -q --detach; commit "$S/side" four b.txt
o="$(python3 "$C" unpushed "$S/repo")"; has "a detached HEAD ahead of every branch: named" "$o" "^unpushed	$S/side	detached HEAD	1 commit"
git -C "$S/side" checkout -q side
git -C "$S/repo" worktree add -q -b strayed "$S/strayed" main; mv "$S/strayed" "$S/strayed.moved"
o="$(python3 "$C" unpushed "$S/repo")"; is "a worktree whose folder is gone: exit" "$?" 1
has "a worktree whose folder is gone: named" "$o" "^missing worktree	$S/strayed	strayed"
has "a worktree whose folder is gone: the rest is still read" "$o" "branch side	1 commit"
o="$(python3 "$C" branches "$S/repo" origin/main strayed)"; has "a branch whose worktree folder is gone: keep" "$o" "^keep	strayed	its worktree folder"
git -C "$S/repo" worktree prune; git -C "$S/repo" branch -q -D strayed
git init -q "$S/lonely"; git -C "$S/lonely" symbolic-ref HEAD refs/heads/main; mkdir "$S/lonely/docs"; commit "$S/lonely" one docs/a.txt; git -C "$S/lonely" branch docs
o="$(python3 "$C" unpushed "$S/repo" "$S/lonely")"; is "a branch named like a folder: exit" "$?" 1
has "a repository with no remote: said so" "$o" "$S/lonely.*has no remote"
has "a branch named like a folder: read as a branch" "$o" "$S/lonely	branch docs	"
git clone -q --bare "$S/remote.git" "$S/bare.git"; git -C "$S/bare.git" worktree add -q "$S/bare-wt" main 2>/dev/null; echo z > "$S/bare-wt/untracked.txt"
o="$(python3 "$C" unpushed "$S/bare.git")"; is "a bare repository with a worktree: exit" "$?" 1; has "a bare repository with a worktree: its worktree is read" "$o" "^uncommitted	$S/bare-wt	"
git init -q --bare "$S/remote2.git"; git --git-dir="$S/remote2.git" symbolic-ref HEAD refs/heads/main
git init -q "$S/outer"; git -C "$S/outer" symbolic-ref HEAD refs/heads/main; commit "$S/outer" one a.txt
g -C "$S/outer" submodule --quiet add "$S/remote.git" inner 2>/dev/null; g -C "$S/outer" commit -q -m "add inner"
git -C "$S/outer" worktree add -q -b feature "$S/outer-wt" main; g -C "$S/outer-wt" submodule --quiet update --init 2>/dev/null
commit "$S/outer/inner" inner-work i.txt; g -C "$S/outer" add -A; g -C "$S/outer" commit -q -m "move inner"
git -C "$S/outer" remote add origin "$S/remote2.git"; git -C "$S/outer" push -q -u origin main
o="$(python3 "$C" unpushed "$S/outer")"; is "a commit only in a submodule, its pointer pushed: exit" "$?" 1; has "a commit only in a submodule: named" "$o" "^unpushed	$S/outer/inner	.*1 commit"
g -C "$S/outer/inner" submodule --quiet add "$S/remote.git" deep 2>/dev/null; g -C "$S/outer/inner" commit -q -m "add deep"; commit "$S/outer/inner/deep" deep-work j.txt
o="$(python3 "$C" unpushed "$S/outer")"
has "a commit only in a submodule of a submodule: named" "$o" "^unpushed	$S/outer/inner/deep	.*1 commit"
has "uncommitted work in a submodule is printed under its checkout, not its git folder" "$o" "^uncommitted	$S/outer/inner	"
commit "$S/outer-wt/inner" nested-work n.txt; g -C "$S/outer-wt" add -A; g -C "$S/outer-wt" commit -q -m "move inner on the feature branch"; git -C "$S/outer-wt" push -q origin feature
o="$(python3 "$C" branches "$S/outer" origin/main feature)"; has "a pushed branch whose worktree holds a submodule with work of its own: keep" "$o" "^keep	feature	.*only on this disk in the nested repository $S/outer-wt/inner"
python3 "$C" unpushed "$S/nowhere" >/dev/null 2>&1; is "not a repository: exit" "$?" 3
o="$(python3 "$C" no-such-subcommand 2>/dev/null)"; is "an unknown subcommand: exit" "$?" 3; is "an unknown subcommand: verdict" "$(verdict "$o")" "VERDICT: error (usage)"
o="$(python3 "$C" unpushed 2>/dev/null)"; is "no argument: exit" "$?" 3; has "no argument: a verdict line all the same" "$o" "^VERDICT: error"
mkdir "$S/apart"; git init -q --separate-git-dir "$S/apart.git-folder" "$S/apart"; git -C "$S/apart" symbolic-ref HEAD refs/heads/main; commit "$S/apart" only-here a.txt
o="$(python3 "$C" unpushed "$S/apart" 2>/dev/null)"; is "a repository whose git folder is kept elsewhere: exit" "$?" 1
has "a repository whose git folder is kept elsewhere: its commit is listed under its checkout" "$o" "^unpushed	$S/apart	branch main	1 commit"

# --- branches
commit "$S/repo" five c.txt; git -C "$S/repo" push -q origin main
git -C "$S/repo" checkout -q -b topic main~1; commit "$S/repo" topic-work d.txt; tip="$(git -C "$S/repo" rev-parse HEAD)"
git -C "$S/repo" checkout -q main; g -C "$S/repo" cherry-pick "$tip" >/dev/null   # lands the patch under a new commit id, as a rebase merge does
git -C "$S/repo" push -q origin main
git -C "$S/repo" branch local-only main; git -C "$S/repo" checkout -q local-only; commit "$S/repo" only-here e.txt; git -C "$S/repo" checkout -q main
git -C "$S/repo" branch pushed main; git -C "$S/repo" checkout -q pushed; commit "$S/repo" pushed-work f.txt; git -C "$S/repo" push -q origin pushed; git -C "$S/repo" checkout -q main
git -C "$S/repo" checkout -q -b merged-in main~1; g -C "$S/repo" merge -q --no-ff --no-commit main >/dev/null 2>&1; echo own > "$S/repo/in-the-merge.txt"; g -C "$S/repo" add -A; g -C "$S/repo" commit -q -m "a merge with a change of its own"; git -C "$S/repo" checkout -q main
git -C "$S/repo" checkout -q -b v2 main 2>/dev/null; commit "$S/repo" v2-work g.txt; git -C "$S/repo" checkout -q main; git -C "$S/repo" tag v2 main
git -C "$S/repo" branch respaced main
printf 'if x:\n    z()\n' > "$S/repo/w.py"; g -C "$S/repo" add -A; g -C "$S/repo" commit -q -m "z inside the if"; git -C "$S/repo" push -q origin main
git -C "$S/repo" checkout -q respaced; printf 'if x:\nz()\n' > "$S/repo/w.py"; g -C "$S/repo" add -A; g -C "$S/repo" commit -q -m "z outside the if"; git -C "$S/repo" checkout -q main
git -C "$S/repo" worktree add -q -b with-ignored "$S/with-ignored" main; echo "local.env" >> "$S/repo/.git/info/exclude"; echo k > "$S/with-ignored/local.env"
o="$(python3 "$C" branches "$S/repo" origin/main topic local-only pushed side merged-in v2 with-ignored nosuch 2>/dev/null)"; is "branches: exit" "$?" 0
has "landed under another commit id: removable" "$o" "^removable	topic	all commits on origin/main"
is "git's own merged test would have kept it" "$(git -C "$S/repo" branch --merged origin/main | grep -c ' topic$')" 0
has "commits nowhere else: keep" "$o" "^keep	local-only	1 commit\(s\) not on origin/main by patch"
has "head on a remote: removable" "$o" "^removable	pushed	head is on a remote"
has "checked out with unpushed work: keep" "$o" "^keep	side	"
has "its only new work is inside a merge commit: keep" "$o" "^keep	merged-in	1 merge commit"
has "a tag of the same name sits on the base: the branch is what is read" "$o" "^keep	v2	1 commit"
has "ignored files in its worktree: counted on the line" "$o" "^removable	with-ignored	.*1 ignored path"
has "no such branch: keep" "$o" "^keep	nosuch	no such local branch"
is "branches: verdict" "$(verdict "$o")" "VERDICT: 3 removable, 5 to keep"
o="$(python3 "$C" branches "$S/repo" origin/main respaced)"; has "a commit that differs from a landed one only in indentation: keep" "$o" "^keep	respaced	1 commit"
is "git cherry would have called it landed" "$(git -C "$S/repo" cherry origin/main respaced | grep -c '^+')" 0
o="$(python3 "$C" branches "$S/repo" origin/main main)"; has "the branch checked out in the main worktree: keep" "$o" "^keep	main	it is checked out in the repository's main worktree"
first="$(git -C "$S/repo" rev-list --max-parents=0 main)"; git -C "$S/repo" worktree add -q -b midway "$S/midway" "$first"; commit "$S/midway" clash a.txt; git -C "$S/midway" push -q origin midway
g -C "$S/midway" rebase main >/dev/null 2>&1
o="$(python3 "$C" branches "$S/repo" origin/main midway)"; has "a pushed branch stopped in the middle of a rebase: keep" "$o" "^keep	midway	it is in the middle of a rebase"
git -C "$S/side" push -q origin side; echo z >> "$S/side/b.txt"
o="$(python3 "$C" branches "$S/repo" origin/main side)"; has "pushed but dirty where it is checked out: keep" "$o" "^keep	side	1 uncommitted path"
git -C "$S/repo" worktree add -q -b hunt "$S/hunt" main; git -C "$S/hunt" push -q origin hunt
git -C "$S/hunt" bisect start >/dev/null 2>&1; git -C "$S/hunt" bisect bad >/dev/null 2>&1; git -C "$S/hunt" bisect good "$first" >/dev/null 2>&1
o="$(python3 "$C" branches "$S/repo" origin/main hunt)"; has "a pushed branch stopped in the middle of a bisect: keep" "$o" "^keep	hunt	it is in the middle of a bisect"
is "nothing was removed" "$(git -C "$S/repo" for-each-ref refs/heads | wc -l | tr -d ' ')" 11
python3 "$C" branches "$S/repo" origin/nosuch topic >/dev/null 2>&1; is "an unknown base: exit" "$?" 3
o="$(python3 "$C" branches "$S/repo" local-only topic 2>/dev/null)"; is "a base that is on no remote: exit" "$?" 3; has "a base that is on no remote: said so" "$o" "^VERDICT: error .*on no remote"

# --- branches: what the comparison of patches must not be fooled by
pid="$S/pid"; git init -q --bare "$S/pid.git"; git init -q "$pid"; git -C "$pid" symbolic-ref HEAD refs/heads/main; git -C "$pid" config core.autocrlf false
printf 'cafe\n' > "$pid/l.txt"; printf 'a\n' > "$pid/e.txt"; echo a > "$pid/r.txt"; mkdir "$pid/sub" "$pid/inner"; echo i > "$pid/inner/i.txt"; g -C "$pid" add -A
# A gitlink with no repository behind it: enough for a commit that moves a submodule's pointer.
g -C "$pid" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub; g -C "$pid" commit -q -m base
git -C "$pid" remote add origin "$S/pid.git"; git -C "$pid" push -q origin main
for b in colour pointer pointer-landed latin crlf empty bigger newline one-file renamed; do git -C "$pid" branch "$b" main; done
git -C "$pid" checkout -q colour; commit "$pid" colour-work c.txt
git -C "$pid" checkout -q pointer; g -C "$pid" update-index --cacheinfo 160000,2222222222222222222222222222222222222222,sub; g -C "$pid" commit -q -m "move the pointer"
git -C "$pid" checkout -q pointer-landed; g -C "$pid" update-index --cacheinfo 160000,3333333333333333333333333333333333333333,sub; g -C "$pid" commit -q -m "move the pointer elsewhere"; moved="$(git -C "$pid" rev-parse HEAD)"
git -C "$pid" checkout -q latin; printf 'caf\351\n' > "$pid/l.txt"; g -C "$pid" commit -q -am "one byte that is not UTF-8"
git -C "$pid" checkout -q crlf; printf 'a\nb\r\n' > "$pid/e.txt"; g -C "$pid" commit -q -am "a line that ends in a carriage return"
git -C "$pid" checkout -q empty; g -C "$pid" commit -q --allow-empty -m "a message and no change"
git -C "$pid" checkout -q bigger; commit "$pid" bigger-work big.txt
git -C "$pid" checkout -q newline; echo n > "$pid/$(printf 'two\nlines.txt')"; g -C "$pid" add -A; g -C "$pid" commit -q -m "a file name with a newline in it"; named="$(git -C "$pid" rev-parse HEAD)"
git -C "$pid" checkout -q one-file; commit "$pid" one-file-work o.txt; single="$(git -C "$pid" rev-parse HEAD)"
git -C "$pid" checkout -q renamed; git -C "$pid" mv r.txt r2.txt; g -C "$pid" commit -q -m "a rename"; renamed="$(git -C "$pid" rev-parse HEAD)"
git -C "$pid" checkout -q main
echo b >> "$pid/r.txt"; g -C "$pid" commit -q -am "the file changes before its rename lands"; g -C "$pid" cherry-pick "$renamed" >/dev/null; g -C "$pid" cherry-pick "$single" >/dev/null
printf 'caf\350\n' > "$pid/l.txt"; g -C "$pid" commit -q -am "another byte that is not UTF-8"
printf 'a\nb\n' > "$pid/e.txt"; g -C "$pid" commit -q -am "the same line, ending in a newline alone"
echo bigger-work >> "$pid/big.txt"; echo more > "$pid/other.txt"; g -C "$pid" add -A; g -C "$pid" commit -q -m "the same change, and one to another file"
g -C "$pid" cherry-pick "$named" >/dev/null; g -C "$pid" cherry-pick "$moved" >/dev/null
git -C "$pid" push -q origin main
o="$(python3 "$C" branches "$pid" origin/main latin crlf empty bigger newline)"
has "a commit one byte away from a landed one, where neither byte is UTF-8: keep" "$o" "^keep	latin	1 commit"
has "a commit that differs from a landed one only in a carriage return: keep" "$o" "^keep	crlf	1 commit"
has "a commit with a message and no change has no patch to find: keep" "$o" "^keep	empty	1 commit"
has "a landed commit that also changed another file is another patch: keep" "$o" "^keep	bigger	1 commit"
has "a landed commit to a file whose name holds a newline: removable" "$o" "^removable	newline	all commits on origin/main"
o="$(python3 "$C" branches "$pid/inner" origin/main one-file)"; has "the repository given as one of its subfolders: a landed commit is still removable" "$o" "^removable	one-file	"
git -C "$pid" config log.follow true; o="$(python3 "$C" branches "$pid" origin/main one-file 2>&1)"; git -C "$pid" config --unset log.follow
has "log.follow set in the user's git configuration: a landed commit to one file is still removable" "$o" "^removable	one-file	"
git -C "$pid" config diff.renames false; o="$(python3 "$C" branches "$pid" origin/main renamed)"; git -C "$pid" config --unset diff.renames
has "rename detection turned off in the user's git configuration: a landed rename is still removable" "$o" "^removable	renamed	"
git -C "$pid" config color.ui always; o="$(python3 "$C" branches "$pid" origin/main colour newline)"; git -C "$pid" config --unset color.ui
has "colour forced on in the user's git configuration: a commit nowhere else is still keep" "$o" "^keep	colour	1 commit"
has "colour forced on in the user's git configuration: a landed commit is still removable" "$o" "^removable	newline	"
git -C "$pid" config diff.ignoreSubmodules all; o="$(python3 "$C" branches "$pid" origin/main pointer pointer-landed)"; git -C "$pid" config --unset diff.ignoreSubmodules
has "submodules ignored in the user's git configuration: a commit that only moves a pointer is still keep" "$o" "^keep	pointer	1 commit"
has "submodules ignored in the user's git configuration: a landed pointer move is still removable" "$o" "^removable	pointer-landed	"
git -C "$pid" config diff.submodule log; o="$(python3 "$C" branches "$pid" origin/main pointer-landed)"; git -C "$pid" config --unset diff.submodule
has "a submodule's change shown as a log in the user's git configuration: a landed pointer move is still removable" "$o" "^removable	pointer-landed	"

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
  11) cat <<'J'
{"state":"OPEN","body":"1. [ ] numbered with a dot\n2) [ ] numbered with a bracket\n````\n```\n- [ ] inside a four-tick fence\n````\n```a``` is a code span, not a fence\n- [ ] after the code span\n  - [ ] an indented box\n<!--\n- [ ] inside a comment\n-->\n- [ ] after the comment\nA sentence that mentions `<!--` and one that has a bare <!-- in it.\n\n- [ ] after a comment marker inside a sentence\n  <!--\n  - [ ] inside an indented comment\n  -->\n- <!-- a comment that opens after a list marker\n- [ ] under a list marker's comment\n-->\n"}
J
  ;;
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
o="$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 11)"
has "a numbered box, with a dot" "$o" "	numbered with a dot"; has "a numbered box, with a bracket" "$o" "	numbered with a bracket"
hasnt "a three-tick line does not close a four-tick fence" "$o" "four-tick"
has "a code span that starts a line opens no fence" "$o" "	after the code span"
hasnt "a box inside an HTML comment is not one" "$o" "inside a comment"; has "a box after the comment is one" "$o" "	after the comment"
has "an indented box" "$o" "	an indented box"
has "a comment marker inside a sentence hides nothing" "$o" "	after a comment marker inside a sentence"
hasnt "a box inside an indented comment is not one" "$o" "inside an indented comment"
has "a comment that opens after a list marker is not taken for one: the box is listed" "$o" "	under a list marker's comment"
is "the harder description: verdict" "$(verdict "$o")" "VERDICT: 7 unticked box(es)"
PATH="$S/bin:$PATH" python3 "$C" boxes o/r 99 >/dev/null 2>&1; is "a pull request gh cannot read: exit" "$?" 3
o="$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 10 2>/dev/null)"; is "an answer from gh that is not JSON: exit" "$?" 3; has "an answer from gh that is not JSON: a verdict line" "$o" "^VERDICT: error"

# --- ledger
printf '%s\n' "- [x] parked the release (done)" "- [ ] the migration is PARKED until the vendor answers" "open the file and read it" "carried: the flaky test" "nothing here" "UNVERIFIED: the rate limit" \
  "1. [x] parked, and ticked in a numbered list" "later: the dashboard" "deferred until March" "TODO write the runbook" "- [ ] push the branch" "the opening of the store" "blocked on the vendor" > "$S/ledger.md"
o="$(python3 "$C" ledger "$S/ledger.md")"; is "ledger: exit" "$?" 0
is "ledger: verdict" "$(verdict "$o")" "VERDICT: 9 line(s) to read"
has "an unticked box is an open line" "$o" "ledger.md:11	"; hasnt "a mark is a whole word" "$o" "ledger.md:12	"; has "blocked is a mark" "$o" "ledger.md:13	"
has "a marked line carries its file and line" "$o" "^$S/ledger.md:2	"
hasnt "a ticked box is skipped" "$o" "ledger.md:1	"; hasnt "a ticked box in a numbered list is skipped" "$o" "ledger.md:7	"
has "later is a mark" "$o" "ledger.md:8	"; has "deferred is a mark" "$o" "ledger.md:9	"; has "todo is a mark" "$o" "ledger.md:10	"
python3 "$C" ledger "$S/no-such-file" >/dev/null 2>&1; is "a missing ledger: exit" "$?" 3

# --- secrets (the token-shaped values are built here, so that this file holds none)
mkdir -p "$S/sec/project"; token="gh""p_$(printf 'a%.0s' $(seq 1 36))"
echo "A=1" > "$S/sec/.env"; echo "A=" > "$S/sec/.env.example"; echo "ssh-ed25519 AAAA" > "$S/sec/id_ed25519.pub"; echo "nothing to see" > "$S/sec/plain.txt"
printf '%s\n' "-----BEGIN RSA PRIV""ATE KEY-----" "abc" > "$S/sec/notes.txt"; echo "export GH=$token" > "$S/sec/setup.sh"
echo "x" > "$S/sec/Credentials"; { head -c 1100000 /dev/zero | tr '\0' 'a'; echo " $token"; } > "$S/sec/big.log"
{ head -c 1048555 /dev/zero | tr '\0' 'a'; echo " $token"; } > "$S/sec/edge.log"   # the token lies across the first megabyte's end
mkdir "$S/sec/locked"; echo "A=1" > "$S/sec/locked/.env"; chmod 000 "$S/sec/locked"
echo "-----BEGIN CERTIFICATE-----" > "$S/sec/cacert.pem"; echo "A=1" > "$S/outside.key"; ln -s "$S/outside.key" "$S/sec/linked.key"; mkfifo "$S/sec/pipe.key"; echo x > "$S/sec/sealed.txt"; chmod 000 "$S/sec/sealed.txt"
git init -q "$S/sec/project"; mkdir "$S/sec/project/deep"; echo "fixture" > "$S/sec/project/deep/fixture.key"; echo "fixture" > "$S/sec/project/rooted.key"; g -C "$S/sec/project" add -A; g -C "$S/sec/project" commit -q -m fixture; echo "k" > "$S/sec/project/real.key"
as_root=0; [[ "$(id -u)" -eq 0 ]] && as_root=1   # root reads what the two locked fixtures deny everyone else
o="$(python3 "$C" secrets "$S/sec")"; is "secrets: exit" "$?" 0; is "secrets: verdict" "$(verdict "$o")" "VERDICT: $((9 - as_root)) file(s) or folder(s) to read"
chmod 700 "$S/sec/locked"; chmod 600 "$S/sec/sealed.txt"
has "a name is matched whatever its case" "$o" "$S/sec/Credentials	its name"
has "a token past the first megabyte of a file" "$o" "$S/sec/big.log	a GitHub token prefix"
has "a token that lies across the end of the first megabyte" "$o" "$S/sec/edge.log	a GitHub token prefix"
if [[ "$as_root" -eq 0 ]]; then has "a folder that could not be listed is said, not skipped" "$o" "^unreadable	$S/sec/locked	"; else echo "skipped as root: a folder that could not be listed"; fi
hasnt "a tracked file in a subfolder of a repository is skipped" "$o" "fixture.key"
has "a file named like a secret" "$o" "^secret-shaped	$S/sec/.env	its name"
has "a private-key header inside a plainly named file" "$o" "$S/sec/notes.txt	a private-key header"
has "a token prefix inside a script" "$o" "$S/sec/setup.sh	a GitHub token prefix"
has "an untracked key inside a repository" "$o" "$S/sec/project/real.key	its name"
hasnt "a file that git tracks is skipped" "$o" "rooted.key"; hasnt "a certificate is not a secret" "$o" "cacert.pem"
hasnt "a symbolic link is not followed" "$o" "linked.key"; hasnt "a named pipe is not opened" "$o" "pipe.key"
if [[ "$as_root" -eq 0 ]]; then has "a file that cannot be read is said" "$o" "$S/sec/sealed.txt	it could not be read"; else echo "skipped as root: a file that cannot be read"; fi
hasnt "an example file is skipped" "$o" "\.env\.example"; hasnt "a public key is skipped" "$o" "\.pub"
hasnt "the value is never printed" "$o" "$token"
python3 "$C" secrets "$S/no-such-dir" >/dev/null 2>&1; is "secrets on a folder that does not exist: exit" "$?" 3

# --- processes and stop
mkdir -p "$S/work/sub" "$S/work2" "$S/elsewhere"; ln -s "$S/work" "$S/link"
(cd "$S/work" && exec sleep 300) & in_dir=$!; started="$started $in_dir"
(cd "$S/work/sub" && exec sleep 305) & in_sub=$!; started="$started $in_sub"
(cd "$S/work2" && exec sleep 306) & in_work2=$!; started="$started $in_work2"
python3 -c 'import time; time.sleep(301)' "$S/work/a-file-named-in-the-command" & by_cmd=$!; started="$started $by_cmd"
python3 -c 'import time; time.sleep(307)' "$S/work2/a-file" & by_cmd2=$!; started="$started $by_cmd2"
python3 -c 'import time; time.sleep(308)' "$S/link/a-file" & by_link=$!; started="$started $by_link"
python3 -c 'import time; time.sleep(309)' "ls $S/work; echo" & by_cmd3=$!; started="$started $by_cmd3"
python3 -c 'import time; time.sleep(310)' "/srv$S/work/a-file" & by_cmd4=$!; started="$started $by_cmd4"
python3 -c 'import time; time.sleep(311)' "-C$S/work" & glued=$!; started="$started $glued"
python3 -c 'import time; time.sleep(312)' "file://$S/work/page.html" & by_url=$!; started="$started $by_url"
(cd "$S/elsewhere" && exec sleep 302) & other=$!; started="$started $other"
bash -c 'sleep 303 & wait' & parent=$!; started="$started $parent"
# Its parent exits at once, so it is left with none. It writes its own pid: a search by command line could find another process.
(cd "$S/work" && exec sh -c 'echo $$ > "$0"; exec sleep 304' "$S/orphan.pid" >/dev/null 2>&1 &)
for _ in $(seq 1 50); do [[ -s "$S/orphan.pid" ]] && break; sleep 0.3; done; sleep 0.3
grandchild="$(pgrep -P "$parent" | head -n 1)"; orphan="$(cat "$S/orphan.pid")"; started="$started $grandchild $orphan"
o="$(python3 "$C" processes "$S/work")"; is "processes running: exit" "$?" 1
has "a process whose directory is the folder" "$o" "^$in_dir	.*	cwd	"
has "a process whose directory is under the folder" "$o" "^$in_sub	.*	cwd	"
has "a process that names the folder in its command" "$o" "^$by_cmd	.*	command	"
has "a process left with no parent is marked" "$o" "^$orphan	.*	ppid 1 orphan	"
hasnt "a process in a folder whose name only starts the same" "$o" "^$in_work2	"
hasnt "a process that names a folder whose name only starts the same" "$o" "^$by_cmd2	"
has "a command that names the folder just before a semicolon" "$o" "^$by_cmd3	.*	command	"
hasnt "a process that names a longer path that ends the same" "$o" "^$by_cmd4	"
has "a command that glues the folder to a one-letter option" "$o" "^$glued	.*	command	"
has "a command that names the folder in a file URL" "$o" "^$by_url	.*	command	"
hasnt "a process elsewhere is not listed" "$o" "^$other	"
o2="$(bash -c 'cd "$1" && python3 "$0" processes "$1"; exit 0' "$C" "$S/work")"; hasnt "the shell that ran it, standing in the folder and naming it, is not listed" "$o2" "bash -c cd "
has "and the others still are" "$o2" "^$in_dir	"
start="$(awk -F'\t' -v p="$in_dir" '$1 == p {print $2}' <<<"$o")"
mkdir "$S/c-only"; printf '%s\n' '#!/bin/sh' '[ "$LC_ALL" = C ] || { echo "ps: asked in a locale other than C" >&2; exit 1; }' "exec \"$(command -v ps)\" \"\$@\"" > "$S/c-only/ps"; chmod +x "$S/c-only/ps"
o="$(LC_ALL=en_US.UTF-8 PATH="$S/c-only:$PATH" python3 "$C" processes "$S/work" 2>/dev/null)"; is "ps is asked for its dates in the C locale, whatever the caller's" "$(awk -F'\t' -v p="$in_dir" '$1 == p {print $2}' <<<"$o")" "$start"
o="$(python3 "$C" processes "$S/link")"
has "the folder given through a symlink: a command that names the real path" "$o" "^$by_cmd	.*command"
has "the folder given through a symlink: a command that names the link" "$o" "^$by_link	.*command"
has "the folder given through a symlink: a working directory" "$o" "^$in_dir	.*cwd"
o="$(python3 "$C" processes --descendants-of $$ "$S/work")"; has "a child of the given pid" "$o" "^$other	.*descendant"
has "a grandchild of the given pid" "$o" "^$grandchild	.*descendant"
o="$(bash -c 'python3 "$0" processes --descendants-of $$; exit $?' "$C")"; is "a pid with no other descendant: exit" "$?" 0; is "a pid with no other descendant: this script's own ps is not counted" "$(verdict "$o")" "VERDICT: clean"
if [[ ! -d /proc/self ]]; then
  mkdir "$S/no-lsof"; ln -s "$(command -v ps)" "$S/no-lsof/ps"
  o="$(PATH="$S/no-lsof" "$PY" "$C" processes "$S/work" 2>/dev/null)"; is "lsof missing, so working directories cannot be read: exit" "$?" 3; has "lsof missing: an error, not clean" "$o" "^VERDICT: error .*lsof"
  mkdir "$S/bad-lsof"; ln -s "$(command -v ps)" "$S/bad-lsof/ps"; printf '%s\n' '#!/bin/sh' 'echo "lsof: denied" >&2' 'exit 1' > "$S/bad-lsof/lsof"; chmod +x "$S/bad-lsof/lsof"
  o="$(PATH="$S/bad-lsof" "$PY" "$C" processes "$S/work" 2>/dev/null)"; is "lsof fails: exit" "$?" 3; has "lsof fails: an error with its words, not clean" "$o" "^VERDICT: error .*denied"
fi
o="$(python3 "$C" stop "$in_dir" "Mon Jan  1 00:00:00 2001")"; is "stop with another start time: exit" "$?" 1
has "stop with another start time: refused" "$o" "^VERDICT: refused .*reused"
is "stop with another start time: still alive" "$(kill -0 "$in_dir" 2>/dev/null && echo yes || echo no)" yes
o="$(python3 "$C" stop $$ "$(started_at $$)")"; is "stop this shell, with its true start time: exit" "$?" 1; has "stop this shell: refused" "$o" "^VERDICT: refused .*ancestors"
o="$(python3 "$C" stop "$in_dir" "$start")"; is "stop with the printed start time: exit" "$?" 0
is "stop with the printed start time: verdict" "$(verdict "$o")" "VERDICT: stopped (pid $in_dir)"
kill -KILL "$in_dir" 2>/dev/null; wait "$in_dir" 2>/dev/null   # the kill is for a failed stop, which would otherwise hang this wait
is "the others were left alone" "$(kill -0 "$by_cmd" 2>/dev/null && kill -0 "$other" 2>/dev/null && echo yes || echo no)" yes
o="$(python3 "$C" stop "$in_dir" "$start")"; is "stop a pid that has gone: exit" "$?" 0; has "stop a pid that has gone: said so" "$o" "^VERDICT: gone"
bash -c 'trap "echo term > \"$0\"; exit 0" TERM; while :; do sleep 0.2; done' "$S/term.flag" & polite=$!; started="$started $polite"
bash -c 'trap "" TERM; while :; do sleep 0.2; done' & deaf=$!; started="$started $deaf"; sleep 0.5
polite_start="$(started_at "$polite")"
o="$(python3 "$C" stop "$polite" "${polite_start/ /   }")"; is "a start time with extra spaces is the same start time" "$(verdict "$o")" "VERDICT: stopped (pid $polite)"
is "the signal sent is the one a process can catch" "$(cat "$S/term.flag" 2>/dev/null)" term
o="$(python3 "$C" stop "$deaf" "$(started_at "$deaf")")"; is "a process that ignores the signal: exit" "$?" 1; has "a process that ignores the signal: still running, said so" "$o" "^VERDICT: still running"
is "a process that ignores the signal: nothing stronger was sent" "$(kill -0 "$deaf" 2>/dev/null && echo yes || echo no)" yes
python3 -c 'import subprocess, sys, time; p = subprocess.Popen(["true"]); open(sys.argv[1], "w").write(str(p.pid)); time.sleep(60)' "$S/zombie.pid" & keeper=$!; started="$started $keeper"
for _ in $(seq 1 50); do [[ -s "$S/zombie.pid" ]] && break; sleep 0.3; done; sleep 0.3
zombie="$(cat "$S/zombie.pid")"
o="$(python3 "$C" stop "$zombie" "anything")"; is "a process that has exited and is not yet reaped: gone" "$(verdict "$o")" "VERDICT: gone (pid $zombie is not running)"
o="$(python3 "$C" processes --descendants-of "$keeper" "$S/work")"; hasnt "a process that has exited and is not yet reaped is not listed" "$o" "^$zombie	"
o="$(python3 "$C" processes "$S/work" --descendants-of "$keeper" 2>/dev/null)"; is "the pid may be given after the folders: exit" "$?" 1; has "the pid may be given after the folders: the folder's processes are listed" "$o" "^$by_cmd	"
for error in ProcessLookupError PermissionError; do
  o="$(python3 - "$C" "$by_cmd" "$(started_at "$by_cmd")" "$error" <<'PYEOF'
import builtins, runpy, sys
m = runpy.run_path(sys.argv[1], run_name="close_check")
def refuse(pid, sig):
    raise getattr(builtins, sys.argv[4])()
m["os"].kill = refuse
print("exit", m["cmd_stop"](sys.argv[2:4]))
PYEOF
  )"
  case "$error" in
    ProcessLookupError) has "the process exits just before the signal: gone" "$o" "^VERDICT: gone"; has "the process exits just before the signal: exit" "$o" "^exit 0" ;;
    PermissionError) has "the signal is not permitted: refused" "$o" "^VERDICT: refused"; has "the signal is not permitted: exit" "$o" "^exit 1" ;;
  esac
done
# shellcheck disable=SC2086  # a list of pids
kill -KILL $started 2>/dev/null; wait 2>/dev/null
# The orphan is no child of this shell, so `wait` does not cover it: look until it has gone.
for _ in $(seq 1 50); do kill -0 "$orphan" 2>/dev/null || break; sleep 0.2; done
o="$(python3 "$C" processes "$S/work" "$S/link")"; is "none left: exit" "$?" 0; is "none left: verdict" "$(verdict "$o")" "VERDICT: clean"
python3 "$C" processes "$S/no-such-dir" >/dev/null 2>&1; is "a folder that does not exist: exit" "$?" 3
python3 "$C" processes >/dev/null 2>&1; is "no folder and no pid: exit" "$?" 3

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
