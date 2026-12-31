#!/usr/bin/env bash
# test-close-check.sh: tests skills/wrap-up/close-check.py.
#
# Usage: tests/wrap-up/test-close-check.sh
# Exit 0 if every case passes. It works in scratch repositories and on
# processes it starts itself, reaches no network (gh is a stub on PATH), and
# stops every process it starts, on an interrupt too. Scratch directories are
# left under the system temp folder, readable again if it locked one. A
# SIGKILL runs none of that: mutate-close-check.py, which stops tests that
# way, stops their processes and unlocks their folders itself. Every process
# a case starts also ends by itself, within 900 seconds, so a test that
# anything else stops that way leaves none running for good.
#
# Where there is no /proc, `processes` goes by how lsof prints a name, and
# cases here compare that with what this machine's lsof prints: run this
# file after an update of the operating system or of lsof.

set -uo pipefail
# Under a git hook these would point this test's git commands at the caller's repository.
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
# A commit starts git's maintenance in the background, which can pack a repository's loose
# objects while a case below is comparing its object files before and after a command.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false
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
trap 'for p in $started; do kill -KILL "$p" 2>/dev/null; done; chmod 700 "$S/sec/locked" "$S/NoList" "$S/NoEnter" "$S/Shut" 2>/dev/null; chmod 600 "$S/sec/sealed.txt" 2>/dev/null' EXIT
# A pid this test has waited for is free for the system to give to another process, so it leaves the list of what to kill at the end.
forget() { started=" $started "; started="${started// $1 / }"; }
# Waits until a process this test started has become the command it was started as, and gives up after a hundred looks a tenth of a
# second apart. Until then it is a copy of this shell, which has yet to enter the folder it was sent to.
settled() { local tries=0; while [[ "$(ps -o comm= -p "$1" 2>/dev/null)" == *bash && $((tries += 1)) -le 100 ]]; do sleep 0.1; done; }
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
# A submodule whose one finding is a marked file: the branch is kept, and the reason does not say that anything is only on this disk.
git init -q --bare "$S/remote3.git"; git --git-dir="$S/remote3.git" symbolic-ref HEAD refs/heads/main
git init -q "$S/holder"; git -C "$S/holder" symbolic-ref HEAD refs/heads/main; commit "$S/holder" one a.txt
g -C "$S/holder" submodule --quiet add "$S/remote.git" inner 2>/dev/null; g -C "$S/holder" commit -q -m "add inner"
git -C "$S/holder" remote add origin "$S/remote3.git"; git -C "$S/holder" push -q -u origin main
git -C "$S/holder" worktree add -q -b marked-inner "$S/holder-wt" main; g -C "$S/holder-wt" submodule --quiet update --init 2>/dev/null; git -C "$S/holder-wt" push -q origin marked-inner
o="$(python3 "$C" branches "$S/holder" origin/main marked-inner)"; has "a pushed branch whose worktree holds a submodule with nothing of its own: removable" "$o" "^removable	marked-inner	"
git -C "$S/holder-wt/inner" update-index --skip-worktree a.txt
o="$(python3 "$C" branches "$S/holder" origin/main marked-inner)"; has "a pushed branch whose worktree holds a submodule with a marked file and nothing else: keep, as something to look at" "$o" "^keep	marked-inner	1 checkout\(s\) with marked paths to look at in the nested repository $S/holder-wt/inner$"
git init -q --bare "$S/lib.git"; git --git-dir="$S/lib.git" symbolic-ref HEAD refs/heads/main; git init -q "$S/libw"; git -C "$S/libw" symbolic-ref HEAD refs/heads/main
commit "$S/libw" one a.txt; commit "$S/libw" two a.txt; git -C "$S/libw" remote add origin "$S/lib.git"; git -C "$S/libw" push -q origin main
git init -q --bare "$S/sup.git"; git init -q "$S/sup"; git -C "$S/sup" symbolic-ref HEAD refs/heads/main; commit "$S/sup" one a.txt
g -C "$S/sup" submodule --quiet add "$S/lib.git" lib 2>/dev/null; g -C "$S/sup" commit -q -m "add lib"; git -C "$S/sup" remote add origin "$S/sup.git"; git -C "$S/sup" push -q origin main
o="$(python3 "$C" unpushed "$S/sup")"; is "a checkout with a submodule, all of it pushed: exit" "$?" 0
git -C "$S/sup/lib" checkout -q --detach HEAD~1; git -C "$S/sup" config submodule.lib.ignore all
is "with submodule.lib.ignore=all, git status shows nothing of a submodule checked out at another commit" "$(git -C "$S/sup" status --porcelain)" ""
o="$(python3 "$C" unpushed "$S/sup")"; is "a submodule at another commit than the one recorded, under the setting that hides it: exit" "$?" 1
has "a submodule at another commit than the one recorded, under the setting that hides it: listed" "$o" "^uncommitted	$S/sup	"
# A nested repository in a folder whose name holds a carriage return. Git prints the name as it is. Read as text, the carriage
# return would be a line feed, the folder would not be found under that name, and its commit would be missed.
git init -q "$S/crsup"; git -C "$S/crsup" symbolic-ref HEAD refs/heads/main; commit "$S/crsup" base a.txt
crsub="$S/crsup/odd"$'\r'"name"; git init -q "$crsub"; git -C "$crsub" symbolic-ref HEAD refs/heads/main; commit "$crsub" only-here f.txt
g -C "$S/crsup" add -A 2>/dev/null; g -C "$S/crsup" commit -q -m "a clone, committed with no .gitmodules entry"
git init -q --bare "$S/crsup.git"; git -C "$S/crsup" remote add origin "$S/crsup.git"; git -C "$S/crsup" push -q origin main
is "git status calls the checkout that holds such a nested repository clean" "$(git -C "$S/crsup" status --porcelain)" ""
o="$(python3 "$C" unpushed "$S/crsup")"; is "a commit only in a nested repository whose folder's name holds a carriage return: exit" "$?" 1
is "a commit only in a nested repository whose folder's name holds a carriage return: named, on one line, with a ? for the carriage return" "$o" "$(printf 'unpushed\t%s\tbranch main\t1 commit(s) on no remote (this repository has no remote)\nVERDICT: 1 item(s) only on this disk' "$S/crsup/odd?name")"
# A branch's name holds no line feed, and may hold a character that Python's splitlines() also breaks a line at: the branch is read whole.
long="$(printf 'two\342\200\250halves')"; git -C "$S/crsup" checkout -q -b "$long"; commit "$S/crsup" more a.txt
o="$(python3 "$C" unpushed "$S/crsup")"; has "a branch whose name holds U+2028, with a commit on no remote: listed under its whole name" "$o" "^unpushed	$S/crsup	branch $long	1 commit\(s\) on no remote$"
# A ref's name holds no control character below U+0080. It may hold one of U+0080 to U+009F, which a terminal can act on as it does
# on an escape character: it is printed as a ? like the others.
c1="$(printf 'red\302\23331m')"; git -C "$S/crsup" branch "$c1"
o="$(python3 "$C" unpushed "$S/crsup")"; has "a branch whose name holds the control character U+009B: listed, with a ? for it" "$o" "^unpushed	$S/crsup	branch red\?31m	1 commit\(s\) on no remote$"
git -C "$S/crsup" branch -q -D "$c1"
# The same holds for a file's name where the checkout prints names as they are, and for a stash's line, which names its branch: each
# is one line of what git prints.
git -C "$S/crsup" config core.quotePath false; echo new > "$S/crsup/$long"
o="$(python3 "$C" unpushed "$S/crsup")"; has "an uncommitted file whose name holds U+2028, in a checkout that prints names as they are: one path" "$o" "^uncommitted	$S/crsup	$long	1 path\(s\)$"
g -C "$S/crsup" stash push -q -u -m "$long"
o="$(python3 "$C" unpushed "$S/crsup")"; has "a stash whose line holds U+2028: one stash" "$o" "^stash	$S/crsup	-	1 stash\(es\)$"
g -C "$S/crsup" stash drop -q; git -C "$S/crsup" config --unset core.quotePath
# A name with a byte that is no text, as a stand-in git lists it: the line is printed with a ? for the byte, and the script does not end
# in an error of Python's in the middle of its answer.
mkdir "$S/latin-bin"
printf '%s\n' '#!/bin/sh' 'case " $* " in *" for-each-ref "*) printf "refs/heads/caf\351\t%s\tcommit\t\t\n" "$('"\"$(command -v git)\""' -C "$TIP_OF" rev-parse HEAD)"; exit 0;; esac' "exec \"$(command -v git)\" \"\$@\"" > "$S/latin-bin/git"; chmod +x "$S/latin-bin/git"
git init -q "$S/latin-repo"; git -C "$S/latin-repo" symbolic-ref HEAD refs/heads/main; commit "$S/latin-repo" base a.txt
o="$(TIP_OF="$S/latin-repo" PATH="$S/latin-bin:$PATH" python3 "$C" unpushed "$S/latin-repo" 2>&1)"; is "a branch whose name holds a byte that is not UTF-8: exit" "$?" 1
has "a branch whose name holds a byte that is not UTF-8: listed, with a ? for the byte" "$o" "^unpushed	$S/latin-repo	branch caf\?	1 commit\(s\) on no remote \(this repository has no remote\)$"
hasnt "a branch whose name holds a byte that is not UTF-8: no error of Python's" "$o" "Traceback|UnicodeEncodeError"
python3 "$C" unpushed "$S/nowhere" >/dev/null 2>&1; is "not a repository: exit" "$?" 3
o="$(python3 "$C" no-such-subcommand 2>/dev/null)"; is "an unknown subcommand: exit" "$?" 3; is "an unknown subcommand: verdict" "$(verdict "$o")" "VERDICT: error (usage)"
o="$(python3 "$C" unpushed 2>/dev/null)"; is "no argument: exit" "$?" 3; has "no argument: a verdict line all the same" "$o" "^VERDICT: error"
mkdir "$S/apart"; git init -q --separate-git-dir "$S/apart.git-folder" "$S/apart"; git -C "$S/apart" symbolic-ref HEAD refs/heads/main; commit "$S/apart" only-here a.txt
o="$(python3 "$C" unpushed "$S/apart" 2>/dev/null)"; is "a repository whose git folder is kept elsewhere: exit" "$?" 1
has "a repository whose git folder is kept elsewhere: its commit is listed under its checkout" "$o" "^unpushed	$S/apart	branch main	1 commit"
git -C "$S/apart" worktree add -q -b linked "$S/apart-linked" 2>/dev/null
o="$(python3 "$C" unpushed "$S/apart-linked" 2>/dev/null)"; is "a linked worktree of such a repository, whose main checkout git cannot name: exit" "$?" 3
has "a linked worktree of such a repository: the error says to give the main checkout" "$o" "^VERDICT: error .*give the main checkout"
# The git folder's path may hold a line break: its checkout is still known for the main one.
mkdir "$S/apart2"; git init -q --separate-git-dir "$S/apart2.git"$'\n'"folder" "$S/apart2"; git -C "$S/apart2" symbolic-ref HEAD refs/heads/main; commit "$S/apart2" only-here a.txt
is "a repository whose git folder is kept elsewhere, under a path with a line break: its commit is listed under its checkout" "$(python3 "$C" unpushed "$S/apart2" 2>&1)" "$(printf 'unpushed\t%s\tbranch main\t1 commit(s) on no remote (this repository has no remote)\nVERDICT: 1 item(s) only on this disk' "$S/apart2")"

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
has "landed under another commit id: removable" "$o" "^removable	topic	origin/main has it as the branch left it, in [0-9a-f]{12}$"
is "git's own merged test would have kept it" "$(git -C "$S/repo" branch --merged origin/main | grep -c ' topic$')" 0
has "commits nowhere else: keep" "$o" "^keep	local-only	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried: its newest, and each older one that changes the same files, and its head is on no remote"
has "head on a remote: removable" "$o" "^removable	pushed	head is on a remote"
has "checked out with unpushed work: keep" "$o" "^keep	side	"
has "its only new work is inside a merge commit: keep" "$o" "^keep	merged-in	1 merge commit"
has "a tag of the same name sits on the base: the branch is what is read, in the comparison too" "$o" "^keep	v2	1 commit\(s\) of work found in none of the 1 commit\(s\) of origin/main that were tried"
has "ignored files in its worktree: counted on the line" "$o" "^removable	with-ignored	.*1 ignored path"
has "no such branch: keep" "$o" "^keep	nosuch	no such local branch"
is "branches: verdict" "$(verdict "$o")" "VERDICT: 3 removable, 5 to keep"
o="$(python3 "$C" branches "$S/repo" origin/main respaced)"; has "a commit that differs from a landed one only in indentation: keep" "$o" "^keep	respaced	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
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
# The file that names the branch a rebase or a bisect is on is read as bytes, and only the end of its line is taken off. A branch
# whose name ends in a character that Python's strip() takes off (U+2028, a no-break space) is kept like any other, and so is one
# whose name the locale reads as another name (ISO8859-1, where every byte is a character) or as no text at all (US-ASCII): read as
# text, the name matched no branch and a pushed branch read as removable, or the script ended on an error of Python's.
git init -q --bare "$S/ends.git"; git init -q "$S/ends"; git -C "$S/ends" symbolic-ref HEAD refs/heads/main
commit "$S/ends" one a.txt; commit "$S/ends" two a.txt; commit "$S/ends" three a.txt
git -C "$S/ends" remote add origin "$S/ends.git"; git -C "$S/ends" push -q origin main; ends_first="$(git -C "$S/ends" rev-list --max-parents=0 main)"
midway_in() {   # NAME FOLDER: a pushed branch NAME, checked out in FOLDER and stopped in the middle of a rebase onto main
  git -C "$S/ends" worktree add -q -b "$1" "$2" "$ends_first"; commit "$2" clash a.txt; git -C "$2" push -q origin "$1"; g -C "$2" rebase main >/dev/null 2>&1
}
tail1="$(printf 'tail\342\200\250')"; tail2="$(printf 'tail\302\240')"; accent="$(printf 'caf\303\251')"
midway_in "$tail1" "$S/ends-r1"; midway_in "$tail2" "$S/ends-r2"; midway_in "$accent" "$S/ends-r3"
is "a pushed branch whose name ends in U+2028, stopped in the middle of a rebase: keep" "$(python3 "$C" branches "$S/ends" origin/main "$tail1")" "$(printf 'keep\t%s\tit is in the middle of a rebase in %s\nVERDICT: 0 removable, 1 to keep' "$tail1" "$S/ends-r1")"
is "a pushed branch whose name ends in a no-break space, stopped in the middle of a rebase: keep" "$(python3 "$C" branches "$S/ends" origin/main "$tail2")" "$(printf 'keep\t%s\tit is in the middle of a rebase in %s\nVERDICT: 0 removable, 1 to keep' "$tail2" "$S/ends-r2")"
# Where one of the two locales is not installed, Python reads the name as UTF-8 and a case would pass without asking its question.
takes() { LC_ALL="$1" python3 -c 'import locale; locale.setlocale(locale.LC_ALL, "")' 2>/dev/null; }
if takes en_US.ISO8859-1 && takes en_US.US-ASCII; then
  o="$(LC_ALL=en_US.ISO8859-1 python3 "$C" branches "$S/ends" origin/main "$accent" 2>&1)"
  is "a pushed branch whose name the locale reads as another name, stopped in the middle of a rebase: keep, and no error of Python's" "$? $(LC_ALL=C cut -f1,3 <<<"$o" | head -n 1)" "0 keep	it is in the middle of a rebase in $S/ends-r3"
  o="$(LC_ALL=en_US.US-ASCII python3 "$C" branches "$S/ends" origin/main "$accent" 2>&1)"
  is "the same branch in a locale that takes its name for no text at all: keep, and no error of Python's" "$? $(LC_ALL=C cut -f1,3 <<<"$o" | head -n 1)" "0 keep	it is in the middle of a rebase in $S/ends-r3"
else echo "not run: 2 cases of a branch name read in another locale, for want of en_US.ISO8859-1 or en_US.US-ASCII"; fi
tail3="$(printf 'hunt\342\200\250')"; git -C "$S/ends" worktree add -q -b "$tail3" "$S/ends-b" main; git -C "$S/ends-b" push -q origin "$tail3"
git -C "$S/ends-b" bisect start >/dev/null 2>&1; git -C "$S/ends-b" bisect bad >/dev/null 2>&1; git -C "$S/ends-b" bisect good "$ends_first" >/dev/null 2>&1
is "a pushed branch whose name ends in U+2028, stopped in the middle of a bisect: keep" "$(python3 "$C" branches "$S/ends" origin/main "$tail3")" "$(printf 'keep\t%s\tit is in the middle of a bisect in %s\nVERDICT: 0 removable, 1 to keep' "$tail3" "$S/ends-b")"
# A branch may itself be named refs/heads/x. A bisect notes the short name of the branch it started on, so nothing is cut off it.
deep="refs/heads/deep"; git -C "$S/ends" worktree add -q -b "$deep" "$S/ends-d" main; git -C "$S/ends-d" push -q origin "refs/heads/$deep"
git -C "$S/ends-d" bisect start >/dev/null 2>&1; git -C "$S/ends-d" bisect bad >/dev/null 2>&1; git -C "$S/ends-d" bisect good "$ends_first" >/dev/null 2>&1
is "a pushed branch that is itself named refs/heads/deep, stopped in the middle of a bisect: keep" "$(python3 "$C" branches "$S/ends" origin/main "$deep")" "$(printf 'keep\t%s\tit is in the middle of a bisect in %s\nVERDICT: 0 removable, 1 to keep' "$deep" "$S/ends-d")"
python3 "$C" branches "$S/repo" origin/nosuch topic >/dev/null 2>&1; is "an unknown base: exit" "$?" 3
o="$(python3 "$C" branches "$S/repo" local-only topic 2>/dev/null)"; is "a base that is on no remote: exit" "$?" 3; has "a base that is on no remote: said so" "$o" "^VERDICT: error .*on no remote"
# A tracked file git is told not to look at: an edit to it shows in no status, and goes with the worktree.
for b in assumed skipped sparse; do git -C "$S/repo" worktree add -q -b "$b" "$S/$b" main; git -C "$S/$b" push -q origin "$b"; done
git -C "$S/assumed" update-index --assume-unchanged a.txt; echo "local tuning" >> "$S/assumed/a.txt"
git -C "$S/skipped" update-index --skip-worktree a.txt; echo "local tuning" >> "$S/skipped/a.txt"
git -C "$S/sparse" update-index --skip-worktree a.txt; rm "$S/sparse/a.txt"
is "git status calls the three worktrees clean" "$(git -C "$S/assumed" status --porcelain; git -C "$S/skipped" status --porcelain; git -C "$S/sparse" status --porcelain)" ""
# `marked` asks git about each marked path without its mark, and says which of these was edited.
is "SKILL.md sends an unwatched line to the subcommand that asks git, once" "$(grep -cF '`close-check.py marked <worktree>`' "$ROOT/skills/wrap-up/SKILL.md")" "1"
# What `marked` prints for the checkouts it is given, without their paths and without the verdict: one line for each marked path.
marks_of() { python3 "$C" marked "$@" | sed '$d' | cut -f1,3- | tr '\t' ' ' | tr '\n' '|'; }
index_of() { cksum < "$(git -C "$1" rev-parse --path-format=absolute --git-path index)"; }
was="$(index_of "$S/assumed") $(index_of "$S/skipped")"
is "marked: an edit to a file marked assume-unchanged shows, with the checkout it is in and the letters git's status gives it" "$(python3 "$C" marked "$S/assumed" | head -n 1)" "edited	$S/assumed	a.txt	 M"
is "marked: an edit to a file marked skip-worktree shows" "$(marks_of "$S/skipped")" "edited a.txt  M|"
o="$(python3 "$C" marked "$S/assumed" "$S/skipped")"; is "marked, where a path was edited: exit" "$?" 1
is "marked, given two checkouts with an edited path each: verdict" "$(verdict "$o")" "VERDICT: 2 marked path(s): 2 edited, 0 the same, and 0 that could not be told"
o="$(python3 "$C" marked "$S/sparse")"; is "marked: a marked file that is not in the checkout is no marked path, as for unpushed: exit and output" "$? $o" "0 VERDICT: no marked path"
is "marked leaves each worktree's own index, and so its marks, as they were" "$(index_of "$S/assumed") $(index_of "$S/skipped") $(git -C "$S/assumed" ls-files -v a.txt) $(git -C "$S/skipped" ls-files -v a.txt)" "$was h a.txt S a.txt"
o="$(python3 "$C" branches "$S/repo" origin/main assumed skipped sparse)"
has "a pushed branch with an edit to a file marked assume-unchanged: keep, naming the file" "$o" "^keep	assumed	1 tracked path\(s\) in $S/assumed marked assume-unchanged or skip-worktree \(a\.txt\), where git status shows no edit$"
has "a pushed branch with an edit to a file marked skip-worktree: keep, naming the file" "$o" "^keep	skipped	1 tracked path\(s\) in $S/skipped marked assume-unchanged or skip-worktree \(a\.txt\), where git status shows no edit$"
has "a file marked skip-worktree that is not in the checkout, as a sparse checkout leaves it: removable" "$o" "^removable	sparse	head is on a remote|^removable	sparse	all commits on origin/main"
o="$(python3 "$C" unpushed "$S/repo")"
has "unpushed lists a worktree's file marked assume-unchanged" "$o" "^unwatched	$S/assumed	assumed	1 tracked path\(s\) marked assume-unchanged or skip-worktree \(a\.txt\): git status shows no edit to one$"
has "unpushed lists a worktree's file marked skip-worktree" "$o" "^unwatched	$S/skipped	skipped	1 tracked path"
hasnt "unpushed does not list a marked file that is not in the checkout" "$o" "^unwatched	$S/sparse	"
before="$(verdict "$o")"; has "unpushed counts the checkouts with marked paths apart from what is only on this disk" "$before" "^VERDICT: [0-9]+ item\(s\) only on this disk and 2 checkout\(s\) with marked paths to look at$"
echo wip > "$S/assumed/new.txt"; o="$(python3 "$C" unpushed "$S/repo")"
is "a new file beside a marked one adds to the first count and not to the second" "$(verdict "$o" | cut -d' ' -f2) $(verdict "$o" | cut -d' ' -f3-)" "$(( $(cut -d' ' -f2 <<<"$before") + 1 )) $(cut -d' ' -f3- <<<"$before")"
rm "$S/assumed/new.txt"
# A repository whose one finding is a marked file that nobody edited: something to look at, and nothing known to be only here.
git init -q --bare "$S/marked.git"; git init -q "$S/marked"; git -C "$S/marked" symbolic-ref HEAD refs/heads/main; git -C "$S/marked" remote add origin "$S/marked.git"
echo one > "$S/marked/a.txt"; g -C "$S/marked" add -A; g -C "$S/marked" commit -q -m base; git -C "$S/marked" push -q origin main; git -C "$S/marked" update-index --skip-worktree a.txt
o="$(python3 "$C" unpushed "$S/marked")"; is "a marked file and nothing else: exit" "$?" 1
is "a marked file and nothing else: the verdict says it is to look at, and not that anything is only here" "$(verdict "$o")" "VERDICT: 1 checkout(s) with marked paths to look at"
ln -s a.txt "$S/marked/l"; ln -s nowhere "$S/marked/dangling"; printf '#!/bin/sh\n' > "$S/marked/run.sh"; printf 'a\r\nb\r\n' > "$S/marked/crlf.txt"
g -C "$S/marked" add -f l dangling run.sh crlf.txt; g -C "$S/marked" commit -q -m "a link, a link to nothing, a script, and a file with CRLF"; git -C "$S/marked" push -q origin main
git -C "$S/marked" config core.autocrlf true
for f in a.txt l dangling run.sh crlf.txt; do git -C "$S/marked" update-index --skip-worktree "$f"; done
o="$(python3 "$C" marked "$S/marked")"; is "marked, where nobody edited a marked path: exit" "$?" 0
is "marked: a file, a link, a link to nothing, a script, and a file with CRLF that nobody edited are each the same" "$(marks_of "$S/marked")" "same a.txt|same crlf.txt|same dangling|same l|same run.sh|"
is "marked, given five paths nobody edited: verdict" "$(verdict "$o")" "VERDICT: 5 marked path(s): 0 edited, 5 the same, and 0 that could not be told"
ln -sfn crlf.txt "$S/marked/l"; chmod +x "$S/marked/run.sh"; rm "$S/marked/dangling"; printf nowhere > "$S/marked/dangling"
is "git status shows none of the three edits" "$(git -C "$S/marked" status --porcelain)" ""
is "marked: a link replaced by a file with its text, a link pointed elsewhere, and a script made executable each show, and the two files nobody edited do not" "$(marks_of "$S/marked")" "same a.txt|same crlf.txt|edited dangling  T|edited l  M|edited run.sh  M|"
# An edit of the same size that keeps the time the index recorded: by size and time the file reads as unedited, and only its content differs.
for mark in assume-unchanged skip-worktree; do
  git init -q "$S/racy-$mark"; git -C "$S/racy-$mark" config core.trustctime false
  echo mode=true1 > "$S/racy-$mark/k"; touch -t 202601010000 "$S/racy-$mark/k"; g -C "$S/racy-$mark" add k; g -C "$S/racy-$mark" commit -q -m base
  echo mode=fals1 > "$S/racy-$mark/k"; touch -t 202601010000 "$S/racy-$mark/k"
done
is "git, going by size and time, reads the two edited files as unedited" "$(git -C "$S/racy-assume-unchanged" status --porcelain; git -C "$S/racy-skip-worktree" status --porcelain)" ""
for mark in assume-unchanged skip-worktree; do git -C "$S/racy-$mark" update-index "--$mark" k; done
is "marked: an edit of the same size that keeps the recorded time shows, under either mark" "$(for mark in assume-unchanged skip-worktree; do marks_of "$S/racy-$mark"; done)" "edited k  M|edited k  M|"
for mark in assume-unchanged skip-worktree; do echo mode=true1 > "$S/racy-$mark/k"; touch -t 202601010000 "$S/racy-$mark/k"; done
is "marked: the same once the content is as committed again" "$(for mark in assume-unchanged skip-worktree; do marks_of "$S/racy-$mark"; done)" "same k|same k|"
# A file the index recorded at the second 1970 began, as some archive and build tools date theirs: the entry written again gives git no size and
# no time to go by, so no date is too early for an edit to show.
git init -q "$S/epoch"; git -C "$S/epoch" config core.trustctime false
echo mode=true1 > "$S/epoch/k"; TZ=UTC touch -t 197001010000.00 "$S/epoch/k"; g -C "$S/epoch" add k; g -C "$S/epoch" commit -q -m base
echo mode=fals1 > "$S/epoch/k"; TZ=UTC touch -t 197001010000.00 "$S/epoch/k"
is "git, going by size and time, reads the edited file recorded at the second 1970 began as unedited" "$(git -C "$S/epoch" status --porcelain)" ""
git -C "$S/epoch" update-index --skip-worktree k
is "marked: an edit that keeps the size and the time of a file recorded at the second 1970 began shows" "$(marks_of "$S/epoch")" "edited k  M|"
# A marked submodule whose commit moved, in a checkout set to ignore that.
git init -q "$S/subsrc"; echo s > "$S/subsrc/f"; g -C "$S/subsrc" add f; g -C "$S/subsrc" commit -q -m s
git init -q "$S/super"; g -C "$S/super" submodule add -q "$S/subsrc" sub >/dev/null 2>&1; g -C "$S/super" commit -q -m "a submodule"
git -C "$S/super" update-index --skip-worktree sub; echo more > "$S/super/sub/f"; g -C "$S/super/sub" commit -q -a -m more; git -C "$S/super" config submodule.sub.ignore all
is "marked: a marked submodule whose commit moved shows, whatever the checkout is set to ignore" "$(marks_of "$S/super")" "edited sub  M|"
# A name git would read as a pattern is asked about as a name.
git init -q "$S/names"; for f in ':colon.txt' 'st*r' starr; do echo one > "$S/names/$f"; done; g -C "$S/names" add -A; g -C "$S/names" commit -q -m base
git -C "$S/names" update-index --skip-worktree -- ':colon.txt' 'st*r'; echo two > "$S/names/:colon.txt"; echo two > "$S/names/starr"
is "marked: a name that starts with a colon or holds a star is that one file: the edited one shows, and the one nobody edited is not taken for the edited file its star would match" "$(marks_of "$S/names")" "edited :colon.txt  M|same st*r|"
# Names that git's way of writing a revision, an option parser, or a shell could take for something else are each one file.
git init -q "$S/odd"; odd=('k~1' 'a^{tree}' '@{u}' '-dash' 'back\slash' 'dollar$HOME' 'tick`x`' '[x]' '#hash' '~tilde' 'trail ' 'two
lines' 'semi;colon' '!bang')
for f in "${odd[@]}"; do echo one > "$S/odd/$f"; done; g -C "$S/odd" add -A; g -C "$S/odd" commit -q -m base
git -C "$S/odd" update-index --skip-worktree -- "${odd[@]}"; for f in "${odd[@]}"; do echo two > "$S/odd/$f"; done
is "marked: an edit shows for each of ${#odd[@]} marked files whose names read as something else to git or to a shell" "$(python3 "$C" marked "$S/odd" | grep -c '^edited	')" "${#odd[@]}"
is "marked: a line break in a name is printed as a question mark, so every path is one line" "$(python3 "$C" marked "$S/odd" | grep -c '	two?lines	')" "1"
# A folder inside a checkout is not its top. Git reads a name from the folder it runs in when it lists entries, and from the top when it
# writes one with `update-index --cacheinfo`. So `marked` works from the top of the checkout, whatever folder of it is named.
git init -q "$S/folder"; mkdir "$S/folder/src"; echo one > "$S/folder/src/k"; echo one > "$S/folder/top"; g -C "$S/folder" add -A; g -C "$S/folder" commit -q -m base
git -C "$S/folder" update-index --skip-worktree src/k; echo two > "$S/folder/src/k"
git init -q "$S/same name"; mkdir "$S/same name/pkg"; echo one > "$S/same name/README.md"; echo one > "$S/same name/pkg/README.md"
g -C "$S/same name" add -A; g -C "$S/same name" commit -q -m base
git -C "$S/same name" update-index --skip-worktree pkg/README.md; echo two > "$S/same name/pkg/README.md"
is "marked: a folder inside a checkout is answered for with the whole checkout, under the path of its top" "$(python3 "$C" marked "$S/folder/src" | head -n 1)" "edited	$S/folder	src/k	 M"
is "marked: where a file of one name is at the top and in a folder, and the one in the folder is marked and edited, it shows from the folder and from the top" "$(marks_of "$S/same name/pkg")$(marks_of "$S/same name")" "edited pkg/README.md  M|edited pkg/README.md  M|"
is "marked: a checkout given twice, as its top and as a folder inside it, is answered for once" "$(marks_of "$S/same name" "$S/same name/pkg")" "edited pkg/README.md  M|"
# Names with a space, in a checkout whose own path has one, where each word of a name is a tracked file too; a quote; and a letter the unwatched line masks.
mkdir "$S/with space"; git init -q "$S/with space/wt"; for f in 'my file.txt' my file.txt 'an old file.txt' "it's.txt" 'café.txt'; do echo one > "$S/with space/wt/$f"; done
g -C "$S/with space/wt" add -A; g -C "$S/with space/wt" commit -q -m base
git -C "$S/with space/wt" update-index --skip-worktree -- 'my file.txt' "it's.txt" 'café.txt'; git -C "$S/with space/wt" update-index --assume-unchanged -- 'an old file.txt'
for f in 'my file.txt' 'an old file.txt' "it's.txt" 'café.txt'; do echo two > "$S/with space/wt/$f"; done
is "marked: edits show where the checkout and the files have a space in their names, under either mark, with a quote in a name, and with a letter that is printed as a question mark" "$(marks_of "$S/with space/wt")" "edited an old file.txt  M|edited caf?.txt  M|edited it's.txt  M|edited my file.txt  M|"
has "unpushed masks a letter it cannot print, so the name on its line is not the file's" "$(python3 "$C" unpushed "$S/with space/wt")" "^unwatched	.*[( ]caf\?\.txt[,)]"
is "the listing SKILL.md names prints the name itself" "$(git -C "$S/with space/wt" ls-files -v -z -- 'café.txt' | tr '\0' '\n')" "S café.txt"
# A tab in a name: git's listing of names writes it with a backslash, inside quotes, even when told to quote nothing it need not.
git init -q "$S/tabbed"; echo one > "$S/tabbed/odd	name"; g -C "$S/tabbed" add -A; g -C "$S/tabbed" commit -q -m base
git -C "$S/tabbed" update-index --skip-worktree -- "odd	name"; echo two > "$S/tabbed/odd	name"
is "git's listing of names writes a tab in a name with a backslash, which is not the file's name" "$(git -C "$S/tabbed" -c core.quotePath=false ls-files -v)" 'S "odd\tname"'
is "the listing SKILL.md names prints that name as it is" "$(git -C "$S/tabbed" ls-files -v -z | tr '\0' '\n')" "S odd	name"
is "SKILL.md names that listing, once" "$(grep -cF "\`git -C <worktree> ls-files -v -z | tr '\\0' '\\n'\`" "$ROOT/skills/wrap-up/SKILL.md")" "1"
is "marked: an edit to a marked file with a tab in its name shows, with the tab printed as a question mark" "$(marks_of "$S/tabbed")" "edited odd?name  M|"
# A folder that is no checkout is an error, said on standard output, and not the silence that reads as "no marked path".
o="$(python3 "$C" marked "$S/no-such-checkout" 2>/dev/null)"; is "marked, given a folder that does not exist: exit" "$?" 3
has "marked, given a folder that does not exist: an error, said on standard output" "$o" "^VERDICT: error \(git rev-parse --show-toplevel failed in $S/no-such-checkout: "
mkdir "$S/no-checkout"; o="$(GIT_CEILING_DIRECTORIES="$S" python3 "$C" marked "$S/no-checkout" 2>/dev/null)"; is "marked, given a folder that is in no checkout: exit and verdict" "$? ${o%%(*}" "3 VERDICT: error "
o="$(python3 "$C" marked "$S/remote.git" 2>/dev/null)"; is "marked, given a repository with no checkout: exit and verdict" "$? ${o%%(*}" "3 VERDICT: error "
o="$(python3 "$C" marked 2>/dev/null)"; is "marked, given no worktree: exit and verdict" "$? $o" "3 VERDICT: error (marked needs at least one worktree)"
git init -q "$S/no-index"; o="$(python3 "$C" marked "$S/no-index")"; is "marked, in a repository that has never staged a file and so has no index: exit and verdict" "$? $o" "0 VERDICT: no marked path"
git init -q "$S/sealed-index"; echo one > "$S/sealed-index/k"; g -C "$S/sealed-index" add k; chmod 000 "$S/sealed-index/.git/index"
if [[ "$(id -u)" != 0 ]]; then   # root reads the file whatever its mode says
  o="$(python3 "$C" marked "$S/sealed-index" 2>/dev/null)"; is "marked, where the index cannot be read: exit and verdict" "$? $o" "3 VERDICT: error (the index of $S/sealed-index could not be copied: Permission denied)"
fi
chmod 600 "$S/sealed-index/.git/index"
# It asks no file monitor (with core.fsmonitor=true each command that reads the index would start a daemon), and removes the copy it made.
mkdir "$S/logged-bin" "$S/logged-tmp"
# The stand-in git also notes a status that writes the index it was given. Git needs no such write here: it would record a size
# and a time in a copy that is about to be removed. A status writes them for a file it found unedited, so one such file is asked about too.
printf '%s\n' '#!/bin/sh' "printf '%s\\n' \"\$*\" >> \"$S/logged-bin/git.log\"" 'case " $* " in *" status "*) ;; *) exec '"\"$(command -v git)\""' "$@";; esac' \
  'was="$(cksum < "$GIT_INDEX_FILE")"' "\"$(command -v git)\""' "$@"; rc=$?' "[ \"\$was\" = \"\$(cksum < \"\$GIT_INDEX_FILE\")\" ] || echo written >> \"$S/logged-bin/written\"" 'exit "$rc"' > "$S/logged-bin/git"
chmod +x "$S/logged-bin/git"
is "marked, under a git that logs its arguments: the answer is the same" "$(PATH="$S/logged-bin:$PATH" TMPDIR="$S/logged-tmp" marks_of "$S/names")" "edited :colon.txt  M|same st*r|"
is "marked: nine git commands for two marked paths, each with the file monitor off but the one that asks git for its list of variables" "$(grep -c . "$S/logged-bin/git.log") $(grep -v -- '^-c core\.fsmonitor=false ' "$S/logged-bin/git.log" | tr '\n' '|')" "9 rev-parse --local-env-vars|"
is "marked: the status it asks for does not write the copy of the index" "$(cat "$S/logged-bin/written" 2>/dev/null)" ""
is "marked: the temporary folder that held its copy of the index is gone afterwards" "$(ls -A "$S/logged-tmp")" ""
# A file monitor that reports no change, in a checkout whose index holds what the monitor said: the edit shows, and the monitor is not asked.
git init -q "$S/lied"; echo one > "$S/lied/k"; g -C "$S/lied" add k; g -C "$S/lied" commit -q -m base
printf '%s\n' '#!/bin/sh' "echo asked >> \"$S/lied-monitor.log\"" 'printf "token\0"' > "$S/lies.sh"; chmod +x "$S/lies.sh"
git -C "$S/lied" config core.fsmonitor "$S/lies.sh"
git -C "$S/lied" status --porcelain >/dev/null; git -C "$S/lied" update-index --fsmonitor >/dev/null 2>&1; git -C "$S/lied" status --porcelain >/dev/null
sleep 1; echo "an edit the monitor does not report" >> "$S/lied/k"
is "git status, asking the monitor, calls the edited checkout clean" "$(git -C "$S/lied" status --porcelain)" ""
git -C "$S/lied" update-index --skip-worktree k
has "the monitor was asked while the checkout was set up" "$(grep -c . "$S/lied-monitor.log")" "^[1-9]"
: > "$S/lied-monitor.log"
is "marked: an edit to a marked file shows in a checkout whose file monitor reports no change" "$(marks_of "$S/lied")" "edited k  M|"
is "marked: the file monitor was not asked" "$(grep -c . "$S/lied-monitor.log")" "0"
# A checkout set to trust every file it records (core.ignoreStat): git marks an entry it writes there as one not to look at, unless told not to.
git init -q "$S/trusting"; echo one > "$S/trusting/k"; echo one > "$S/trusting/u"; g -C "$S/trusting" add -A; g -C "$S/trusting" commit -q -m base
git -C "$S/trusting" config core.ignoreStat true; git -C "$S/trusting" update-index --skip-worktree k u; echo two > "$S/trusting/k"
is "marked: an edit to a marked file shows in a checkout set to trust every file it records, and a marked file nobody edited there is the same" "$(marks_of "$S/trusting")" "edited k  M|same u|"
# The caller may hold git variables that name another repository, as a hook does: the answer is about the worktree named.
git init -q "$S/elsewhere-repo"; echo two > "$S/elsewhere-repo/k"; g -C "$S/elsewhere-repo" add -A; g -C "$S/elsewhere-repo" commit -q -m "the edited text, committed"
is "marked, run where GIT_DIR, GIT_WORK_TREE, and GIT_INDEX_FILE name another repository, whose index holds the edited text: the answer is about the worktree named" "$(GIT_DIR="$S/elsewhere-repo/.git" GIT_WORK_TREE="$S/elsewhere-repo" GIT_INDEX_FILE="$S/elsewhere-repo/.git/index" marks_of "$S/trusting")" "edited k  M|same u|"
# Kinds of file: an empty one, one made empty, and one with commas in its name, which is how git is given the entry to write.
git init -q "$S/kinds"; : > "$S/kinds/empty"; : > "$S/kinds/still-empty"; echo text > "$S/kinds/full"; echo text > "$S/kinds/a,b,c"; echo text > "$S/kinds/Mixed"
g -C "$S/kinds" add -A; g -C "$S/kinds" commit -q -m base; git -C "$S/kinds" update-index --skip-worktree -- empty still-empty full 'a,b,c' Mixed
is "marked: five marked files nobody edited, two of them empty, are each the same" "$(marks_of "$S/kinds")" "same Mixed|same a,b,c|same empty|same full|same still-empty|"
echo more > "$S/kinds/empty"; : > "$S/kinds/full"; echo more > "$S/kinds/a,b,c"; echo more > "$S/kinds/Mixed"
is "marked: an empty file given text, a file made empty, and edited files with commas and with a capital in their names each show, and a file still empty does not" "$(marks_of "$S/kinds")" "edited Mixed  M|edited a,b,c  M|edited empty  M|edited full  M|same still-empty|"
# Another process holds the checkout's index locked, as an editor's git integration does: `marked` writes only its copy.
: > "$S/kinds/.git/index.lock"
is "marked, while the checkout's index is held locked: the answer is the same" "$(marks_of "$S/kinds")" "edited Mixed  M|edited a,b,c  M|edited empty  M|edited full  M|same still-empty|"
mv "$S/kinds/.git/index.lock" "$S/kinds-was-locked"
# A merge that stops on a marked file takes its mark away. The file is then three entries of the index, none of them marked.
git init -q "$S/conflict"; echo one > "$S/conflict/k"; g -C "$S/conflict" add -A; g -C "$S/conflict" commit -q -m base
git -C "$S/conflict" checkout -q -b side; echo side > "$S/conflict/k"; g -C "$S/conflict" commit -q -a -m side
git -C "$S/conflict" checkout -q -; echo ours > "$S/conflict/k"; g -C "$S/conflict" commit -q -a -m ours; git -C "$S/conflict" update-index --skip-worktree k; g -C "$S/conflict" merge side >/dev/null 2>&1
is "the index holds the file in the middle of a merge three times" "$(git -C "$S/conflict" ls-files -s k | grep -c .)" "3"
is "marked: a file that was marked, and is now in the middle of a merge, is no marked path, and unpushed lists it as uncommitted" "$(python3 "$C" marked "$S/conflict") $(python3 "$C" unpushed "$S/conflict" | grep -c '^uncommitted	')" "VERDICT: no marked path 1"
# A cone sparse checkout with a sparse index holds a folder it left out as one entry: listing its marked paths must not leave the checkout's own index expanded.
git init -q "$S/cone"; mkdir -p "$S/cone/in" "$S/cone/out/deep"; echo one > "$S/cone/in/k"; echo one > "$S/cone/out/deep/f"; g -C "$S/cone" add -A; g -C "$S/cone" commit -q -m base
git -C "$S/cone" sparse-checkout init --cone --sparse-index >/dev/null 2>&1; git -C "$S/cone" sparse-checkout set in >/dev/null 2>&1
# In a sparse checkout git reads a file that is in the checkout as not marked skip-worktree, and its status shows an edit to it
# (git-config(1), under sparse.expectFilesOutsideOfPatterns). So the mark here is the other one.
git -C "$S/cone" update-index --assume-unchanged in/k; echo two > "$S/cone/in/k"; was_cone="$(index_of "$S/cone")"
is "git status calls the sparse checkout with the edited marked file clean" "$(git -C "$S/cone" status --porcelain)" ""
is "the sparse checkout's index holds the folder it left out as one entry" "$(git -C "$S/cone" ls-files --sparse -s | grep -c '^040000 ')" "1"
is "marked, in a sparse checkout: an edit to a marked file that is checked out shows, and the files left out are no marked paths" "$(marks_of "$S/cone")" "edited in/k  M|"
is "marked leaves the sparse checkout's own index as it was" "$(index_of "$S/cone")" "$was_cone"
# Git stores the trees of what is staged when it lists a sparse index file by file, as a commit would. `marked` has git store them in
# its temporary folder, so the repository holds the objects it held. The second case shows that git does store them when left to.
echo staged > "$S/cone/in/z"; git -C "$S/cone" add in/z; was_cone="$(index_of "$S/cone")"; had="$(git -C "$S/cone" count-objects | cut -d' ' -f1)"
is "marked, in a sparse checkout with a file staged: the same answer, and the repository's objects and the checkout's index are as they were" "$(marks_of "$S/cone") $(git -C "$S/cone" count-objects | cut -d' ' -f1) $(index_of "$S/cone")" "edited in/k  M| $had $was_cone"
GIT_OPTIONAL_LOCKS=0 git -C "$S/cone" ls-files >/dev/null 2>&1
has "git, listing that index file by file with nowhere else to store them, adds objects to the repository" "$(( $(git -C "$S/cone" count-objects | cut -d' ' -f1) - had ))" "^[1-9]"
# The repository's own objects are named to git in a list that a colon divides, so a path with a colon in it is quoted there, and a
# double quote and a backslash in a quoted path are escaped (git(1), under GIT_ALTERNATE_OBJECT_DIRECTORIES).
quoted="$S/a:b\"c\\d"; git init -q "$quoted"; echo one > "$quoted/k"; echo one > "$quoted/u"; g -C "$quoted" add -A; g -C "$quoted" commit -q -m base
git -C "$quoted" update-index --skip-worktree k u; echo two > "$quoted/k"
is "marked, in a checkout whose path holds a colon, a double quote, and a backslash: git still reads the repository's objects" "$(marks_of "$quoted")" "edited k  M|same u|"
# A clone that borrows its objects from another repository (objects/info/alternates): git goes on from the repository's objects, which
# it is given, to the ones that repository borrows.
git init -q "$S/lender"; echo one > "$S/lender/k"; echo one > "$S/lender/u"; g -C "$S/lender" add -A; g -C "$S/lender" commit -q -m base
git clone -q --shared "$S/lender" "$S/borrower" 2>/dev/null; git -C "$S/borrower" update-index --skip-worktree k u; echo two > "$S/borrower/k"
is "the clone holds no object of its own" "$(git -C "$S/borrower" count-objects -v | grep -c '^count: 0$')" "1"
is "marked, in a clone that borrows its objects from another repository: git still reads them" "$(marks_of "$S/borrower")" "edited k  M|same u|"
# The temporary folder borrows the checkout's objects, which makes a chain of borrowed stores one longer. At the end of a chain of
# five `marked` answers, and at the end of a chain of six it says that it could not tell, as its usage text states.
chain="$S/lender"; for n in 1 2 3 4 5 6; do
  git clone -q --shared "$chain" "$S/chain$n" 2>/dev/null; chain="$S/chain$n"
  if [[ $n -ge 5 ]]; then git -C "$chain" update-index --skip-worktree k u; echo two > "$chain/k"; fi
done
is "marked, in a clone at the end of a chain of five borrowed object stores: an answer" "$(marks_of "$S/chain5")" "edited k  M|same u|"
is "marked, in a clone at the end of a chain of six: could not tell, for each path" "$(python3 "$C" marked "$S/chain6" | cut -f1,3 | tr '\t' ' ' | tr '\n' '|')" "could not tell k|could not tell u|VERDICT: 2 marked path(s): 0 edited, 0 the same, and 2 that could not be told|"
# `branches` makes its merges in a temporary repository that borrows the objects too. At the end of a chain of five it compares a
# branch, and at the end of a chain of six it keeps the branch as one that could not be compared, as its usage text states.
for n in 5 6; do
  git clone -q --shared "$S/chain$((n - 1))" "$S/chain${n}b" 2>/dev/null; git -C "$S/chain${n}b" checkout -q -b topic
  echo two > "$S/chain${n}b/k"; g -C "$S/chain${n}b" commit -q -a -m two; git -C "$S/chain${n}b" checkout -q -
done
chain_base="origin/$(git -C "$S/chain5b" symbolic-ref --short HEAD)"
has "branches, in a clone at the end of a chain of five borrowed object stores: the branch is compared with the base" "$(python3 "$C" branches "$S/chain5b" "$chain_base" topic)" "^keep	topic	1 commit\(s\) of work found in none of the 1 commit\(s\) of $chain_base "
has "branches, in a clone at the end of a chain of six: the branch is kept as one that could not be compared, with git's complaint, which names the store it stops at" "$(python3 "$C" branches "$S/chain6b" "$chain_base" topic)" "^keep	topic	1 commit\(s\) that could not be compared with $chain_base \([^)]*$S/chain1/\.git/objects"
# A split index keeps most entries in a shared file in the git folder, which the copy goes on reading.
# With splitIndex.maxPercentChange at 0, every write of a split index writes a new shared file into the git folder.
git init -q "$S/split"; for f in a b k; do echo one > "$S/split/$f"; done; g -C "$S/split" add -A; g -C "$S/split" commit -q -m base
git -C "$S/split" config core.splitIndex true; git -C "$S/split" config splitIndex.maxPercentChange 0; git -C "$S/split" update-index --split-index
git -C "$S/split" update-index --skip-worktree k a; echo two > "$S/split/k"
shared_files() { find "$S/split/.git" -maxdepth 1 -name 'sharedindex.*' | sort | while read -r f; do printf '%s ' "$(basename "$f") $(cksum < "$f")"; done; }
was_split="$(index_of "$S/split") $(shared_files)"
has "the checkout has a split index, with a shared file for each write so far" "$(shared_files)" "^(sharedindex\.[0-9a-f]+ [0-9]+ [0-9]+ )+$"
is "marked, with a split index: the edit shows, and a marked file nobody edited is the same" "$(marks_of "$S/split")" "same a|edited k  M|"
is "marked leaves a split index as it was, and adds no shared file to the git folder" "$(index_of "$S/split") $(shared_files)" "$was_split"
# A git command that fails for one path is a line that says so, with git's complaint, and never the silence that reads as "the same".
# One that fails before any path is listed is an error.
mkdir "$S/fail-bin"
for step in update-index status ls-files; do
  printf '%s\n' '#!/bin/sh' "case \" \$* \" in *\" $step \"*) echo 'fatal: the stand-in refuses' >&2; exit 128;; esac" "exec \"$(command -v git)\" \"\$@\"" > "$S/fail-bin/git"; chmod +x "$S/fail-bin/git"
  o="$(PATH="$S/fail-bin:$PATH" python3 "$C" marked "$S/names" 2>/dev/null)"; rc=$?
  if [[ "$step" == ls-files ]]; then
    is "marked, under a git whose listing of the index fails: exit and verdict" "$rc $o" "3 VERDICT: error (git ls-files failed in $S/names: fatal: the stand-in refuses)"
  else
    is "marked, under a git whose $step fails: exit, and each path could not be told, with git's complaint" "$rc $(cut -f1,3- <<<"$o" | tr '\t' ' ' | tr '\n' '|')" "1 could not tell :colon.txt git $step failed in $S/names: fatal: the stand-in refuses|could not tell st*r git $step failed in $S/names: fatal: the stand-in refuses|VERDICT: 2 marked path(s): 0 edited, 0 the same, and 2 that could not be told|"
  fi
done
# Every command that reads or writes an index is given the copy: the listing of marked paths too, so that the paths and their entries
# are read from one state of the index.
mkdir "$S/which-bin" "$S/which-tmp"
printf '%s\n' '#!/bin/sh' 'case " $* " in *" ls-files "*|*" update-index "*|*" status "*) echo "${GIT_INDEX_FILE:-none given}" >> "$INDEX_LOG";; esac' "exec \"$(command -v git)\" \"\$@\"" > "$S/which-bin/git"; chmod +x "$S/which-bin/git"
INDEX_LOG="$S/which-bin/log" PATH="$S/which-bin:$PATH" TMPDIR="$S/which-tmp" python3 "$C" marked "$S/names" >/dev/null
is "marked: the listing of marked paths, and the write and the status for each of two paths, are each given the copy of the index in the temporary folder" "$(grep -c . "$S/which-bin/log") $(sed "s|^$S/which-tmp/[^/]*/index$|the copy|" "$S/which-bin/log" | sort -u | tr '\n' '|')" "5 the copy|"
# A listing of the index in a form the script does not read is an error, and not a path passed over.
mkdir "$S/odd-list-bin"
printf '%s\n' '#!/bin/sh' 'case " $* " in *" ls-files "*) printf "S not-the-four-fields\\0"; exit 0;; esac' "exec \"$(command -v git)\" \"\$@\"" > "$S/odd-list-bin/git"; chmod +x "$S/odd-list-bin/git"
o="$(PATH="$S/odd-list-bin:$PATH" python3 "$C" marked "$S/names" 2>/dev/null)"; has "marked, under a git that lists the index in another form: an error" "$? $o" "^3 VERDICT: error \(git ls-files -v --stage printed an entry in $S/names that is not a letter, a mode, an object id, and a stage before a path\)$"
# Stopped while git works: the temporary folder that holds the copy of the index is gone, the exit says which signal, and nothing it
# printed reads as an answer. Left to itself, Python ends where it stands at HUP and at TERM, and the folder stays. A shell starts a
# background command with INT ignored, and the script leaves an ignored signal ignored, so the case hands it INT as a signal that stops.
# It hands it HUP the same way: started with nohup, this test ignores HUP, and so does everything it starts.
as_default='import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); signal.signal(signal.SIGHUP, signal.SIG_DFL); os.execvp(sys.argv[1], sys.argv[1:])'
mkdir "$S/stop-bin"
printf '%s\n' '#!/bin/sh' 'case " $* " in *" status "*) echo started > "$STARTED"; exec sleep 20;; esac' "exec \"$(command -v git)\" \"\$@\"" > "$S/stop-bin/git"; chmod +x "$S/stop-bin/git"
for sig in HUP INT TERM; do
  d="$S/stop-$sig"; mkdir "$d" "$d/tmp"
  STARTED="$d/started" TMPDIR="$d/tmp" PATH="$S/stop-bin:$PATH" "$PY" -c "$as_default" "$PY" "$C" marked "$S/names" > "$d/out" 2> "$d/err" &
  stopped=$!; started="$started $stopped"
  for _ in $(seq 1 100); do [[ -e "$d/started" ]] && break; sleep 0.1; done
  is "marked, under a git whose status does not return: it was reached, with the copy of the index in one temporary folder" "$(cat "$d/started" 2>/dev/null) $(find "$d/tmp" -name index | grep -c .)" "started 1"
  kill "-$sig" "$stopped" 2>/dev/null; wait "$stopped" 2>/dev/null; rc=$?; forget "$stopped"
  is "marked, stopped by $sig: the exit is 128 and the signal's number, the temporary folder is gone, and it printed no answer and no complaint" "$rc [$(ls -A "$d/tmp")] [$(cat "$d/out")] [$(cat "$d/err")]" "$((128 + $(kill -l "$sig"))) [] [] []"
done
# Every subcommand ends that way, and not only the two that hold a temporary folder: unpushed, stopped while git works.
d="$S/stop-unpushed"; mkdir "$d"
STARTED="$d/started" PATH="$S/stop-bin:$PATH" "$PY" -c "$as_default" "$PY" "$C" unpushed "$S/names" > "$d/out" 2> "$d/err" &
stopped=$!; started="$started $stopped"
for _ in $(seq 1 100); do [[ -e "$d/started" ]] && break; sleep 0.1; done
kill -INT "$stopped" 2>/dev/null; wait "$stopped" 2>/dev/null; rc=$?; forget "$stopped"
is "unpushed, stopped by INT under a git whose status does not return: it was reached, the exit is 130, and it printed no answer and no complaint" "$(cat "$d/started" 2>/dev/null) $rc [$(cat "$d/out")] [$(cat "$d/err")]" "started 130 [] []"
# Signalled again and again while it ends, as by a key pressed twice: the folder still goes. The stand-in fills the folder first, so that
# removing it takes long enough for the later signals to arrive meanwhile.
mkdir "$S/again-bin" "$S/stop-again" "$S/stop-again/tmp"
printf '%s\n' '#!/bin/sh' 'case " $* " in *" status "*) d="$(dirname "$GIT_INDEX_FILE")"; i=0; while [ "$i" -lt 20000 ]; do : > "$d/$i"; i=$((i + 1)); done; echo started > "$STARTED"; exec sleep 20;; esac' "exec \"$(command -v git)\" \"\$@\"" > "$S/again-bin/git"; chmod +x "$S/again-bin/git"
STARTED="$S/stop-again/started" TMPDIR="$S/stop-again/tmp" PATH="$S/again-bin:$PATH" python3 "$C" marked "$S/names" > "$S/stop-again/out" 2> "$S/stop-again/err" &
stopped=$!; started="$started $stopped"
for _ in $(seq 1 600); do [[ -e "$S/stop-again/started" ]] && break; sleep 0.1; done
has "marked, under a git that fills the temporary folder and does not return: it was reached, with the folder filled" "$(cat "$S/stop-again/started" 2>/dev/null) $(find "$S/stop-again/tmp" -type f | grep -c .)" "^started 2000[0-9]$"
# The loop ends when the process is gone: a pid that has been waited for is free for the system to give to another process.
for _ in $(seq 1 100); do kill -TERM "$stopped" 2>/dev/null || break; sleep 0.01; done; wait "$stopped" 2>/dev/null; rc=$?; forget "$stopped"
is "marked, sent TERM again and again while it ends: the exit is 143, the temporary folder is gone, and it printed no answer and no complaint" "$rc [$(ls -A "$S/stop-again/tmp")] [$(cat "$S/stop-again/out")] [$(cat "$S/stop-again/err")]" "143 [] [] []"
# A caller that ignores HUP, as nohup does, started the script to outlive its terminal: the script goes on ignoring it.
d="$S/stop-ignored"; mkdir "$d" "$d/tmp"
( trap '' HUP; STARTED="$d/started" TMPDIR="$d/tmp" PATH="$S/stop-bin:$PATH" exec "$PY" "$C" marked "$S/names" > "$d/out" 2>/dev/null ) &
stopped=$!; started="$started $stopped"
for _ in $(seq 1 100); do [[ -e "$d/started" ]] && break; sleep 0.1; done
kill -HUP "$stopped" 2>/dev/null; sleep 0.5
is "marked, started where HUP is ignored: HUP does not stop it" "$(cat "$d/started" 2>/dev/null) $(kill -0 "$stopped" 2>/dev/null && echo running)" "started running"
kill -TERM "$stopped" 2>/dev/null; wait "$stopped" 2>/dev/null; rc=$?; forget "$stopped"
is "marked, started where HUP is ignored: TERM stops it, and its temporary folder goes" "$rc [$(ls -A "$d/tmp")]" "143 []"
# The signal arrives while the folder is being removed, after git has answered. Python's own removal of the folder ends where the exit
# is raised, so the script removes what is left. The stand-in sends the script TERM at the first file it removes once a temporary
# folder has been made: before that, Python makes and removes a file of its own to find out where a temporary folder can go.
during='import os, runpy, signal, sys, tempfile
unlink, mkdtemp, made, sent = os.unlink, tempfile.mkdtemp, [], []
def make(*args, **kwargs):
    made.append(mkdtemp(*args, **kwargs))
    return made[-1]
def remove(*args, **kwargs):
    if made and not sent:
        sent.append(1)
        os.kill(os.getpid(), signal.SIGTERM)
    return unlink(*args, **kwargs)
tempfile.mkdtemp, os.unlink = make, remove
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")'
mkdir "$S/stop-during" "$S/stop-during/tmp"
o="$(TMPDIR="$S/stop-during/tmp" python3 -c "$during" "$C" marked "$S/names" 2> "$S/stop-during/err")"; rc=$?
is "marked, sent TERM while it removes its temporary folder: the exit is 143, the folder is gone, and it printed no answer and no complaint" "$rc [$(ls -A "$S/stop-during/tmp")] [$o] [$(cat "$S/stop-during/err")]" "143 [] [] []"
# The signal arrives while the folder is being made: after the system has made it, and before Python has noted it as a folder to
# remove. HUP, INT, and TERM wait until Python has the note, and the folder goes as the script ends. The stand-in sends the script TERM
# as soon as a folder has been made in the temp folder.
making='import os, runpy, signal, sys
mkdir, sent = os.mkdir, []
def make(path, *args, **kwargs):
    made = mkdir(path, *args, **kwargs)
    if not sent and os.path.dirname(os.path.realpath(path)) == os.path.realpath(os.environ["TMPDIR"]):
        sent.append(1)
        os.kill(os.getpid(), signal.SIGTERM)
    return made
os.mkdir = make
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")'
mkdir "$S/stop-making" "$S/stop-making/tmp"
o="$(TMPDIR="$S/stop-making/tmp" python3 -c "$making" "$C" marked "$S/names" 2> "$S/stop-making/err")"; rc=$?
is "marked, sent TERM while its temporary folder is being made: the exit is 143, the folder is gone, and it printed no answer and no complaint" "$rc [$(ls -A "$S/stop-making/tmp")] [$o] [$(cat "$S/stop-making/err")]" "143 [] [] []"
# The same with Python's warnings shown (-W default, as -X dev shows them): the folder is removed where the signal is handled, so
# Python finds none to remove, and none to warn of, as it ends.
mkdir "$S/stop-warned" "$S/stop-warned/tmp"
o="$(TMPDIR="$S/stop-warned/tmp" python3 -W default -c "$making" "$C" marked "$S/names" 2> "$S/stop-warned/err")"; rc=$?
is "marked, sent TERM while its temporary folder is being made, with Python's warnings shown: the same, and no warning" "$rc [$(ls -A "$S/stop-warned/tmp")] [$o] [$(cat "$S/stop-warned/err")]" "143 [] [] []"
# A folder that could not be made, with the signal waiting: the script ends on the signal, and on no error of Python's about a folder
# that is not there to remove. The stand-in sends the script TERM, which waits, and then fails to make the folder.
failing='import os, runpy, signal, sys, tempfile
def none(*args, **kwargs):
    os.kill(os.getpid(), signal.SIGTERM)
    raise OSError(28, "No space left on device")
tempfile.mkdtemp = none
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")'
o="$(python3 -W default -c "$failing" "$C" marked "$S/names" 2> "$S/stop-warned/err")"; rc=$?
is "marked, sent TERM while a temporary folder cannot be made: the exit is 143, and it printed no answer and no complaint" "$rc [$o] [$(cat "$S/stop-warned/err")]" "143 [] []"
# The signals that were held back while the folder was made are let go again, and no other: a caller that had one of them blocked
# still has it blocked, and only that one more than before.
o="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$C" <<'PYEOF'
import importlib.util, signal, sys
spec = importlib.util.spec_from_file_location("close_check", sys.argv[1]); cc = importlib.util.module_from_spec(spec); spec.loader.exec_module(cc)
def blocked():
    return set(signal.pthread_sigmask(signal.SIG_BLOCK, []))
before = blocked()
with cc.Scratch():
    free = blocked()
signal.pthread_sigmask(signal.SIG_BLOCK, [signal.SIGHUP])
with cc.Scratch():
    held = blocked()
print(free == before, held == before | {signal.SIGHUP})
PYEOF
)"
is "a temporary folder is made with the signals put back as they were: no more blocked than before, and HUP still blocked for a caller that had it blocked" "$o" "True True"
# HUP and TERM at the same instant, as when a terminal closes while a supervisor stops its children: the first one handled ends the
# script, and the other does nothing. Python prints a complaint of its own for a signal that is ignored by the time its turn comes.
both='import os, runpy, shutil, signal, sys
signal.signal(signal.SIGHUP, signal.SIG_DFL)   # this test may have been started with nohup
real = shutil.copyfile
def copyfile(*args, **kwargs):
    made = real(*args, **kwargs)
    signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGHUP, signal.SIGTERM})
    os.kill(os.getpid(), signal.SIGHUP)
    os.kill(os.getpid(), signal.SIGTERM)
    signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGHUP, signal.SIGTERM})
    return made
shutil.copyfile = copyfile
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")'
mkdir "$S/stop-both" "$S/stop-both/tmp"
o="$(TMPDIR="$S/stop-both/tmp" python3 -c "$both" "$C" marked "$S/names" 2> "$S/stop-both/err")"; rc=$?
is "marked, sent HUP and TERM at once: the exit is 129, the temporary folder is gone, and it printed no answer and no complaint" "$rc [$(ls -A "$S/stop-both/tmp")] [$o] [$(cat "$S/stop-both/err")]" "129 [] [] []"
# No temporary folder for the copy of the index.
o="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$C" "$S/names" 2>/dev/null <<'PYEOF'
import importlib.util, sys, tempfile
spec = importlib.util.spec_from_file_location("check", sys.argv[1])
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)
def none(*args, **kwargs):
    raise OSError(28, "No space left on device")
tempfile.mkdtemp = none
sys.exit(check.main(["close-check.py", "marked", sys.argv[2]]))
PYEOF
)"; is "marked, where no temporary folder can be made: an error that says so" "$? $o" "3 VERDICT: error (no temporary folder for a copy of the index of $S/names: No space left on device)"
# A checkout's path may hold a line break, a tab, and a carriage return. In a line that is printed each is a ?, so that the line stays
# one line of as many fields. Git is asked for its worktrees with -z, so that a path is read past a line break in it.
ctl="$S/odd"$'\n'"line"$'\t'"tab"$'\r'"cr"; git init -q "$ctl"; git -C "$ctl" symbolic-ref HEAD refs/heads/main; echo one > "$ctl/k"; g -C "$ctl" add -A; g -C "$ctl" commit -q -m base
git -C "$ctl" update-index --skip-worktree k; echo two > "$ctl/k"; echo new > "$ctl/u"
is "marked, in a checkout whose path holds a line break, a tab, and a carriage return: one line for the path, of four fields, with a ? for each" "$(python3 "$C" marked "$ctl")" "$(printf 'edited\t%s\tk\t M\nVERDICT: 1 marked path(s): 1 edited, 0 the same, and 0 that could not be told' "$S/odd?line?tab?cr")"
is "unpushed, in that checkout: its commit, its uncommitted file, and its marked file, each on one line of four fields" "$(python3 "$C" unpushed "$ctl" | sed '$d')" "$(printf 'unpushed\t%s\tbranch main\t1 commit(s) on no remote (this repository has no remote)\nuncommitted\t%s\tmain\t1 path(s)\nunwatched\t%s\tmain\t1 tracked path(s) marked assume-unchanged or skip-worktree (k): git status shows no edit to one' "$S/odd?line?tab?cr" "$S/odd?line?tab?cr" "$S/odd?line?tab?cr")"
broken="$S/br"$'\n'"oken"; git -C "$S/repo" worktree add -q -b broken "$broken" main; git -C "$broken" push -q origin broken
is "branches: a pushed branch checked out clean in a worktree whose path holds a line break: removable, on one line, with a ? for the line break" "$(python3 "$C" branches "$S/repo" origin/main broken)" "$(printf 'removable\tbroken\tall commits on origin/main; checked out, clean, in %s\nVERDICT: 1 removable, 0 to keep' "$S/br?oken")"
echo new > "$broken/v"
o="$(python3 "$C" unpushed "$S/repo")"; has "unpushed: a linked worktree whose path holds a line break is read, and its uncommitted file listed" "$o" "^uncommitted	$S/br\?oken	broken	1 path\(s\)$"
hasnt "unpushed: such a worktree is not called missing" "$o" "^missing worktree"
o="$(python3 "$C" branches "$S/repo" origin/main broken)"; has "branches: a pushed branch with an uncommitted file in a worktree whose path holds a line break: keep, for that file" "$o" "^keep	broken	1 uncommitted path\(s\) in $S/br\?oken$"
git -C "$S/repo" worktree remove --force "$broken"; git -C "$S/repo" branch -q -D broken
# A repository whose own path holds a line break: the temporary repository still borrows its objects, and a branch whose work the
# base holds under another commit is compared, and found there. The path is written to a file that git reads a line at a time.
git init -q --bare "$S/lf.git"; lfrepo="$S/lf"$'\n'"repo"; git init -q "$lfrepo"; git -C "$lfrepo" symbolic-ref HEAD refs/heads/main; commit "$lfrepo" base a.txt
git -C "$lfrepo" remote add origin "$S/lf.git"; git -C "$lfrepo" push -q origin main
git -C "$lfrepo" checkout -q -b landed; commit "$lfrepo" work b.txt; git -C "$lfrepo" checkout -q main
commit "$lfrepo" note c.txt; g -C "$lfrepo" cherry-pick landed >/dev/null 2>&1; git -C "$lfrepo" push -q origin main
o="$(python3 "$C" branches "$lfrepo" origin/main landed)"
has "branches, in a repository whose path holds a line break: an unpushed branch whose work the base holds is compared, and removable" "$o" "^removable	landed	origin/main has it as the branch left it, in [0-9a-f]{12}$"
# A path that ends in a space is read with its space: only the end of the line git printed is taken off.
spaced="$S/ends in a space "; git init -q "$spaced"; git -C "$spaced" symbolic-ref HEAD refs/heads/main; echo one > "$spaced/k"; g -C "$spaced" add -A; g -C "$spaced" commit -q -m base
git -C "$spaced" update-index --skip-worktree k; echo two > "$spaced/k"
is "marked and unpushed, in a checkout whose path ends in a space: the checkout is read, and named with its space" "$(marks_of "$spaced") $(python3 "$C" unpushed "$spaced" | grep -c "^unwatched	$spaced	main	")" "edited k  M| 1"
# A checkout whose name ends in a line break, beside one of the same name without it: each is answered for under its own name.
twin="$S/twin"; for t in "$twin" "$twin"$'\n'; do git init -q "$t"; echo one > "$t/k"; g -C "$t" add -A; g -C "$t" commit -q -m base; git -C "$t" update-index --skip-worktree k; done
echo two > "$twin"$'\n'"/k"
is "marked, in a checkout whose name ends in a line break, beside one of the same name without it: the edited one is answered for as edited, and the other as the same" "$(marks_of "$twin"$'\n') $(marks_of "$twin")" "edited k  M| same k|"
# An argument that is empty, as a variable that was not set leaves it, is an error for every subcommand. Git reads an empty name for a
# folder as the folder it runs in, and the answer would be for that one: the case runs in a checkout, where that answer is a clean one.
empty() { local o; o="$(cd "$S/repo" && python3 "$C" "$@" 2>/dev/null)"; is "$1 with an empty argument: exit and verdict" "$? $o" "3 VERDICT: error (an argument is empty, as a variable that was not set is)"; }
empty marked ""; empty unpushed ""; empty branches "" origin/main main; empty secrets ""; empty processes ""; empty ledger ""; empty boxes o/r ""; empty stop "" "Mon Jan  1 00:00:00 2001"
# A marked file whose name the index holds decomposed, as a commit made on Linux records it, in a checkout set to compose names, as
# `git init` sets one up on macOS: the entry is looked up under the name the index holds.
git init -q "$S/nfd"; git -C "$S/nfd" config core.precomposeunicode false; nfd="$(printf 'cafe\314\201.txt')"
echo one > "$S/nfd/$nfd"; echo one > "$S/nfd/plain"; g -C "$S/nfd" add -A; g -C "$S/nfd" commit -q -m base
git -C "$S/nfd" update-index --skip-worktree -- "$nfd" plain; git -C "$S/nfd" config core.precomposeunicode true
is "marked, a file whose name the index holds decomposed, in a checkout set to compose names: unedited, it reads the same" "$(marks_of "$S/nfd")" "same cafe?.txt|same plain|"
echo two > "$S/nfd/$nfd"
is "marked, a file whose name the index holds decomposed, in a checkout set to compose names: edited, it shows" "$(marks_of "$S/nfd")" "edited cafe?.txt  M|same plain|"
# A sparse checkout with a sparse index that is set to expect files outside its cone: such a file is in the checkout and marked, and
# the copy of the index holds its folder as one entry. The file's own entry is still found and written again.
git init -q "$S/outside"; mkdir "$S/outside/in" "$S/outside/out"; echo one > "$S/outside/in/k"; echo one > "$S/outside/out/g"; echo one > "$S/outside/out/h"
g -C "$S/outside" add -A; g -C "$S/outside" commit -q -m base
git -C "$S/outside" sparse-checkout set --cone --sparse-index in >/dev/null 2>&1; git -C "$S/outside" config sparse.expectFilesOutsideOfPatterns true
mkdir -p "$S/outside/out"; echo edited > "$S/outside/out/g"; echo one > "$S/outside/out/h"
is "the index of that checkout holds the folder outside the cone as one entry" "$(git -C "$S/outside" ls-files --sparse | tr '\n' '|')" "in/k|out/|"
is "marked, in a sparse checkout with a sparse index that expects files outside its cone: an edited file there shows, and an unedited one reads the same" "$(marks_of "$S/outside" 2>/dev/null)" "edited out/g  M|same out/h|"
# An error names the path it was given. An escape character in it would be acted on by a terminal, so it is printed as a ? too.
o="$(python3 "$C" unpushed "$S/no"$'\033'"[31mwhere" 2>&1)"; is "a folder that is not there, with an escape character in its name: exit" "$?" 3
has "a folder that is not there, with an escape character in its name: the error names it with a ? for the character" "$(verdict "$o")" "^VERDICT: error \(git rev-parse --is-bare-repository failed in $S/no\?\[31mwhere: "
hasnt "a folder that is not there, with an escape character in its name: neither line it printed holds the character" "$o" $'\033'
o="$(python3 "$C" unpushed "$S/no"$'\302\233'"31mwhere" 2>&1)"
has "a folder that is not there, with the control character U+009B in its name: the error names it with a ? for the character" "$(verdict "$o")" "^VERDICT: error \(git rev-parse --is-bare-repository failed in $S/no\?31mwhere: "
# An error message is put on one line before it is printed, so a tab or a line break in a path it names is a space there, and no ?.
o="$(python3 "$C" unpushed "$S/no"$'\n'"where"$'\t'"two  spaces" 2>&1)"
has "a folder that is not there, with a line break, a tab, and two spaces in its name: the error names it on one line, with one space for each" "$(verdict "$o")" "^VERDICT: error \(git rev-parse --is-bare-repository failed in $S/no where two spaces: "
# Only a run of spaces, tabs, and line breaks becomes a space there. Another control character is a ?, as in a path, and a no-break
# space or U+2028 stays as it is, though Python takes each of them for white space.
o="$(python3 "$C" unpushed "$S/no"$'\034'"a"$'\013'"b"$'\302\205'"c"$'\302\240'"d"$'\342\200\250'"e" 2>&1)"
has "a folder that is not there, with U+001C, a vertical tab, U+0085, a no-break space, and U+2028 in its name: the error names it with a ? for each of the first three, and with the other two as they are" "$(verdict "$o")" "^VERDICT: error \(git rev-parse --is-bare-repository failed in $S/no\?a\?b\?c"$'\302\240'"d"$'\342\200\250'"e: "
has "the same error: the complaint of git that follows names the folder the same way, with no character lost" "$(verdict "$o")" ": fatal: cannot change to '$S/no\?a\?b\?c"$'\302\240'"d"$'\342\200\250'"e': No such file or directory\)$"
# A git that has no -z for its list of worktrees is asked without it, and the worktrees are read as before.
mkdir "$S/no-z-bin"
printf '%s\n' '#!/bin/sh' 'case " $* " in *" worktree list --porcelain -z "*) echo "error: unknown switch" >&2; exit 129;; esac' "exec \"$(command -v git)\" \"\$@\"" > "$S/no-z-bin/git"; chmod +x "$S/no-z-bin/git"
o="$(PATH="$S/no-z-bin:$PATH" python3 "$C" unpushed "$S/repo")"; has "unpushed, under a git whose list of worktrees takes no -z: a linked worktree is still read" "$o" "^unwatched	$S/assumed	assumed	1 tracked path"
# A marked symlink whose target is gone is still in the checkout, and still a thing an edit can hide in.
git -C "$S/repo" worktree add -q -b linked "$S/linked" main; ln -s a.txt "$S/linked/l"; g -C "$S/linked" add l; g -C "$S/linked" commit -q -m "a link"; git -C "$S/linked" push -q origin linked
git -C "$S/linked" update-index --assume-unchanged l; rm "$S/linked/l"; ln -s no-such-file "$S/linked/l"
is "git status calls the worktree with the retargeted link clean" "$(git -C "$S/linked" status --porcelain)" ""
o="$(python3 "$C" branches "$S/repo" origin/main linked)"; has "a marked symlink that now points at nothing: keep, naming it" "$o" "^keep	linked	1 tracked path\(s\) in $S/linked marked assume-unchanged or skip-worktree \(l\), where git status shows no edit$"
# A file monitor that reports no change: git believes it, and status shows no edit, unless the monitor is left out.
git -C "$S/repo" worktree add -q -b quiet "$S/quiet" main; git -C "$S/quiet" push -q origin quiet
printf '%s\n' '#!/bin/sh' 'printf "token\0"' > "$S/says-nothing.sh"; chmod +x "$S/says-nothing.sh"
git -C "$S/repo" config core.fsmonitor "$S/says-nothing.sh"
git -C "$S/quiet" status --porcelain >/dev/null; git -C "$S/quiet" update-index --fsmonitor >/dev/null 2>&1; git -C "$S/quiet" status --porcelain >/dev/null
sleep 1; echo "an edit the monitor does not report" >> "$S/quiet/a.txt"
is "git status, asking the monitor, calls the edited worktree clean" "$(git -C "$S/quiet" status --porcelain)" ""
o="$(python3 "$C" branches "$S/repo" origin/main quiet)"; has "a pushed branch with an edit its file monitor does not report: keep" "$o" "^keep	quiet	1 uncommitted path\(s\) in $S/quiet$"
o="$(python3 "$C" unpushed "$S/repo")"; has "unpushed lists the edit the file monitor does not report" "$o" "^uncommitted	$S/quiet	quiet	1 path\(s\)$"
git -C "$S/repo" config --unset core.fsmonitor
for b in assumed skipped sparse linked quiet; do git -C "$S/repo" worktree remove --force "$S/$b"; git -C "$S/repo" branch -q -D "$b"; done

# --- branches: what the comparison must not be fooled by
pid="$S/pid"; git init -q --bare "$S/pid.git"; git init -q "$pid"; git -C "$pid" symbolic-ref HEAD refs/heads/main; git -C "$pid" config core.autocrlf false
printf 'cafe\n' > "$pid/l.txt"; printf 'a\n' > "$pid/e.txt"; seq 1 10 > "$pid/r.txt"; mkdir "$pid/sub" "$pid/inner"; echo i > "$pid/inner/i.txt"
printf '[submodule "sub"]\n\tpath = sub\n\turl = ./nowhere\n' > "$pid/.gitmodules"; g -C "$pid" add -A
# A gitlink with no repository behind it: enough for a commit that moves a submodule's pointer.
g -C "$pid" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub; g -C "$pid" commit -q -m base
git -C "$pid" remote add origin "$S/pid.git"; git -C "$pid" push -q origin main
for b in colour pointer pointer-landed latin crlf empty noted bigger newline one-file renamed two-kinds pointer-back; do git -C "$pid" branch "$b" main; done
git -C "$pid" checkout -q colour; commit "$pid" colour-work c.txt
git -C "$pid" checkout -q pointer; g -C "$pid" update-index --cacheinfo 160000,2222222222222222222222222222222222222222,sub; g -C "$pid" commit -q -m "move the pointer"
git -C "$pid" checkout -q pointer-landed; g -C "$pid" update-index --cacheinfo 160000,3333333333333333333333333333333333333333,sub; g -C "$pid" commit -q -m "move the pointer elsewhere"; moved="$(git -C "$pid" rev-parse HEAD)"
git -C "$pid" checkout -q latin; printf 'caf\351\n' > "$pid/l.txt"; g -C "$pid" commit -q -am "one byte that is not UTF-8"
git -C "$pid" checkout -q crlf; printf 'a\nb\r\n' > "$pid/e.txt"; g -C "$pid" commit -q -am "a line that ends in a carriage return"
git -C "$pid" checkout -q empty; g -C "$pid" commit -q --allow-empty -m "a message and no change"
git -C "$pid" checkout -q noted; commit "$pid" noted-work nt.txt; noted="$(git -C "$pid" rev-parse HEAD)"; g -C "$pid" commit -q --allow-empty -m "a note, and no change"
git -C "$pid" checkout -q bigger; commit "$pid" bigger-work big.txt
git -C "$pid" checkout -q newline; echo n > "$pid/$(printf 'two\nlines.txt')"; g -C "$pid" add -A; g -C "$pid" commit -q -m "a file name with a newline in it"; named="$(git -C "$pid" rev-parse HEAD)"
git -C "$pid" checkout -q one-file; commit "$pid" one-file-work o.txt; single="$(git -C "$pid" rev-parse HEAD)"
git -C "$pid" checkout -q renamed; git -C "$pid" mv r.txt r2.txt; g -C "$pid" commit -q -m "a rename"; renamed="$(git -C "$pid" rev-parse HEAD)"
git -C "$pid" checkout -q two-kinds; commit "$pid" two-kinds-work tk.txt; two_a="$(git -C "$pid" rev-parse HEAD)"
g -C "$pid" update-index --cacheinfo 160000,4444444444444444444444444444444444444444,sub; g -C "$pid" commit -q -m "and move the pointer"; two_b="$(git -C "$pid" rev-parse HEAD)"
git -C "$pid" checkout -q pointer-back; commit "$pid" pointer-back-work tb.txt; back_a="$(git -C "$pid" rev-parse HEAD)"
g -C "$pid" update-index --cacheinfo 160000,6666666666666666666666666666666666666666,sub; g -C "$pid" commit -q -m "move the pointer"
g -C "$pid" update-index --cacheinfo 160000,1111111111111111111111111111111111111111,sub; g -C "$pid" commit -q -m "and move it back"
git -C "$pid" checkout -q main
echo b >> "$pid/r.txt"; g -C "$pid" commit -q -am "the file changes before its rename lands"; g -C "$pid" cherry-pick "$renamed" >/dev/null; g -C "$pid" cherry-pick "$single" >/dev/null
printf 'caf\350\n' > "$pid/l.txt"; g -C "$pid" commit -q -am "another byte that is not UTF-8"
printf 'a\nb\n' > "$pid/e.txt"; g -C "$pid" commit -q -am "the same line, ending in a newline alone"
echo bigger-work >> "$pid/big.txt"; echo more > "$pid/other.txt"; g -C "$pid" add -A; g -C "$pid" commit -q -m "the same change, and one to another file"
g -C "$pid" cherry-pick "$two_a" >/dev/null; g -C "$pid" cherry-pick "$back_a" >/dev/null; g -C "$pid" cherry-pick "$two_b" >/dev/null; two_landed="$(git -C "$pid" rev-parse HEAD)"
g -C "$pid" update-index --cacheinfo 160000,1111111111111111111111111111111111111111,sub; g -C "$pid" commit -q -m "the base moves the pointer back"
g -C "$pid" cherry-pick "$named" >/dev/null; g -C "$pid" cherry-pick "$moved" >/dev/null; g -C "$pid" cherry-pick "$noted" >/dev/null
echo later >> "$pid/$(printf 'two\nlines.txt')"; g -C "$pid" commit -q -am "the file whose name holds a newline changes after it landed"
git -C "$pid" push -q origin main
all="colour pointer pointer-landed latin crlf empty noted bigger newline one-file renamed two-kinds pointer-back"
# shellcheck disable=SC2086  # the branch names are words
o="$(python3 "$C" branches "$pid" origin/main $all)"
has "a commit nowhere else: keep" "$o" "^keep	colour	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "a commit that only moves a submodule's pointer, to where the base's is not: keep" "$o" "^keep	pointer	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "a landed move of a submodule's pointer: removable" "$o" "^removable	pointer-landed	origin/main has it as the branch left it, in "
has "a commit one byte away from a landed one, where neither byte is UTF-8: keep, as a merge with conflicts" "$o" "^keep	latin	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "a commit that differs from a landed one only in a carriage return: keep" "$o" "^keep	crlf	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "a commit with a message and no change, which no merge can show: keep" "$o" "^keep	empty	1 commit\(s\) with a message and no change"
has "a landed commit followed by one with a message and no change: keep" "$o" "^keep	noted	1 commit\(s\) with a message and no change"
has "a landed commit, where the base's commit also changed another file: its work is on the base" "$o" "^removable	bigger	origin/main has it as the branch left it, in "
has "a landed commit to a file whose name holds a newline, changed on the base since: removable" "$o" "^removable	newline	origin/main has it as the branch left it, in "
has "a landed commit to one file: removable" "$o" "^removable	one-file	origin/main has it as the branch left it, in "
has "a landed rename of a file the base had changed first: removable" "$o" "^removable	renamed	origin/main has it as the branch left it, in "
has "a new file and a move of a submodule's pointer, landed as two commits: removable, in the one that moved the pointer" "$o" "^removable	two-kinds	origin/main has it as the branch left it, in ${two_landed:0:12}$"
has "a submodule's pointer moved and moved back within the branch: keep, naming the path" "$o" "^keep	pointer-back	1 path\(s\) it changed and then put back, or used only in between as a file's name \(sub\), and its own commits may be the only ones that hold what they were in between, and its head is on no remote$"
# The settings that decided what a comparison of patches read, as this one once was, those a merge
# obeys, and the one that hides a submodule's path from git's own diff.
for kv in log.follow=true diff.renames=false merge.renames=false color.ui=always diff.ignoreSubmodules=all diff.submodule=log diff.context=0 diff.relative=true merge.conflictStyle=diff3 submodule.sub.ignore=all; do git -C "$pid" config "${kv%%=*}" "${kv#*=}"; done
is "with submodule.sub.ignore=all, git's own diff shows nothing of a commit that moves the pointer" "$(git -C "$pid" diff-tree -r --name-only "$two_b~1" "$two_b")" ""
# shellcheck disable=SC2086
o2="$(GIT_DIFF_OPTS=-u0 python3 "$C" branches "$pid" origin/main $all 2>&1)"
is "the user's diff and merge settings change no answer" "$o2" "$o"
for kv in log.follow diff.renames merge.renames color.ui diff.ignoreSubmodules diff.submodule diff.context diff.relative merge.conflictStyle submodule.sub.ignore; do git -C "$pid" config --unset "$kv"; done

# --- branches: what a merge can show, and what could fake one
mrg="$S/mrg"; git init -q --bare "$S/mrg.git"; git init -q "$mrg"; git -C "$mrg" symbolic-ref HEAD refs/heads/main; git -C "$mrg" config core.autocrlf false
mkdir "$mrg/inner"; echo i > "$mrg/inner/i.txt"; seq 1 40 > "$mrg/p.txt"; { seq 1 2000; printf 'x\0a\n'; } > "$mrg/nul.txt"; seq 1 9 > "$mrg/s.txt"
printf 'A\nX\nB\n' > "$mrg/u.txt"; echo one > "$mrg/k.txt"; echo one > "$mrg/g.txt"; printf '\0\1\2\3' > "$mrg/bin.dat"; echo 'echo 1' > "$mrg/s1.sh"; echo 'echo 2' > "$mrg/s2.sh"
printf 'u.txt merge=union\nk.txt merge=keep\n' > "$mrg/.gitattributes"; g -C "$mrg" add -A; g -C "$mrg" commit -q -m base
git -C "$mrg" remote add origin "$S/mrg.git"; git -C "$mrg" push -q origin main
for b in nul place squash rebased partial zero union driver global undone merged eof colon mode blank many; do git -C "$mrg" branch "$b" main; done
on() { git -C "$mrg" checkout -q "$1"; }
on nul; { seq 1 2000; printf 'x\0TOPIC WORK\n'; } > "$mrg/nul.txt"; g -C "$mrg" commit -q -am "work after a NUL byte"
on place; { seq 1 5; echo same; seq 6 40; } > "$mrg/p.txt"; g -C "$mrg" commit -q -am "a line after line 5"
on squash; for n in 1 2 3; do echo "squash $n" >> "$mrg/s.txt"; echo "$n" > "$mrg/s$n.txt"; g -C "$mrg" add -A; g -C "$mrg" commit -q -m "squash $n"; done
on rebased; for n in 1 2 3; do commit "$mrg" "rebased $n" "r$n.txt"; done
on partial; for n in 1 2 3; do commit "$mrg" "partial $n" "q$n.txt"; done
on zero; commit "$mrg" added z.txt; git -C "$mrg" rm -q z.txt; g -C "$mrg" commit -q -m "and taken out again"
on union; printf 'A\nB\n' > "$mrg/u.txt"; g -C "$mrg" commit -q -am "the branch deletes X"
on driver; echo "branch work" > "$mrg/k.txt"; g -C "$mrg" commit -q -am "the branch rewrites k.txt"
on global; echo "branch work" > "$mrg/g.txt"; g -C "$mrg" commit -q -am "the branch rewrites g.txt"
on undone; commit "$mrg" "undone work" v.txt
on merged; commit "$mrg" "merged work" m.txt
on eof; printf 'a\nb' > "$mrg/eof.txt"; g -C "$mrg" add -A; g -C "$mrg" commit -q -m "no newline at the end"
on colon; echo o > "$mrg/:colon.txt"; g -C "$mrg" add -A; g -C "$mrg" commit -q -m "a file whose name git would read as a pathspec's magic"
on mode; printf '\0\1\2\4' > "$mrg/bin.dat"; chmod +x "$mrg/s1.sh"; g -C "$mrg" commit -q -am "a binary change, and one file made executable"
on blank; printf '\0\1\2\4' > "$mrg/bin.dat"; : > "$mrg/e1.txt"; g -C "$mrg" add -A; g -C "$mrg" commit -q -m "a binary change, and an empty file"
on many; mkdir "$mrg/many" "$mrg/more"; for n in $(seq 1 150); do echo "$n" > "$mrg/many/f$n.txt"; done; for n in $(seq 1 51); do echo "$n" > "$mrg/more/f$n.txt"; done
g -C "$mrg" add -A; g -C "$mrg" commit -q -m "201 files in two folders"
git -C "$mrg" checkout -q --orphan lone; g -C "$mrg" commit -q -m "a history of its own"
on main
{ seq 1 2000; printf 'x\0other\n'; } > "$mrg/nul.txt"; g -C "$mrg" commit -q -am "other work after the NUL byte"
{ seq 1 30; echo same; seq 31 40; } > "$mrg/p.txt"; g -C "$mrg" commit -q -am "the same line after line 30"
g -C "$mrg" merge -q --squash squash >/dev/null 2>&1; g -C "$mrg" commit -q -m "squash, as one commit"; squashed="$(git -C "$mrg" rev-parse HEAD)"
{ seq 1 9; echo "squash 1"; echo "squash two"; echo "squash 3"; } > "$mrg/s.txt"; g -C "$mrg" commit -q -am "the base changes a line the squash added"
g -C "$mrg" cherry-pick rebased~2 rebased~1 rebased >/dev/null; g -C "$mrg" cherry-pick partial~2 partial~1 >/dev/null
printf 'A\nZ\nB\n' > "$mrg/u.txt"; echo "base work" > "$mrg/k.txt"; echo "base work" > "$mrg/g.txt"; g -C "$mrg" commit -q -am "the base changes the same lines another way"
g -C "$mrg" cherry-pick undone >/dev/null; landed="$(git -C "$mrg" rev-parse HEAD)"; g -C "$mrg" revert --no-edit HEAD >/dev/null
git -C "$mrg" checkout -q -b pr main; g -C "$mrg" cherry-pick merged >/dev/null; on main; echo other > "$mrg/other.txt"; g -C "$mrg" add -A; g -C "$mrg" commit -q -m "main moves"
g -C "$mrg" merge -q --no-ff -m "merge the pull request" pr; merge="$(git -C "$mrg" rev-parse HEAD)"; echo later >> "$mrg/m.txt"; g -C "$mrg" commit -q -am "m.txt changes after it landed"
printf 'a\nb\n' > "$mrg/eof.txt"; g -C "$mrg" add -A; g -C "$mrg" commit -q -m "the same lines, with a newline at the end"
g -C "$mrg" cherry-pick colon >/dev/null; colon="$(git -C "$mrg" rev-parse HEAD)"; echo later >> "$mrg/:colon.txt"; g -C "$mrg" commit -q -am "that file changes after it landed"
printf '\0\1\2\4' > "$mrg/bin.dat"; chmod +x "$mrg/s2.sh"; : > "$mrg/e2.txt"; g -C "$mrg" add -A; g -C "$mrg" commit -q -m "the same binary change, another file made executable, and another empty file"
mkdir "$mrg/many"; echo u > "$mrg/many/unrelated.txt"; g -C "$mrg" add -A; g -C "$mrg" commit -q -m "another file in a folder the branch adds to"
g -C "$mrg" cherry-pick many >/dev/null; many="$(git -C "$mrg" rev-parse HEAD)"; echo later >> "$mrg/many/f1.txt"; g -C "$mrg" commit -q -am "one of the 201 changes after they landed"
# Three ways a repository can tell a merge to answer with one side's lines.
git -C "$mrg" config merge.keep.driver true; echo "u.txt merge=union" > "$mrg/.git/info/attributes"; git -C "$mrg" config diff.context 0
git -C "$mrg" push -q origin main
objects() { find "$mrg/.git/objects" -type f | sort | cksum; }
before="$(objects)"
o="$(GIT_DIFF_OPTS=-u0 python3 "$C" branches "$mrg" origin/main nul place squash rebased partial zero union driver undone merged eof colon mode blank many lone)"; is "branches, in the second repository: exit" "$?" 0
is "the merges added no object to the repository, and removed none" "$(objects)" "$before"
has "work after a NUL byte, where the base's line differs after it: keep" "$o" "^keep	nul	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "the base added the same line at another place in the file: keep" "$o" "^keep	place	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "three commits landed as one squashed commit, a line of which the base changed since: removable, in that commit" "$o" "^removable	squash	origin/main has it as the branch left it, in ${squashed:0:12}$"
has "three commits landed one by one: removable" "$o" "^removable	rebased	origin/main has it as the branch left it, in "
has "two of three commits landed: keep" "$o" "^keep	partial	3 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "commits that add up to no change, which no merge can show: keep" "$o" "^keep	zero	2 commit\(s\) that add up to no change"
has "a union attribute that would answer the merge with the base's lines: keep" "$o" "^keep	union	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "a merge driver that would answer the merge with the base's file: keep" "$o" "^keep	driver	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "work that landed and was undone on the base: removable, in the commit that holds it" "$o" "^removable	undone	origin/main has it as the branch left it, in ${landed:0:12}$"
has "work that reached the base in a merge commit: removable, in that commit" "$o" "^removable	merged	origin/main has it as the branch left it, in ${merge:0:12}$"
has "the same lines without the newline at the end: keep" "$o" "^keep	eof	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "a landed file whose name starts with a colon, changed on the base since: removable" "$o" "^removable	colon	origin/main has it as the branch left it, in ${colon:0:12}$"
has "a branch that shares no history with the base: keep" "$o" "^keep	lone	1 commit\(s\) on a history that origin/main does not share"
has "the base made the same binary change and made another file executable: keep" "$o" "^keep	mode	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "the base made the same binary change and added another empty file: keep" "$o" "^keep	blank	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
has "201 landed files, one changed on the base since: removable, found by asking about their two folders" "$o" "^removable	many	origin/main has it as the branch left it, in ${many:0:12}$"
is "branches, in the second repository: verdict" "$(verdict "$o")" "VERDICT: 6 removable, 10 to keep"
o="$(python3 "$C" branches --scan 0 "$mrg" origin/main many)"; has "past 200 paths the folders are asked about, so a commit to another file of a folder is listed too" "$o" "^keep	many	.*where 2 older commits change the same files"
o="$(python3 "$C" branches "$mrg/inner" origin/main squash)"; has "the repository given as one of its subfolders: work held by an earlier commit of the base is found" "$o" "^removable	squash	"
# Stopped while git makes a merge: the temporary repository the merges are made in goes with the script.
mkdir "$S/stop-merge-bin" "$S/stop-merge" "$S/stop-merge/tmp"
printf '%s\n' '#!/bin/sh' 'case " $* " in *" merge-tree "*) echo started > "$STARTED"; exec sleep 20;; esac' "exec \"$(command -v git)\" \"\$@\"" > "$S/stop-merge-bin/git"; chmod +x "$S/stop-merge-bin/git"
STARTED="$S/stop-merge/started" TMPDIR="$S/stop-merge/tmp" PATH="$S/stop-merge-bin:$PATH" python3 "$C" branches "$mrg" origin/main squash > "$S/stop-merge/out" 2> "$S/stop-merge/err" &
stopped=$!; started="$started $stopped"
for _ in $(seq 1 100); do [[ -e "$S/stop-merge/started" ]] && break; sleep 0.1; done
is "branches, under a git whose merge does not return: it was reached, with one temporary folder made" "$(cat "$S/stop-merge/started" 2>/dev/null) $(find "$S/stop-merge/tmp" -mindepth 1 -maxdepth 1 | grep -c .)" "started 1"
kill -TERM "$stopped" 2>/dev/null; wait "$stopped" 2>/dev/null; rc=$?; forget "$stopped"
is "branches, stopped by TERM: the exit is 143, its temporary repository is gone, and it printed no answer and no complaint" "$rc [$(ls -A "$S/stop-merge/tmp")] [$(cat "$S/stop-merge/out")] [$(cat "$S/stop-merge/err")]" "143 [] [] []"
mkdir "$S/stop-during-merge" "$S/stop-during-merge/tmp"
o="$(TMPDIR="$S/stop-during-merge/tmp" python3 -c "$during" "$C" branches "$mrg" origin/main squash 2> "$S/stop-during-merge/err")"; rc=$?
is "branches, sent TERM while it removes its temporary repository: the exit is 143, the repository is gone, and it printed no answer and no complaint" "$rc [$(ls -A "$S/stop-during-merge/tmp")] [$o] [$(cat "$S/stop-during-merge/err")]" "143 [] [] []"
o="$(python3 "$C" branches --scan 0 "$mrg" origin/main squash)"
has "--scan 0: only the base's newest commit is tried, and the line says so" "$o" "^keep	squash	3 commit\(s\) of work not found on origin/main, where 2 older commits change the same files and only the first 0 and the newest were tried \(--scan N tries more\)"
o="$(python3 "$C" branches "$mrg" origin/main squash --scan 1)"; has "--scan 1, given last: the oldest commit that changes the same files is the one tried" "$o" "^removable	squash	"
o="$(python3 "$C" branches --scan 2 "$mrg" origin/main partial)"; has "a scan that tried every commit does not say it stopped early" "$o" "^keep	partial	3 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
python3 "$C" branches --scan x "$mrg" origin/main squash >/dev/null 2>&1; is "--scan with a word for its number: exit" "$?" 3
python3 "$C" branches "$mrg" origin/main squash --scan >/dev/null 2>&1; is "--scan with nothing after it: exit" "$?" 3
# The user's own settings, which no repository holds: a merge driver, and the attribute that calls it.
mkdir -p "$S/home" "$S/xdg/git"; echo "g.txt merge=keep2" > "$S/home/attrs"; cp "$S/home/attrs" "$S/xdg/git/attributes"
printf '[merge "keep2"]\n\tdriver = true\n[core]\n\tattributesFile = %s\n' "$S/home/attrs" > "$S/home/.gitconfig"
printf '[merge "keep2"]\n\tdriver = true\n' > "$S/xdg/git/config"
o="$(HOME="$S/home" python3 "$C" branches "$mrg" origin/main global)"; has "a merge driver in the user's .gitconfig: keep" "$o" "^keep	global	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
o="$(XDG_CONFIG_HOME="$S/xdg" python3 "$C" branches "$mrg" origin/main global)"; has "a merge driver in the user's XDG configuration: keep" "$o" "^keep	global	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
o="$(GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=merge.keep2.driver GIT_CONFIG_VALUE_0=true GIT_CONFIG_KEY_1=core.attributesFile GIT_CONFIG_VALUE_1="$S/home/attrs" python3 "$C" branches "$mrg" origin/main global)"
has "a merge driver given in the environment: keep" "$o" "^keep	global	1 commit\(s\) of work found in none of the [0-9]+ commit\(s\) of origin/main that were tried"
# A git that fails one subcommand, standing in for one too old for the merge.
real_git="$(command -v git)"; mkdir "$S/no-merge" "$S/no-init"
printf '%s\n' '#!/bin/sh' 'for a in "$@"; do [ "$a" = merge-tree ] && { n=$(cat "${STUB_SEEN:-/dev/null}" 2>/dev/null); n=${n:-0}; echo $((n + 1)) > "${STUB_SEEN:-/dev/null}"; [ "$n" -ge "${STUB_AFTER:-0}" ] && { echo "$STUB_SAYS" >&2; exit "$STUB_EXIT"; }; }; done' "exec \"$real_git\" \"\$@\"" > "$S/no-merge/git"
printf '%s\n' '#!/bin/sh' 'for a in "$@"; do [ "$a" = init ] && { echo "fatal: cannot make a repository here" >&2; exit 128; }; done' "exec \"$real_git\" \"\$@\"" > "$S/no-init/git"
chmod +x "$S/no-merge/git" "$S/no-init/git"
# No git command in a repository asks its file monitor: with core.fsmonitor=true one that reads the index would start a daemon that outlives the check.
mkdir "$S/logged"; printf '%s\n' '#!/bin/sh' "printf '%s\\n' \"\$*\" >> \"$S/logged/log\"" "exec \"$real_git\" \"\$@\"" > "$S/logged/git"; chmod +x "$S/logged/git"
o="$(PATH="$S/logged:$PATH" python3 "$C" branches "$mrg" origin/main squash)"; has "under a git that logs its arguments: the answer is the same" "$o" "^removable	squash	origin/main has it as the branch left it, in "
PATH="$S/logged:$PATH" python3 "$C" unpushed "$mrg" >/dev/null
for sub in merge-tree "ls-files -v" status rev-list for-each-ref; do has "the log holds a $sub in a repository" "$(cat "$S/logged/log")" " -C .* $sub"; done
is "every git command is run in a repository with its file monitor off, but for the two that are run in none" "$(grep -vE -- '^-c core\.fsmonitor=false (--literal-pathspecs )?-C ' "$S/logged/log" | sed 's/^\(init --quiet --bare\) .*/\1/' | sort -u | tr '\n' '|')" "init --quiet --bare|rev-parse --local-env-vars|"
is "the script names git in three places: the one that every command in a repository goes through, and those two" "$(grep -c '"git"' "$C")" 3
o="$(STUB_SAYS="usage: git merge-tree <base-tree> <branch1> <branch2>" STUB_EXIT=129 PATH="$S/no-merge:$PATH" python3 "$C" branches "$mrg" origin/main rebased)"; is "a git that cannot make the merge: exit" "$?" 0
has "a git that cannot make the merge: keep, with git's complaint" "$o" "^keep	rebased	3 commit\(s\) that could not be compared with origin/main \(usage: git merge-tree"
o="$(STUB_SAYS="error: /far"$'\342\200\250'"away/objects: ignoring alternate object stores, nesting too deep" STUB_EXIT=128 PATH="$S/no-merge:$PATH" python3 "$C" branches "$mrg" origin/main rebased)"
has "a git whose complaint about the merge names a path with U+2028 in it: the reason holds the whole line" "$o" "^keep	rebased	3 commit\(s\) that could not be compared with origin/main \(error: /far"$'\342\200\250'"away/objects: ignoring alternate object stores, nesting too deep\)"
o="$(STUB_SAYS="fatal: not something we can merge" STUB_EXIT=1 PATH="$S/no-merge:$PATH" python3 "$C" branches "$mrg" origin/main rebased)"
has "a merge that fails with a conflict's exit code and prints no tree: keep, as one that could not be made" "$o" "^keep	rebased	3 commit\(s\) that could not be compared with origin/main \(fatal: not something we can merge"
o="$(STUB_SEEN="$S/merges-seen" STUB_AFTER=1 STUB_SAYS="fatal: unable to read tree" STUB_EXIT=128 PATH="$S/no-merge:$PATH" python3 "$C" branches "$mrg" origin/main partial)"
has "merges that cannot be made after the newest commit's: keep, and the line says how many and why" "$o" "^keep	partial	3 commit\(s\) of work found in none of the 3 commit\(s\) of origin/main that were tried: its newest, and each older one that changes the same files; 2 of those merges could not be made \(fatal: unable to read tree\), and its head is on no remote$"
o="$(PATH="$S/no-init:$PATH" python3 "$C" branches "$mrg" origin/main rebased)"; is "a temporary repository that cannot be made: exit" "$?" 0
has "a temporary repository that cannot be made: keep, with the reason" "$o" "^keep	rebased	3 commit\(s\) that could not be compared with origin/main \(git init failed"
mkdir "$S/no-info" "$S/no-vars"
printf '%s\n' '#!/bin/sh' "for a in \"\$@\"; do [ \"\$a\" = init ] && { \"$real_git\" \"\$@\" || exit; for made; do :; done; rmdir \"\$made/objects/info\"; exit 0; }; done" "exec \"$real_git\" \"\$@\"" > "$S/no-info/git"
printf '%s\n' '#!/bin/sh' 'for a in "$@"; do [ "$a" = --local-env-vars ] && { echo "fatal: no such option" >&2; exit 129; }; done' "exec \"$real_git\" \"\$@\"" > "$S/no-vars/git"
chmod +x "$S/no-info/git" "$S/no-vars/git"
o="$(PATH="$S/no-info:$PATH" python3 "$C" branches "$mrg" origin/main rebased)"; is "a temporary repository that cannot be written in: exit" "$?" 0
has "a temporary repository that cannot be written in: keep, with the reason" "$o" "^keep	rebased	3 commit\(s\) that could not be compared with origin/main \(cannot write in "
o="$(PATH="$S/no-vars:$PATH" python3 "$C" unpushed "$S/repo" 2>/dev/null)"; is "a git that cannot say which variables name a repository: exit" "$?" 3
has "a git that cannot say which variables name a repository: an error with git's words, not an answer" "$o" "^VERDICT: error .*--local-env-vars failed: fatal: no such option"

# --- branches: where the fork sits in the base, what only the branch's own commits hold, and history that is not as stored
hst="$S/hst"; git init -q --bare "$S/hst.git"; git init -q "$hst"; git -C "$hst" symbolic-ref HEAD refs/heads/main; git -C "$hst" config core.autocrlf false
git -C "$hst" remote add origin "$S/hst.git"
put() { printf '%s\n' "$2" > "$hst/$1"; }                                               # put FILE TEXT
swap() { sed "s/^$2\$/$3/" "$hst/$1" > "$hst/$1.new" && mv "$hst/$1.new" "$hst/$1"; }   # swap FILE LINE NEW-LINE
save() { g -C "$hst" add -A && g -C "$hst" commit -q -m "$1"; }
seq 1 20 > "$hst/f"; put a typo; put k keep; seq 1 9 > "$hst/r1"; seq 1 60 > "$hst/t"; seq 1 60 > "$hst/t2"; put z zed
seq 11 19 > "$hst/r3"; seq 1 30 > "$hst/t3"; seq 1 60 > "$hst/t4"; seq 1 40 > "$hst/m"; seq 1 50 > "$hst/q"; save base
# A side branch is merged into the base. Two branches had forked from it before that.
git -C "$hst" checkout -q -b side; swap f 10 RISKY; save "the side adds a line"; git -C "$hst" branch deep; put side2.txt more; save "the side goes on"
git -C "$hst" checkout -q main; swap f 1 ONE; save "the base moves"
g -C "$hst" merge -q --no-ff -m "merge the side" side >/dev/null
git -C "$hst" checkout -q -b undo side; swap f RISKY 10; save "take the side's line back out"
git -C "$hst" checkout -q -b stacked side; put stacked.txt s; save "stacked on the side"
git -C "$hst" checkout -q main
for b in parked parked-only steps local under cut took-back took-back-2 last renamed reworked under-still beside long many reverted dropped moved-twice restored; do git -C "$hst" branch "$b" main; done
put stacked.txt s; save "the stacked work, squashed"; stacked_at="$(git -C "$hst" rev-parse HEAD)"; echo more >> "$hst/stacked.txt"; save "and changed since"
put deep.txt d; save "the work from further down the side, squashed"; deep_at="$(git -C "$hst" rev-parse HEAD)"; echo more >> "$hst/deep.txt"; save "and changed since, too"
git -C "$hst" checkout -q deep; put deep.txt d; save "work cut from the side before its last commit"
git -C "$hst" checkout -q renamed; put draft.txt words; save "a draft"; git -C "$hst" mv draft.txt final.txt; save "under its final name"
git -C "$hst" checkout -q reworked; seq 1 20 > "$hst/old.py"; save "a helper"; git -C "$hst" mv old.py new.py; swap new.py 5 five; save "moved, and one line changed"
# A file moved away, and its name used again for other work that is then removed; and a file the fork had, changed, moved, and moved back as it was.
git -C "$hst" checkout -q moved-twice; seq 101 140 > "$hst/n"; save "a new file"; git -C "$hst" mv n mm; save "under another name"; seq 500 540 > "$hst/n"; save "other work under the first name"; git -C "$hst" rm -q n; save "park it"
git -C "$hst" checkout -q restored; seq 1 20 | sed 's/^/unique work /' >> "$hst/q"; save "work in a file"; git -C "$hst" mv q q2; save "move it"; git -C "$hst" mv q2 q; seq 1 50 > "$hst/q"; put h2 x; save "move it back without the work, with other work"
git -C "$hst" checkout -q parked; seq 1 500 > "$hst/experiment.py"; save "try something"; git -C "$hst" rm -q experiment.py; save "park it"; put a fixed; save "fix the typo"
git -C "$hst" checkout -q parked-only; seq 1 500 > "$hst/experiment.py"; save "try something"; git -C "$hst" rm -q experiment.py; save "park it"; put never.txt work; save "work that never lands"
git -C "$hst" checkout -q steps; put k kept-for-now; save "a first try"; put k kept; save "the final wording"
git -C "$hst" checkout -q local; put w work; save "work that is nowhere else"
git -C "$hst" checkout -q under; swap r1 5 five; save "edit a file the base is about to rename"
git -C "$hst" checkout -q took-back; swap t 10 ten; swap t 50 fifty; save "change two lines"; two_lines="$(git -C "$hst" rev-parse HEAD)"; swap t fifty 50; save "and put one of them back"
git -C "$hst" checkout -q took-back-2; swap t2 10 ten; swap t2 50 fifty; save "change two lines of another file"; two_more="$(git -C "$hst" rev-parse HEAD)"; swap t2 fifty 50; save "and put one of them back"
git -C "$hst" checkout -q last; put z branch; save "a file the base's newest commit changes too"
git -C "$hst" checkout -q under-still; swap r3 15 fifteen; save "edit another file the base is about to rename"
git -C "$hst" checkout -q beside; { seq 1 8; echo "print('debug')"; seq 9 30; } > "$hst/t3"; swap t3 20 twenty; save "a fix, with a debug line"
grep -v debug "$hst/t3" > "$hst/t3.new"; mv "$hst/t3.new" "$hst/t3"; save "take the debug line out"
git -C "$hst" checkout -q long; swap t4 10 ten; save "one line"; swap t4 20 twenty; save "another"; swap t4 30 thirty; swap t4 50 fifty; save "two more"; swap t4 fifty 50; save "and put the last one back"
git -C "$hst" checkout -q many; for n in "odd	name" p1 p2 p3; do put "$n" x; done; save "four files to try"; git -C "$hst" rm -q "odd	name" p1 p2 p3; save "and out again"; put many.txt m; save "the work"
git -C "$hst" checkout -q reverted; put flag.txt on; save "turn a flag on"; git -C "$hst" rm -q flag.txt; save "and off again"; put feature.txt f; save "the feature"
git -C "$hst" checkout -q dropped; sed '11,13d' "$hst/m" > "$hst/m.new"; mv "$hst/m.new" "$hst/m"; save "remove three lines"
git -C "$hst" checkout -q main; put a fixed; save "someone else fixes the typo"; put k kept; save "the final wording lands"
seq 101 140 > "$hst/mm"; save "the moved file lands"; put h2 x; save "the other work lands"
put final.txt words; save "the renamed draft lands"; seq 1 20 > "$hst/new.py"; swap new.py 5 five; save "the moved helper lands"
g -C "$hst" cherry-pick "$two_lines" >/dev/null; g -C "$hst" cherry-pick "$two_more" >/dev/null; took2="$(git -C "$hst" rev-parse HEAD)"
git -C "$hst" mv r1 r2; save "rename the file"; g -C "$hst" cherry-pick under >/dev/null; is "the edit landed on the renamed file" "$(grep -c '^five$' "$hst/r2")" 1
git -C "$hst" mv r3 r4; save "rename another file"; g -C "$hst" cherry-pick under-still >/dev/null; is "the other edit landed on its renamed file" "$(grep -c '^fifteen$' "$hst/r4")" 1
swap t3 9 nine; save "the base changes the line beside where the debug line was"; swap t3 20 twenty; save "the fix lands, squashed"
g -C "$hst" cherry-pick long~3 long~2 long~1 >/dev/null; swap t4 58 x; save "the base changes that file further down"; swap t4 59 y; save "and again"
g -C "$hst" cherry-pick reverted~2 reverted~1 reverted >/dev/null
{ seq 1 10; seq 14 30; seq 11 13; seq 31 40; } > "$hst/m"; save "the base moves three lines further down, in one commit"
swap r2 five FIVE; swap t2 ten TEN; put z base; save "and change that line again, with a line and a file two branches changed"
git -C "$hst" push -q origin main; tip="$(git -C "$hst" rev-parse origin/main)"
o="$(python3 "$C" branches "$hst" origin/main undo stacked parked steps local under took-back took-back-2 last deep renamed reworked under-still beside long many reverted dropped moved-twice restored)"; is "branches, in the third repository: exit" "$?" 0
has "a branch cut from a merged line before that line's last commit, squashed onto the base after the merge: removable" "$o" "^removable	deep	origin/main has it as the branch left it, in ${deep_at:0:12}$"
has "a file added and then renamed within the branch, landed under its last name: keep, since a move is not followed" "$o" "^keep	renamed	1 path\(s\) it changed and then put back, or used only in between as a file's name \(draft\.txt\), and its own commits may be the only ones that hold what they were in between, and its head is on no remote$"
has "a file added, then moved and changed in one commit, landed as it ended: keep" "$o" "^keep	reworked	1 path\(s\) it changed and then put back, or used only in between as a file's name \(old\.py\), and its own commits may be the only ones that hold what they were in between, and its head is on no remote$"
has "a file moved away, whose first name then held other work that was removed: keep, naming that name" "$o" "^keep	moved-twice	1 path\(s\) it changed and then put back, or used only in between as a file's name \(n\), and its own commits may be the only ones that hold what they were in between, and its head is on no remote$"
has "a file the fork had, changed, moved, and moved back without the change: keep, naming both names" "$o" "^keep	restored	2 path\(s\) it changed and then put back, or used only in between as a file's name \(q, q2\), and its own commits may be the only ones that hold what they were in between, and its head is on no remote$"
has "a branch that takes out what its fork added, where a commit of the base older than the fork never had it: keep" "$o" "^keep	undo	1 commit\(s\) of work found in none of the 2 commit\(s\) of origin/main that were tried: its newest, and each older one that changes the same files, and its head is on no remote$"
has "a branch forked from a commit that reached the base through a merge, squashed onto the base after it: removable" "$o" "^removable	stacked	origin/main has it as the branch left it, in ${stacked_at:0:12}$"
has "a file added and removed again within the branch, whose other work landed: keep, naming the file" "$o" "^keep	parked	1 path\(s\) it changed and then put back, or used only in between as a file's name \(experiment.py\), and its own commits may be the only ones that hold what they were in between, and its head is on no remote$"
o2="$(python3 "$C" branches "$hst" origin/main parked parked-only)"
has "the same file added and removed again in a branch whose other work never landed: keep, for that reason" "$o2" "^keep	parked-only	1 path\(s\) it changed and then put back, or used only in between as a file's name \(experiment.py\)"
is "and in the same words as the branch whose other work landed, so the line does not say whether the work landed" "$(sed -n 's/^keep	parked-only	//p' <<<"$o2")" "$(sed -n 's/^keep	parked	//p' <<<"$o2")"
is "the work that never landed is in no commit of the base" "$(git -C "$hst" ls-tree -r --name-only origin/main | grep -c '^never\.txt$')" 0
has "two steps in one file, the second of which landed: removable, since what a branch ends up changing is what is compared" "$o" "^removable	steps	origin/main has it as the branch left it, in [0-9a-f]{12}$"
has "work on no commit of the base: keep, and one commit was tried" "$o" "^keep	local	1 commit\(s\) of work found in none of the 1 commit\(s\) of origin/main that were tried"
has "work that landed under the name the base gave the file, and that the base then changed again: keep, since the commit that holds it changes none of the branch's paths" "$o" "^keep	under	1 commit\(s\) of work found in none of the 2 commit\(s\) of origin/main that were tried"
has "work that landed under the name the base gave the file, which the base's newest commit still has: removable" "$o" "^removable	under-still	origin/main has it as the branch left it, in ${tip:0:12}$"
partly="with a later one that does not merge there to nothing: it takes out part of an earlier one, which origin/main still has, or origin/main has changed the lines beside something it put in and took out, and its head is on no remote"
has "two lines changed and landed, then one of them put back in a commit that is nowhere else: keep, naming the base's newest commit, which has the line the old way" "$o" "^keep	took-back	2 commit\(s\) whose last state origin/main has \(in ${tip:0:12}\), $partly$"
has "the same, where the base's newest commit changed the other line again: keep, naming the commit that landed the two lines" "$o" "^keep	took-back-2	2 commit\(s\) whose last state origin/main has \(in ${took2:0:12}\), with a later one"
has "a line put in and taken out again, squashed, where the base changed the line beside it: keep, though nothing is missing, since git cannot merge the two" "$o" "^keep	beside	2 commit\(s\) whose last state origin/main has \(in ${tip:0:12}\), $partly$"
has "four commits, three of them landed one by one and the last nowhere: keep" "$o" "^keep	long	4 commit\(s\) whose last state origin/main has \(in ${tip:0:12}\), with a later one"
has "four paths changed and put back: three are named, one with its tab masked, and the rest counted" "$o" "^keep	many	4 path\(s\) it changed and then put back, or used only in between as a file's name \(odd\?name, p1, p2, and 1 more\), and its own commits may be the only ones that hold what they were in between, and its head is on no remote$"
has "a path changed and put back in a branch that landed commit by commit: keep, since nothing looks for what the path was in between" "$o" "^keep	reverted	1 path\(s\) it changed and then put back, or used only in between as a file's name \(flag\.txt\), and its own commits may be the only ones"
has "the removal of lines that the base moved further down in one commit: removable, which the usage text says is not seen" "$o" "^removable	dropped	origin/main has it as the branch left it, in "
# The start that failed for one commit of the base is tried second for the next: 4 merges for the newest commit,
# 1 each for the two that hold less than the branch ends with, and 2 each for the three that hold it.
: > "$S/long-merges"; STUB_SEEN="$S/long-merges" STUB_AFTER=100000 PATH="$S/no-merge:$PATH" python3 "$C" branches "$hst" origin/main long >/dev/null
is "a branch of four commits, tried in six commits of the base: merges made" "$(cat "$S/long-merges")" 12
has "a file that only the base's newest commit also changes: that commit is tried once and counted once" "$o" "^keep	last	1 commit\(s\) of work found in none of the 1 commit\(s\) of origin/main that were tried"
is "branches, in the third repository: verdict" "$(tail -n 1 <<<"$o")" "VERDICT: 5 removable, 15 to keep"
# History that this checkout alone tells differently: a replaced commit, an added parent, and a grafts file.
git -C "$hst" checkout -q --detach main; put w work; save "the base's newest commit, with the branch's file"
with_w="$(g -C "$hst" commit-tree -p "$(git -C "$hst" rev-parse "$tip^")" -m "stands in for the base's newest commit" "$(git -C "$hst" rev-parse 'HEAD^{tree}')")"
git -C "$hst" checkout -q main; git -C "$hst" replace "$tip" "$with_w"
o="$(python3 "$C" branches "$hst" origin/main local)"; has "a replace ref gives the base's newest commit a tree that holds the branch's file: keep" "$o" "^keep	local	1 commit\(s\) of work found in none of the 1 commit"
git -C "$hst" replace -d "$tip" >/dev/null
g -C "$hst" replace --graft "$tip" "$(git -C "$hst" rev-parse "$tip^")" local
is "with that replace ref, git itself reads the branch as merged" "$(git -C "$hst" rev-list --count origin/main..local)" 0
o="$(python3 "$C" branches "$hst" origin/main local)"; has "a replace ref gives the base's newest commit the branch as a parent: keep" "$o" "^keep	local	1 commit\(s\) of work found in none of the 1 commit"
git -C "$hst" replace -d "$tip" >/dev/null
echo "$tip $(git -C "$hst" rev-parse "$tip^") $(git -C "$hst" rev-parse local)" > "$hst/.git/info/grafts"
is "with a grafts file, git itself reads the branch as merged" "$(git -C "$hst" rev-list --count origin/main..local 2>/dev/null)" 0
o="$(python3 "$C" branches "$hst" origin/main local 2>/dev/null)"; has "a grafts file gives the base's newest commit the branch as a parent: keep" "$o" "^keep	local	1 commit\(s\) of work found in none of the 1 commit"
rm "$hst/.git/info/grafts"
# The caller's environment names another repository, where a branch of the same name has landed.
git -C "$hst" branch squash local
o="$(GIT_DIR="$mrg/.git" python3 "$C" branches "$hst" origin/main squash)"; has "GIT_DIR names another repository: the one given is the one read" "$o" "^keep	squash	1 commit\(s\) of work found in none of the 1 commit"
o="$(GIT_DIR="$mrg/.git" GIT_WORK_TREE="$mrg" python3 "$C" unpushed "$hst")"; has "GIT_DIR and GIT_WORK_TREE name another repository: unpushed reads the one given" "$o" "^unpushed	$hst	branch local	"
# A setting the caller gives git in the environment still reaches git: here the one that lets
# it read a repository another user owns, which git is told to take every repository for.
o="$(GIT_TEST_ASSUME_DIFFERENT_OWNER=1 python3 "$C" branches "$hst" origin/main local 2>/dev/null)"; is "a repository git refuses for its owner: exit" "$?" 3
has "a repository git refuses for its owner: the verdict is one line, with all that git said" "$(verdict "$o")" "^VERDICT: error \(.*dubious ownership.*safe\.directory"
o="$(GIT_TEST_ASSUME_DIFFERENT_OWNER=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*' python3 "$C" branches "$hst" origin/main local)"; is "the same, with safe.directory given in the environment: exit" "$?" 0
has "the same, with safe.directory given in the environment: the branch is read" "$o" "^keep	local	1 commit\(s\) of work found in none of the 1 commit"
o="$(GIT_TEST_ASSUME_DIFFERENT_OWNER=1 GIT_CONFIG_PARAMETERS="'safe.directory'='*'" python3 "$C" branches "$hst" origin/main local)"; is "the same, with safe.directory given the way \`git -c\` hands it on: exit" "$?" 0
has "the same, with safe.directory given the way \`git -c\` hands it on: the branch is read" "$o" "^keep	local	1 commit\(s\) of work found in none of the 1 commit"
# A merge git cannot make because an object is gone. Git prints advice about the grafts
# file before its complaint, and the complaint is what the line must hold.
gone="$S/gone"; git init -q --bare "$S/gone.git"; git init -q "$gone"; git -C "$gone" symbolic-ref HEAD refs/heads/main; git -C "$gone" config core.autocrlf false
git -C "$gone" remote add origin "$S/gone.git"; seq 1 20 > "$gone/f"; g -C "$gone" add -A; g -C "$gone" commit -q -m base; git -C "$gone" branch lost
sed 's/^2$/two/' "$gone/f" > "$gone/f.new" && mv "$gone/f.new" "$gone/f"; g -C "$gone" commit -q -am "the base changes one line"; git -C "$gone" push -q origin main
git -C "$gone" checkout -q lost; sed 's/^19$/nineteen/' "$gone/f" > "$gone/f.new" && mv "$gone/f.new" "$gone/f"; g -C "$gone" commit -q -am "the branch changes another"
git -C "$gone" checkout -q main; blob="$(git -C "$gone" rev-parse lost:f)"; mv "$gone/.git/objects/${blob:0:2}/${blob:2}" "$S/gone-blob"
o="$(python3 "$C" branches "$gone" origin/main lost)"; is "a merge that needs an object that is gone: exit" "$?" 0
has "a merge that needs an object that is gone: keep, with git's complaint, which names the object" "$o" "^keep	lost	1 commit\(s\) that could not be compared with origin/main \([^)]*$blob"
hasnt "a merge that needs an object that is gone: git's advice is not printed as its complaint" "$o" "hint:"
# Git's advice is told from its complaint by the word `hint:`, so git is asked for its own words in English, whatever language the
# caller reads. The stand-in is a git with translations: asked in any other language, it prints a line of advice in German.
mkdir "$S/de-git"; printf '%s\n' '#!/bin/sh' '[ "${LANGUAGE:-}" = en ] || echo "Hinweis: ein Rat" >&2' "exec \"$real_git\" \"\$@\"" > "$S/de-git/git"; chmod +x "$S/de-git/git"
o="$(LANGUAGE=de PATH="$S/de-git:$PATH" python3 "$C" branches "$gone" origin/main lost 2>&1)"
has "a caller who reads German: git is asked for English, and its complaint is the reason" "$o" "^keep	lost	1 commit\(s\) that could not be compared with origin/main \([^)]*$blob"
hasnt "a caller who reads German: no advice in German is printed" "$o" "Hinweis"
# Every git command is asked for English, the first one too, which asks git for the names of its own variables. The stand-in notes
# the language each call was given.
mkdir "$S/lang-git"; printf '%s\n' '#!/bin/sh' "echo \"\${LANGUAGE:-none} \$*\" >> \"$S/lang-git/asked\"" "exec \"$real_git\" \"\$@\"" > "$S/lang-git/git"; chmod +x "$S/lang-git/git"
LANGUAGE=de PATH="$S/lang-git:$PATH" python3 "$C" unpushed "$gone" >/dev/null 2>&1
LANGUAGE=de PATH="$S/lang-git:$PATH" python3 "$C" branches "$gone" origin/main lost >/dev/null 2>&1
LANGUAGE=de PATH="$S/lang-git:$PATH" python3 "$C" marked "$gone" >/dev/null 2>&1
# A marked path that was edited takes `marked` on to the two commands whose complaint it prints, update-index and status.
git init -q "$S/lang-marked"; echo one > "$S/lang-marked/f"; g -C "$S/lang-marked" add -A; g -C "$S/lang-marked" commit -q -m base
git -C "$S/lang-marked" update-index --assume-unchanged f; echo two > "$S/lang-marked/f"
LANGUAGE=de PATH="$S/lang-git:$PATH" python3 "$C" marked "$S/lang-marked" >/dev/null 2>&1
is "a caller who reads German: every git command of unpushed, branches, and marked is asked for English" "$(cut -d' ' -f1 "$S/lang-git/asked" | sort -u | tr '\n' ' ')" "en "
is "and marked, given a marked path that was edited, went on to update-index and status" "$(grep -c ' update-index --cacheinfo ' "$S/lang-git/asked" | tr -d ' ') $(grep -c ' status --porcelain -z ' "$S/lang-git/asked" | tr -d ' ')" "1 1"
# A git that fails at the merge and says nothing: the reason is its exit code.
mkdir "$S/mute-git"; printf '%s\n' '#!/bin/sh' 'for a in "$@"; do [ "$a" = merge-tree ] && exit 2; done' "exec \"$real_git\" \"\$@\"" > "$S/mute-git/git"; chmod +x "$S/mute-git/git"
has "a git that fails at a merge and says nothing: keep, with its exit code for a reason" "$(PATH="$S/mute-git:$PATH" python3 "$C" branches "$gone" origin/main lost)" "^keep	lost	1 commit\(s\) that could not be compared with origin/main \(git merge-tree exited 2\)"
# The same for a command whose output is read as bytes: here the one that lists the paths a branch's commits touch.
mkdir "$S/no-diff-tree"
printf '%s\n' '#!/bin/sh' 'for a in "$@"; do [ "$a" = diff-tree ] && { echo "hint: some advice" >&2; echo "hint: and more of it" >&2; echo "fatal: the complaint itself" >&2; exit 128; }; done' "exec \"$real_git\" \"\$@\"" > "$S/no-diff-tree/git"
chmod +x "$S/no-diff-tree/git"
o="$(PATH="$S/no-diff-tree:$PATH" python3 "$C" branches "$hst" origin/main local 2>/dev/null)"
has "a git that cannot list what a branch's commits touch: its complaint is on the line" "$o" "git diff-tree failed in [^:]*: fatal: the complaint itself"
hasnt "a git that cannot list what a branch's commits touch: its advice is not" "$o" "hint:"
# A worktree that cannot be read is a reason to keep its branch, and the run goes on.
git -C "$hst" worktree add -q "$S/hst-cut" cut 2>/dev/null; rm "$S/hst-cut/.git"
o="$(python3 "$C" branches "$hst" origin/main cut steps)"; is "a worktree that cannot be read: exit" "$?" 0
has "a worktree that cannot be read: its branch is kept, with git's complaint" "$o" "^keep	cut	its worktree cannot be read \(git status failed in "
has "a worktree that cannot be read: the branch named after it is still judged" "$o" "^removable	steps	"
# No temporary folder for the merges.
o="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$C" "$hst" <<'PYEOF'
import importlib.util, sys, tempfile
spec = importlib.util.spec_from_file_location("check", sys.argv[1])
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)
def none(*args, **kwargs):
    raise OSError(28, "No space left on device")
tempfile.mkdtemp = none
sys.exit(check.main(["close-check.py", "branches", sys.argv[2], "origin/main", "steps"]))
PYEOF
)"; is "no temporary folder can be made: exit" "$?" 0
has "no temporary folder can be made: the branch is kept, and the line says why" "$o" "^keep	steps	2 commit\(s\) that could not be compared with origin/main \(no temporary folder: No space left on device\), and its head is on no remote$"

# The temporary repository is made from no template: git's own holds an info/exclude and sample hooks.
o="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$C" "$hst" "$S/apart-made" <<'PYEOF'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("check", sys.argv[1])
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)
os.mkdir(sys.argv[3])
made, _ = check.apart(sys.argv[2], sys.argv[3])
print(sorted(name for name in os.listdir(made) if name in ("info", "hooks", "description")))
PYEOF
)"; is "the temporary repository holds nothing of git's template" "$o" "[]"
# A shallow clone: the commit a branch forked from is the oldest one the clone has.
sh="$S/shallow"; g clone -q --depth 1 --branch main "file://$S/hst.git" "$sh"
git -C "$sh" checkout -q -b landed; commit "$sh" landed-work l.txt
git -C "$sh" checkout -q -b unlanded main; commit "$sh" unlanded-work u.txt
git -C "$sh" checkout -q main; commit "$sh" base-work b.txt; g -C "$sh" cherry-pick landed >/dev/null; echo more >> "$sh/l.txt"; g -C "$sh" commit -q -am "the base changes the file again"; g -C "$sh" push -q origin main
is "the clone is shallow" "$(git -C "$sh" rev-parse --is-shallow-repository)" true
o="$(python3 "$C" branches "$sh" origin/main landed unlanded)"
has "in a shallow clone, a branch that forked from its oldest commit and landed: removable" "$o" "^removable	landed	origin/main has it as the branch left it, in [0-9a-f]{12}$"
has "in a shallow clone, work that is nowhere else: keep" "$o" "^keep	unlanded	1 commit\(s\) of work found in none of the 1 commit\(s\) of origin/main that were tried"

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
  12) cat <<'J'
{"state":"OPEN","body":"A paragraph.\n\n    <!--\n- [ ] after a comment marker four spaces in\n    -->\n- [ ] after that comment closes\n\t<!--\n- [ ] after a comment marker a tab in\n\t-->\n- [ ] after the second comment closes\n"}
J
  ;;
  13) cat <<'J'
{"state":"OPEN","body":"A line with a form feed in it\f- [ ] after a form feed, which ends no line\r\n- [ ] on a line that ends in a carriage return and a newline\r\n"}
J
  ;;
  14) cat <<'J'
{"state":"OPEN","body":"- [x] built\r- [ ] shipped, after a carriage return that stands alone\r```\r- [ ] inside a fence of such lines\r```\r- [ ] and after the fence\r"}
J
  ;;
  15) cat <<'J'
{"state":"OPEN","body":"- [ ] ship \u001b[2K\u001b[1Git\tby hand \u009b\u0008 done\n"}
J
  ;;
  16) cat <<'J'
{"state":"OPEN","body":"\ufeff- [ ] at the start of the description\n- [x] done\n\ufeff\ufeff- [ ] where a second text was joined on\n"}
J
  ;;
  17) cat <<'J'
{"state":"OPEN","body":"Summary.\n\n\ufeff```\n- [ ] behind a marked fence line\n```\n- [ ] in what GitHub shows as code\n"}
J
  ;;
  18) cat <<'J'
{"state":"OPEN","body":"Summary.\n\n\ufeff<!--\n- [ ] behind a marked comment line\n-->\n- [ ] after it\n"}
J
  ;;
  19) cat <<'J'
{"state":"OPEN","body":"```\n- [ ] inside\n\ufeff```\n- [ ] still inside\n```\n- [ ] after the fence\n"}
J
  ;;
  20) cat <<'J'
{"state":"OPEN","body":"\ufeff```\n- [ ] inside\n```\n- [ ] after a fence opened behind the mark\n"}
J
  ;;
  21) cat <<'J'
{"state":"OPEN","body":"\ufeff<!--\n- [ ] hidden\n-->\n- [ ] after a comment opened behind the mark\n"}
J
  ;;
  22) cat <<'J'
{"state":"OPEN","body":"<!--\n- [ ] in a comment\n\ufeff-->\n- [ ] after a comment closed behind a mark\n"}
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
o="$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 12)"
hasnt "a comment that opens four spaces in, where Markdown would read an indented code block, still hides its box" "$o" "four spaces in"
has "and the box after that comment closes is listed" "$o" "	after that comment closes"
hasnt "a comment that opens a tab in hides its box too" "$o" "a tab in"; has "and the box after it closes is listed" "$o" "	after the second comment closes"
o="$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 13)"
hasnt "a form feed ends no line, so what follows it is no box" "$o" "after a form feed"
has "a box on a line that ends in a carriage return and a newline is listed without them" "$o" "	on a line that ends in a carriage return and a newline$"
o="$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 14)"
is "boxes, a description whose lines end in a carriage return alone: the open boxes after a ticked one are listed, the one inside a fence is not, and no carriage return is printed" "$? $(tr '\n\r' '|!' <<<"$o")" "1 unticked	#14 (open)	shipped, after a carriage return that stands alone|unticked	#14 (open)	and after the fence|VERDICT: 2 unticked box(es)|"
# A box's text is printed with a ? for a control character, because a terminal obeys an escape sequence, and with its tabs.
is "boxes: a control character in a box's text is printed as ?, and a tab as it is" "$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 15 | head -n 1)" "unticked	#15 (open)	ship ?[2K?[1Git	by hand ?? done"
# A box behind a byte-order mark at the start of any line is listed.
is "boxes: a box on a line that starts with a byte-order mark is listed" "$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 16 | tr '\n' '|')" "unticked	#16 (open)	at the start of the description|unticked	#16 (open)	where a second text was joined on|VERDICT: 2 unticked box(es)|"
# A fence or a comment behind a mark is one only on the first line of the description, where GitHub's Markdown API drops the mark
# (asked on 2026-12-29). On a later line it reads the mark as text: the line opens nothing, and closes no fence, so the box after
# it is shown (#17, #18), and a fence it does not close goes on (#19). Behind the mark on the first line both open (#20, #21).
# A comment that is open ends at `-->` anywhere in a line, behind a mark or not (#22).
is "boxes: a fence or a comment behind a byte-order mark opens, and a fence closes, only where GitHub reads the line as one" "$(PATH="$S/bin:$PATH" python3 "$C" boxes o/r 17 18 19 20 21 22 | tr '\n' '|')" "unticked	#17 (open)	behind a marked fence line|unticked	#18 (open)	behind a marked comment line|unticked	#18 (open)	after it|unticked	#19 (open)	after the fence|unticked	#20 (open)	after a fence opened behind the mark|unticked	#21 (open)	after a comment opened behind the mark|unticked	#22 (open)	after a comment closed behind a mark|VERDICT: 7 unticked box(es)|"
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
# A line is numbered as grep -n numbers it: a form feed starts no new line.
printf 'one page\fand the next\n- [ ] an open line\n' > "$S/paged.md"
is "ledger: a line after one that holds a form feed keeps its number" "$(python3 "$C" ledger "$S/paged.md" | head -n 1)" "$S/paged.md:2	- [ ] an open line"
# Nor does a carriage return that stands alone, as a progress line holds one.
printf 'progress 10%%\rprogress 100%%\n- [ ] an open line\n' > "$S/returned.md"
is "the file with a carriage return has its open line where grep -n numbers it" "$(grep -n 'open line' "$S/returned.md" | cut -d: -f1)" 2
is "ledger: a line after one that holds a carriage return keeps its number" "$(python3 "$C" ledger "$S/returned.md" | head -n 1)" "$S/returned.md:2	- [ ] an open line"
printf -- '- [ ] a\r\n- [x] b\r\n- [ ] c\r\n' > "$S/crlf.md"
is "ledger: a file whose lines end in a carriage return and a line feed: each open line, by its number" "$(python3 "$C" ledger "$S/crlf.md" | tr '\n' '|')" "$S/crlf.md:1	- [ ] a|$S/crlf.md:3	- [ ] c|VERDICT: 2 line(s) to read|"
printf -- '- [ ] an open line\n' > "$S/two"$'\n'"lines.md"
is "ledger: a file whose name holds a line break is named on one line, with a ? for the line break" "$(python3 "$C" ledger "$S/two"$'\n'"lines.md")" "$(printf '%s:1\t- [ ] an open line\nVERDICT: 1 line(s) to read' "$S/two?lines.md")"
# A carriage return starts no new line for grep -n, and what follows one is still read by itself: a ticked box hides no open item
# that comes after it on the same line, and no carriage return is printed for a terminal to obey.
printf -- '- [x] done\r- [ ] still open\rTODO rotate the key\r' > "$S/old-mac.md"
o="$(python3 "$C" ledger "$S/old-mac.md")"
is "ledger: a file whose lines end in a carriage return alone: each open item after a ticked box is listed, under the one number grep -n gives the file, and no carriage return is printed" "$(tr -cd '\r' <<<"$o" | wc -c | tr -d ' ') $(tr '\n' '|' <<<"$o")" "0 $S/old-mac.md:1	- [ ] still open|$S/old-mac.md:1	TODO rotate the key|VERDICT: 2 line(s) to read|"
printf 'building\r- [ ] ship the release\n' > "$S/progress.md"
is "ledger: an unticked box after a carriage return, on a line that starts with something else: listed by itself" "$(python3 "$C" ledger "$S/progress.md" | tr '\n' '|')" "$S/progress.md:1	- [ ] ship the release|VERDICT: 1 line(s) to read|"
# A line is printed with a ? for a control character other than a tab: a terminal obeys an escape sequence, and one in a line could
# wipe out the file's name and the line's number before it.
printf -- '- [ ] esc \033[2K\033[1Ghidden\tkept \302\233\010 end\n' > "$S/controls.md"
is "ledger: a control character in a line is printed as ?, and a tab as it is" "$(python3 "$C" ledger "$S/controls.md" | head -n 1)" "$S/controls.md:1	- [ ] esc ?[2K?[1Ghidden	kept ?? end"
# A byte-order mark at the start of a line is no part of the line: at the start of a file, twice over, and where a second file was
# joined on. A ticked box behind one stays skipped, also when it holds a marked word.
printf '\357\273\277\357\273\277- [ ] first box\r\n- [x] second box\r\n\357\273\277- [ ] where a second file was joined on\n\357\273\277- [x] ticked, with a TODO in it\n' > "$S/bom.md"
is "ledger: a box on a line that starts with a byte-order mark is listed, and a ticked one is not" "$(python3 "$C" ledger "$S/bom.md" | tr '\n' '|')" "$S/bom.md:1	- [ ] first box|$S/bom.md:3	- [ ] where a second file was joined on|VERDICT: 2 line(s) to read|"
# A file saved as UTF-16 holds a NUL byte in each ASCII character. Read as UTF-8, none of its lines is a box or a marked line: it is refused.
printf '\377\376-\000 \000[\000 \000]\000 \000x\000\n\000' > "$S/utf16.md"
o="$(python3 "$C" ledger "$S/ledger.md" "$S/utf16.md" 2>/dev/null)"; is "ledger: a file that holds NUL bytes is refused, by name" "$? $(verdict "$o")" "3 VERDICT: error (cannot read $S/utf16.md as text: it holds a NUL byte, and may be saved as UTF-16)"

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
mkdir "$S/sec-odd"; echo k > "$S/sec-odd/two"$'\n'"lines.key"
is "secrets: a file whose name holds a line break is one line, with a ? for the line break" "$(python3 "$C" secrets "$S/sec-odd")" "$(printf 'secret-shaped\t%s\tits name\nVERDICT: 1 file(s) or folder(s) to read' "$S/sec-odd/two?lines.key")"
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
python3 -c 'import time; time.sleep(313)' "/$S/work/a-file" & by_slashes=$!; started="$started $by_slashes"
python3 -c 'import time; time.sleep(314)' "/nowhere/..$S/work/a-file" & by_dots=$!; started="$started $by_dots"
python3 -c 'import time; time.sleep(315)' "file://localhost$S/work/page.html" & by_host=$!; started="$started $by_host"
python3 -c 'import time; time.sleep(316)' "https://host.example/srv$S/work/page.html" & by_far=$!; started="$started $by_far"
python3 -c 'import time; time.sleep(317)' "$S//work/a-file" & by_inner=$!; started="$started $by_inner"
python3 -c 'import time; time.sleep(318)' "$S/./work/a-file" & by_dot=$!; started="$started $by_dot"
python3 -c 'import time; time.sleep(319)' "$S/nowhere/../work/a-file" & by_mid=$!; started="$started $by_mid"
python3 -c 'import time; time.sleep(320)' "it is in $S/work." & by_stop=$!; started="$started $by_stop"
python3 -c 'import time; time.sleep(321)' "$S/./work2/a-file" & by_dot2=$!; started="$started $by_dot2"
python3 -c 'import time; time.sleep(322)' "-I$S//work/include" & glued2=$!; started="$started $glued2"
python3 -c 'import time; time.sleep(323)' "[$S/./work]" & bracketed=$!; started="$started $bracketed"
python3 -c 'import time; time.sleep(324)' "is it $S//work?" & asked=$!; started="$started $asked"
python3 -c 'import time; time.sleep(325)' "-I$S//work2/include" & glued3=$!; started="$started $glued3"
python3 -c 'import time; time.sleep(326)' "ls $S/work*" & by_star=$!; started="$started $by_star"
python3 -c 'import time; time.sleep(333)' "PATH=/usr/bin:$S//work" & by_colon=$!; started="$started $by_colon"
python3 -c 'import time; time.sleep(334)' "(ls $S//work)" & by_paren=$!; started="$started $by_paren"
python3 -c 'import time; time.sleep(335)' "\`$S//work\`" & by_tick=$!; started="$started $by_tick"
python3 -c 'import time; time.sleep(336)' "look in $S//work!" & by_bang=$!; started="$started $by_bang"
python3 -c 'import time; time.sleep(337)' "{$S//work}" & by_brace=$!; started="$started $by_brace"
# A folder whose name holds a space is no one word of a command line, so only the search for it as it was given finds it.
mkdir -p "$S/my work"
python3 -c 'import time; time.sleep(327)' "/$S/my work/a-file" & sp_slashes=$!; started="$started $sp_slashes"
python3 -c 'import time; time.sleep(328)' "/nowhere/..$S/my work/a-file" & sp_dots=$!; started="$started $sp_dots"
python3 -c 'import time; time.sleep(329)' "/srv$S/my work/a-file" & sp_far=$!; started="$started $sp_far"
(cd "$S/elsewhere" && exec sleep 302) & other=$!; started="$started $other"
bash -c 'sleep 303 & wait' & parent=$!; started="$started $parent"
# Its parent exits at once, so it is left with none. It writes its own pid: a search by command line could find another process.
(cd "$S/work" && exec sh -c 'echo $$ > "$0"; exec sleep 304' "$S/orphan.pid" >/dev/null 2>&1 &)
for _ in $(seq 1 50); do [[ -s "$S/orphan.pid" ]] && break; sleep 0.3; done; sleep 0.3
grandchild="$(pgrep -P "$parent" | head -n 1)"; orphan="$(cat "$S/orphan.pid")"; started="$started $grandchild $orphan"
o="$(python3 "$C" processes "$S/work")"; is "processes running: exit" "$?" 1
has "a process whose directory is the folder" "$o" "^$in_dir	.*	cwd	"
is "processes, given the root folder: a process in a folder below it is found by its working directory" "$(python3 "$C" processes / | grep "^$in_dir	" | cut -f5,6)" "cwd	$S/work"
has "a process whose directory is under the folder" "$o" "^$in_sub	.*	cwd	"
has "a process that names the folder in its command" "$o" "^$by_cmd	.*	command	"
has "a process left with no parent is marked" "$o" "^$orphan	.*	ppid 1 orphan	"
hasnt "a process in a folder whose name only starts the same" "$o" "^$in_work2	"
hasnt "a process that names a folder whose name only starts the same" "$o" "^$by_cmd2	"
has "a command that names the folder just before a semicolon" "$o" "^$by_cmd3	.*	command	"
hasnt "a process that names a longer path that ends the same" "$o" "^$by_cmd4	"
has "a command that glues the folder to a one-letter option" "$o" "^$glued	.*	command	"
has "a command that names the folder in a file URL" "$o" "^$by_url	.*	command	"
has "a command that names the folder after a doubled slash" "$o" "^$by_slashes	.*	command	"
has "a command that reaches the folder through a .." "$o" "^$by_dots	.*	command	"
has "a command that names the folder in a URL with a host" "$o" "^$by_host	.*	command	"
hasnt "a URL whose path is a longer one that ends with the folder" "$o" "^$by_far	"
has "a command that writes the folder with a doubled slash inside it" "$o" "^$by_inner	.*	command	"
has "a command that writes the folder with a . inside it" "$o" "^$by_dot	.*	command	"
has "a command that writes the folder with a .. inside it" "$o" "^$by_mid	.*	command	"
has "a command that names the folder at the end of a sentence" "$o" "^$by_stop	.*	command	"
hasnt "a command that writes another folder with a . inside it" "$o" "^$by_dot2	"
has "a command that glues the folder, written with a doubled slash, to an option" "$o" "^$glued2	.*	command	"
has "a command that writes the folder with a . inside it, in brackets" "$o" "^$bracketed	.*	command	"
has "a command that writes the folder with a doubled slash, before a question mark" "$o" "^$asked	.*	command	"
hasnt "a command that glues another folder to an option" "$o" "^$glued3	"
has "a command that names the folder just before a star, which ends a name and no word" "$o" "^$by_star	.*	command	"
has "a command that writes the folder with a doubled slash, after another path and a colon" "$o" "^$by_colon	.*	command	"
has "a command that writes the folder with a doubled slash, before a closing parenthesis" "$o" "^$by_paren	.*	command	"
has "a command that writes the folder with a doubled slash, between backticks" "$o" "^$by_tick	.*	command	"
has "a command that writes the folder with a doubled slash, before an exclamation mark" "$o" "^$by_bang	.*	command	"
has "a command that writes the folder with a doubled slash, between braces" "$o" "^$by_brace	.*	command	"
o2="$(python3 "$C" processes "$S/my work")"; is "processes that name a folder with a space in its name: exit" "$?" 1
has "a command that names a folder with a space after a doubled slash" "$o2" "^$sp_slashes	.*	command	"
has "a command that reaches a folder with a space through a .." "$o2" "^$sp_dots	.*	command	"
hasnt "a command that names a longer path that ends with the folder with a space" "$o2" "^$sp_far	"
hasnt "a process elsewhere is not listed" "$o" "^$other	"
o2="$(bash -c 'cd "$1" && python3 "$0" processes "$1"; exit 0' "$C" "$S/work")"; hasnt "the shell that ran it, standing in the folder and naming it, is not listed" "$o2" "bash -c cd "
has "and the others still are" "$o2" "^$in_dir	"
start="$(awk -F'\t' -v p="$in_dir" '$1 == p {print $2}' <<<"$o")"
mkdir "$S/c-only"; printf '%s\n' '#!/bin/sh' '[ "$LC_ALL" = C ] || { echo "ps: asked in a locale other than C" >&2; exit 1; }' "exec \"$(command -v ps)\" \"\$@\"" > "$S/c-only/ps"; chmod +x "$S/c-only/ps"
if command -v lsof >/dev/null; then   # where there is a /proc, lsof is not asked, and need not be there
  printf '%s\n' '#!/bin/sh' '[ "$LC_ALL" = C ] || { echo "lsof: asked in a locale other than C" >&2; exit 1; }' "exec \"$(command -v lsof)\" \"\$@\"" > "$S/c-only/lsof"; chmod +x "$S/c-only/lsof"
fi
o="$(LC_ALL=en_US.UTF-8 PATH="$S/c-only:$PATH" python3 "$C" processes "$S/work" 2>/dev/null)"; is "ps is asked for its dates, and lsof for its names, in the C locale, whatever the caller's" "$(awk -F'\t' -v p="$in_dir" '$1 == p {print $2}' <<<"$o")" "$start"
o="$(python3 "$C" processes "$S/link")"
has "the folder given through a symlink: a command that names the real path" "$o" "^$by_cmd	.*command"
has "the folder given through a symlink: a command that names the link" "$o" "^$by_link	.*command"
has "the folder given through a symlink: a working directory" "$o" "^$in_dir	.*cwd"
o="$(python3 "$C" processes --descendants-of $$ "$S/work")"; has "a child of the given pid" "$o" "^$other	.*descendant"
has "a grandchild of the given pid" "$o" "^$grandchild	.*descendant"
sh -c 'exit 0' & gone=$!; wait "$gone"
o="$(python3 "$C" processes --descendants-of "$gone" 2>/dev/null)"; is "descendants of a pid that is not running: exit" "$?" 3; has "descendants of a pid that is not running: an error, not clean" "$o" "^VERDICT: error .*no such process is running"
o="$(bash -c 'python3 "$0" processes --descendants-of $$; exit $?' "$C")"; is "a pid with no other descendant: exit" "$?" 0; is "a pid with no other descendant: this script's own ps is not counted" "$(verdict "$o")" "VERDICT: clean"
# A folder whose path holds what lsof prints in another form: a backslash, a letter with an accent, a line break, another control
# character, and U+2028. A process whose working directory it is is found all the same, whether the caller's locale is C or a UTF-8
# one. A control character that lsof prints as a caret and a letter cannot be told from a caret and a letter of the name's own, and
# the control character U+001C is printed as a caret and a backslash, which reads as the start of another form. So what lsof printed
# is compared with the folder as lsof prints a name: a folder that holds a control character alone, one that holds both a control
# character and a caret before a letter, and one that holds U+001C before an n are each found. The directory is shown as lsof printed
# it, with what follows a backslash read back.
sep="$(printf '\342\200\250')"; odd1="$S/back\\slash café ^B"$'\n'"x${sep}y"; odd2="$S/ctl"$'\001'"x"; odd3="$S/mix"$'\001'"y^Bz"; odd4="$S/fs"$'\034'"n"; mkdir "$odd1" "$odd2" "$odd3" "$odd4"
(cd "$odd1" && exec sleep 340) & in_odd1=$!; started="$started $in_odd1"
(cd "$odd2" && exec sleep 341) & in_odd2=$!; started="$started $in_odd2"
(cd "$odd3" && exec sleep 343) & in_odd3=$!; started="$started $in_odd3"
(cd "$odd4" && exec sleep 347) & in_odd4=$!; started="$started $in_odd4"
for p in "$in_odd1" "$in_odd2" "$in_odd3" "$in_odd4"; do settled "$p"; done
# Where there is a /proc, the system names a working directory exactly, and the control character in it is printed as a ?. Where lsof
# is asked, U+001C and the n after it are shown as the caret and the line break that lsof's text for them reads back as.
ctl_a='^A'; fs_n='^?'; if [[ -d /proc/self ]]; then ctl_a='?'; fs_n='?n'; fi
# Where the system has no en_US.UTF-8 locale, a round in it would be a second round in the C locale: it is left out, and said so.
locs="C"; if grep -qiE '^en_US\.utf-?8$' <<<"$(locale -a 2>/dev/null)"; then locs="C en_US.UTF-8"; else echo "note: no en_US.UTF-8 locale here, so the cases in a UTF-8 locale are not run"; fi
for loc in $locs; do
  o="$(LC_ALL=$loc python3 "$C" processes "$odd1")"; is "processes, in the $loc locale, a folder with a backslash, an accent, a caret, a line break, and U+2028 in its name: the process in it is found by its working directory" "$? $(grep "^$in_odd1	" <<<"$o" | cut -f5,6)" "1 cwd	$S/back\\slash café ^B?x${sep}y"
  o="$(LC_ALL=$loc python3 "$C" processes "$odd2")"; is "processes, in the $loc locale, a folder with a control character in its name: the process in it is found by its working directory" "$? $(grep "^$in_odd2	" <<<"$o" | cut -f5,6)" "1 cwd	$S/ctl${ctl_a}x"
  o="$(LC_ALL=$loc python3 "$C" processes "$odd3")"; is "processes, in the $loc locale, a folder with both a control character and a caret before a letter in its name: the process in it is found by its working directory" "$? $(grep "^$in_odd3	" <<<"$o" | cut -f5,6)" "1 cwd	$S/mix${ctl_a}y^Bz"
  o="$(LC_ALL=$loc python3 "$C" processes "$odd4")"; is "processes, in the $loc locale, a folder with the control character U+001C before an n in its name: the process in it is found by its working directory" "$? $(grep "^$in_odd4	" <<<"$o" | cut -f5,6)" "1 cwd	$S/fs${fs_n}"
done
kill "$in_odd1" "$in_odd2" "$in_odd3" "$in_odd4" 2>/dev/null; wait "$in_odd1" "$in_odd2" "$in_odd3" "$in_odd4" 2>/dev/null; forget "$in_odd1"; forget "$in_odd2"; forget "$in_odd3"; forget "$in_odd4"
# A caret and an at-sign in a folder's name are those two characters. Read as a control character they would be the one byte that no
# path holds, which Python refuses in a path: the script would end on an error of Python's, whichever folder it was asked about.
mkdir "$S/pkg^@1.0" "$S/nobody-here"; (cd "$S/pkg^@1.0" && exec sleep 348) & in_at=$!; started="$started $in_at"; settled "$in_at"
o="$(python3 "$C" processes "$S/pkg^@1.0" 2>&1)"; is "processes, a folder with a caret and an at-sign in its name: the process in it is found by its working directory" "$? $(grep "^$in_at	" <<<"$o" | cut -f5,6)" "1 cwd	$S/pkg^@1.0"
o="$(python3 "$C" processes "$S/nobody-here" 2>&1)"; is "processes, asked about another folder while a process is in one with a caret and an at-sign in its name: clean, and nothing else printed" "$? $o" "0 VERDICT: clean"
kill "$in_at" 2>/dev/null; wait "$in_at" 2>/dev/null; forget "$in_at"
# An lsof that prints a name another way than lsof 4.91 does, here as it is, still has an ordinary folder found: what it printed is
# read back, which leaves such a name as it is, and compared with the folder. The name holds U+2028, which Python's splitlines()
# breaks a line at, so what lsof prints is cut into lines at a line feed alone.
mkdir "$S/raw-lsof" "$S/raw café${sep}x"; (cd "$S/raw café${sep}x" && exec sleep 349) & in_raw=$!; started="$started $in_raw"; settled "$in_raw"
printf '%s\n' '#!/bin/sh' "printf 'p%s\\nn/\\np%s\\nn%s\\n' \"\$PPID\" '$in_raw' '$S/raw café${sep}x'" > "$S/raw-lsof/lsof"; chmod +x "$S/raw-lsof/lsof"
o="$(PATH="$S/raw-lsof:$PATH" python3 "$C" processes "$S/raw café${sep}x")"; is "processes, with an lsof that prints a name as it is: the process in a folder with an accent and U+2028 in its name is found by its working directory" "$? $(grep "^$in_raw	" <<<"$o" | cut -f5,6)" "1 cwd	$S/raw café${sep}x"
kill "$in_raw" 2>/dev/null; wait "$in_raw" 2>/dev/null; forget "$in_raw"
# The same lsof, and a folder whose name it prints with a caret before a backslash: lsof 4.91 prints U+001C that way, and the name
# is compared as it was printed.
mkdir "$S/raw-lsof2" "$S/raw^\\q"; (cd "$S/raw^\\q" && exec sleep 366) & in_raw2=$!; started="$started $in_raw2"; settled "$in_raw2"
printf '%s\n' '#!/bin/sh' "printf 'p%s\\nn/\\np%s\\nn%s\\n' \"\$PPID\" '$in_raw2' '$S/raw^\\q'" > "$S/raw-lsof2/lsof"; chmod +x "$S/raw-lsof2/lsof"
o="$(PATH="$S/raw-lsof2:$PATH" python3 "$C" processes "$S/raw^\\q")"; is "processes, with an lsof that prints a name as it is: the process in a folder with a caret before a backslash in its name is found by its working directory" "$? $(grep "^$in_raw2	" <<<"$o" | cut -f5,6)" "1 cwd	$S/raw^\\q"
kill "$in_raw2" 2>/dev/null; wait "$in_raw2" 2>/dev/null; forget "$in_raw2"
# The probe's --list makes nothing, also when a folder is named, and an option it does not know is a usage error.
is "the probe's --list prints its fifty names and makes nothing, also when a folder is named" "$(python3 "$ROOT/tests/wrap-up/probe-processes-names.py" --list "$S/probe-never" | wc -l | tr -d ' ') $([[ -e "$S/probe-never" ]] && echo made || echo none)" "50 none"
python3 "$ROOT/tests/wrap-up/probe-processes-names.py" --list --bogus "$S/probe-never" >/dev/null 2>&1
is "the probe: an option it does not know is a usage error, with --list too" "$? $([[ -e "$S/probe-never" ]] && echo made || echo none)" "3 none"
# probe-processes-names.py asks the same of fifty names, under two Pythons and in two locales, and is run by hand. Its first three
# names are asked here, so that it stays able to run: U+001C, U+001C and a t, and a caret and a tab. The last two are printed alike.
if [[ ! -d /proc/self ]] && command -v lsof >/dev/null; then
  # The output goes to a file, here and wherever a case counts what the probe left running: a process left running would hold a
  # pipe open, and the count would wait until it had ended.
  python3 "$ROOT/tests/wrap-up/probe-processes-names.py" --script "$C" --quick --only 3 "$S/probe-names" > "$S/probe-names.out" 2>&1; rc=$?
  alive=0; while read -r p; do if [[ "$(ps -o command= -p "$p" 2>/dev/null)" == "/bin/sleep 900" ]]; then alive=$((alive + 1)); kill "$p" 2>/dev/null; fi; done < "$S/probe-names/PIDS"
  is "the probe of odd folder names, on its first three: nothing is missed or unexpected, the pair lsof prints alike is counted as stated, / finds all six processes, and none is left running" "$rc $(tail -n 3 "$S/probe-names.out" | cut -f3- | tr '\n' '|') $(wc -l < "$S/probe-names/PIDS" | tr -d ' ') $alive" "0 0 missed, 0 unexpected, 4 listed as the usage text states|asked for /: 0 of 6 missed|VERDICT: clean| 6 0"
  o="$(python3 "$ROOT/tests/wrap-up/probe-processes-names.py" --script "$C" --quick --only 1 "$S/work" 2>&1)"; rc=$?
  is "the probe refuses a folder that is there, and makes nothing in it" "$rc $o $([[ -e "$S/work/PIDS" ]] && echo written || echo untouched)" "3 VERDICT: error (cannot make $S/work: File exists) untouched"
  # A signal that arrives while the probe starts a process waits until that process is on the probe's list, so that it is stopped
  # with the others. The stand-in sends the probe TERM as soon as the second process is started, before the probe has its pid.
  starting='import os, runpy, signal, subprocess, sys
sent = getattr(signal, os.environ["SEND"])
if os.environ.get("IGNORED"):
    signal.signal(sent, signal.SIG_IGN)
popen, calls = subprocess.Popen, []
def start(*args, **kwargs):
    process = popen(*args, **kwargs)
    calls.append(process.pid)
    if len(calls) == 2:
        with open(os.environ["LAST"], "w") as f:
            f.write(str(process.pid))
        os.kill(os.getpid(), sent)
    return process
subprocess.Popen = start
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")'
  SEND=SIGTERM LAST="$S/probe-last" python3 -c "$starting" "$ROOT/tests/wrap-up/probe-processes-names.py" --script "$C" --quick --only 1 "$S/probe-stop" >/dev/null 2>&1; rc=$?
  last="$(cat "$S/probe-last")"; alive=0; if [[ "$(ps -o command= -p "$last" 2>/dev/null)" == "/bin/sleep 900" ]]; then alive=1; kill "$last" 2>/dev/null; fi
  is "the probe, sent TERM while it starts a process: the exit is 143, and that process is on its list and stopped" "$rc $(grep -c "^$last\$" "$S/probe-stop/PIDS") $alive" "143 1 0"
  # A signal the caller has ignored stays ignored, as HUP is under nohup: the probe runs to its end.
  o="$(SEND=SIGHUP IGNORED=1 LAST="$S/probe-last-hup" python3 -c "$starting" "$ROOT/tests/wrap-up/probe-processes-names.py" --script "$C" --quick --only 1 "$S/probe-nohup" 2>&1)"; rc=$?
  is "the probe, sent a HUP that its caller has ignored: it runs to its end" "$rc $(tail -n 1 <<<"$o")" "0 VERDICT: clean"
  # A signal that arrives as the probe begins to stop its processes only waits, and the probe ends with the exit it had. The
  # stand-in sends TERM as the first signal is set to be ignored, which is the second statement of the probe's `stop`.
  ending='import os, runpy, signal, sys
real, sent = signal.signal, []
def patched(sig, how):
    done = real(sig, how)
    if how is signal.SIG_IGN and not sent:
        sent.append(1)
        os.kill(os.getpid(), signal.SIGTERM)
    return done
signal.signal = patched
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")'
  python3 -c "$ending" "$ROOT/tests/wrap-up/probe-processes-names.py" --script "$C" --quick --only 1 "$S/probe-ending" > "$S/probe-ending.out" 2>&1; rc=$?
  left=0; while read -r p; do if [[ "$(ps -o command= -p "$p" 2>/dev/null)" == "/bin/sleep 900" ]]; then left=$((left + 1)); kill "$p" 2>/dev/null; fi; done < "$S/probe-ending/PIDS"
  is "the probe, sent TERM as it begins to stop its processes: it stops them all, and its verdict stands" "$rc $(tail -n 1 "$S/probe-ending.out") $left" "0 VERDICT: clean 0"
  # OUTDIR given in another case than the filesystem holds it in, where the filesystem takes one case for the other: a listing that
  # the usage text states is told by the folder's own name where the path lsof prints before it is OUTDIR, which the probe asks the
  # filesystem, and is still counted as stated. The seventh name is one of that pair.
  mkdir "$S/ProbeCase"
  if [[ -d "$S/probecase" ]]; then
    o="$(python3 "$ROOT/tests/wrap-up/probe-processes-names.py" --script "$C" --quick --only 7 "$S/probecase/out" 2>&1)"; rc=$?
    is "the probe, given OUTDIR in another case: a listing the usage text states is counted as stated, and none is unexpected" "$rc $(tail -n 1 <<<"$o") $(grep -c '	0 missed, 0 unexpected, 10 listed as the usage text states$' <<<"$o")" "0 VERDICT: clean 1"
  else echo "not run: 1 case of the probe, for want of a filesystem that takes one case for the other"; fi
  # The probe's own answers, by three stand-ins for close-check.py. One lists nothing: every process is MISSED. One lists every
  # process for every folder, and calls all names alike in an `as_lsof` of its own: the probe goes by what lsof prints, so only the
  # pair that lsof prints alike is counted as stated. One ends a process the probe started: the probe says so, and counts no miss.
  printf '%s\n' 'print("VERDICT: clean")' > "$S/lists-none.py"
  o="$(python3 "$ROOT/tests/wrap-up/probe-processes-names.py" --script "$S/lists-none.py" --quick --only 1 "$S/probe-none" 2>&1)"; rc=$?
  is "the probe, of a script that lists nothing: every process is missed, for its folder and for /" "$rc $(grep -c '^MISSED' <<<"$o") $(tail -n 3 <<<"$o" | cut -f3- | tr '\n' '|')" "1 4 4 missed, 0 unexpected, 0 listed as the usage text states|asked for /: 2 of 2 missed|VERDICT: 6 wrong|"
  printf '%s\n' 'import os, sys' 'def as_lsof(path):' '    return "alike"' 'if __name__ == "__main__":' '    with open(os.environ["PROBE_PIDS"]) as f:' '        print("".join(line.strip() + "\tx\n" for line in f) + "VERDICT: some")' '    sys.exit(1)' > "$S/lists-all.py"
  o="$(PROBE_PIDS="$S/probe-all/PIDS" python3 "$ROOT/tests/wrap-up/probe-processes-names.py" --script "$S/lists-all.py" --quick --only 3 "$S/probe-all" 2>&1)"; rc=$?
  is "the probe, of a script that lists every process for every folder: only the pair lsof prints alike is counted as stated" "$rc $(grep -c '^UNEXPECTED' <<<"$o") $(tail -n 3 <<<"$o" | cut -f3- | tr '\n' '|')" "1 8 0 missed, 8 unexpected, 4 listed as the usage text states|asked for /: 0 of 6 missed|VERDICT: 8 wrong|"
  printf '%s\n' 'import os, signal, subprocess, time' 'with open(os.environ["PROBE_PIDS"]) as f:' '    pid = f.read().split()[0]' 'os.kill(int(pid), signal.SIGKILL)' 'for _ in range(100):   # until the system has it as ended' '    if subprocess.run(["ps", "-o", "stat=", "-p", pid], capture_output=True, text=True).stdout.strip()[:1] in ("Z", ""):' '        break' '    time.sleep(0.1)' 'print("VERDICT: clean")' > "$S/ends-one.py"
  PROBE_PIDS="$S/probe-ended/PIDS" python3 "$ROOT/tests/wrap-up/probe-processes-names.py" --script "$S/ends-one.py" --quick --only 1 "$S/probe-ended" > "$S/probe-ended.out" 2>&1; rc=$?
  alive=0; while read -r p; do if [[ "$(ps -o command= -p "$p" 2>/dev/null)" == "/bin/sleep 900" ]]; then alive=$((alive + 1)); kill "$p" 2>/dev/null; fi; done < "$S/probe-ended/PIDS"
  is "the probe, when a process it started has ended: it says so, counts no miss, and leaves none running" "$rc $(grep -c '^MISSED' "$S/probe-ended.out") $(cat "$S/probe-ended.out") $alive" "3 0 VERDICT: error (pid $(head -n 1 "$S/probe-ended/PIDS"), which the probe started, has ended, as each does after fifteen minutes: start the probe again, and with --only or --quick if it cannot finish in that time) 0"
  # Where there is no /usr/bin/python3, or no en_US.UTF-8 locale, the probe says that it did not ask there, and makes no pass that
  # would be another pass a second time. The stand-in hides both from the probe. It is started in the C locale, so that the locale
  # the probe goes back to is not the one hidden.
  lacking='import locale, os, runpy, sys
exists, setlocale = os.path.exists, locale.setlocale
def no_system_python(path):
    return False if path == "/usr/bin/python3" else exists(path)
def no_locale(category, name=None):
    if name == "en_US.UTF-8":
        raise locale.Error("unsupported locale setting")
    return setlocale(category, name)
os.path.exists, locale.setlocale = no_system_python, no_locale
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")'
  LC_ALL=C python3 -c "$lacking" "$ROOT/tests/wrap-up/probe-processes-names.py" --script "$C" --only 1 "$S/probe-lacking" > "$S/probe-lacking.out" 2>&1; rc=$?
  is "the probe, where there is no /usr/bin/python3 and no en_US.UTF-8 locale: it says what it did not ask, and makes one pass" "$rc $(grep -c '^not asked	/usr/bin/python3	there is none$' "$S/probe-lacking.out") $(grep -c '^not asked	en_US.UTF-8	the system has no such locale$' "$S/probe-lacking.out") $(grep -c ' missed, .* unexpected, ' "$S/probe-lacking.out") $(tail -n 1 "$S/probe-lacking.out")" "0 1 1 1 VERDICT: clean"
fi
# Every byte a name can hold below 0x80, in one folder's name: lsof prints most of them in another form, and the folder is spelled as
# lsof prints a name before the two are compared, so a byte spelled another way than lsof prints it would leave the process unfound.
# Python makes the folder and stops the process it starts there: a shell is not sure to carry every one of these bytes in a variable.
o="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$C" "$S" <<'PYEOF'
import os, subprocess, sys, time
inside = os.path.join(os.fsencode(sys.argv[2]), b"every" + bytes(b for b in range(1, 128) if b != 0x2f), b"inside")
os.makedirs(inside)
p = subprocess.Popen(["sleep", "350"], cwd=inside)
try:
    time.sleep(0.5)
    out = subprocess.run([sys.executable, sys.argv[1], "processes", os.path.dirname(inside)], capture_output=True).stdout.decode("utf-8", "replace")
finally:
    p.terminate(); p.wait()
print([line.split("\t")[4] for line in out.split("\n") if line.startswith(f"{p.pid}\t")])
PYEOF
)"
is "processes, a folder whose name holds every byte below 0x80 but the slash: a process in a folder inside it is found by its working directory" "$o" "['cwd']"
# What lsof printed is compared with a folder as lsof prints a name, for a name that came from lsof. A name the system gave exactly,
# as /proc gives one, is compared as it is: a folder named with a caret and a letter is then not the folder named with the control
# character. The first line printed is one path with a byte of every form in it, as lsof prints it.
o="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$C" <<'PYEOF'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("close_check", sys.argv[1]); cc = importlib.util.module_from_spec(spec); spec.loader.exec_module(cc)
print(cc.as_lsof("a\\b\x08c\td\ne\x0cf\rg\x01h\x0bi\x1cj\x1fk\x7fl \u00e9^Z~" + os.fsdecode(b"\xff")))
ctl, caret, fs = "/nowhere/x\x01y", "/nowhere/x^Ay", "/nowhere/f\x1cn"
print(cc.is_under(caret, caret, [ctl]), cc.is_under(caret + "/in", caret + "/in", [ctl]), cc.is_under(caret, caret, [caret]),
      cc.is_under(cc.lsof_name("/nowhere/f^\\n"), "/nowhere/f^\\n", [fs]), cc.is_under(caret, None, [ctl]), cc.is_under(ctl, None, [ctl]),
      cc.is_under("/nowhere/x^Ayz", "/nowhere/x^Ayz", [ctl]), cc.lsof_name("a\\x41b\\x00c\\\\x7fd\\x7fe\\xc3\\xa9") == "a\\x41b\\x00c\\x7fd\x7fe\u00e9")
fs_x, fs_b = "/nowhere/k^\\x41", "/nowhere/k^\\\\\\"
print(cc.is_under(cc.lsof_name(fs_x), fs_x, ["/nowhere/k^A"]), cc.is_under(cc.lsof_name(fs_b), fs_b, ["/nowhere/k^\\\\"]),
      cc.is_under(cc.lsof_name(fs_x), fs_x, ["/nowhere/k\x1cx41"]), cc.is_under(cc.lsof_name(fs_b), fs_b, ["/nowhere/k\x1c\\"]))
raw, fs_only, caret_back = "/nowhere/a^\\q", "/nowhere/k^\\", "/nowhere/k^\\\\"
print(cc.is_under(cc.lsof_name(raw), raw, [raw]), cc.is_under(cc.lsof_name(raw + "/in"), raw + "/in", [raw]),
      cc.is_under(cc.lsof_name(fs_only), fs_only, ["/nowhere/k^\\"]), cc.is_under(cc.lsof_name(caret_back), caret_back, ["/nowhere/k\x1c"]))
here = os.path.dirname(os.path.abspath(sys.argv[1]))
missing = cc.as_stored("/nowhere/Not There") == "/nowhere/Not There"
cc.fcntl.__dict__.pop("F_GETPATH", None)
print(cc.complaint_of("hint: advice\nfatal: no /a\u2028b\u2028\n") == "fatal: no /a\u2028b\u2028", missing, cc.as_stored(here) == here)
PYEOF
)"
is "a path is spelled as lsof prints one, each byte in its form; what lsof printed is compared with that, for the folder itself, for what is inside it, for a folder named with the caret and the letter, and for U+001C before an n; an exact name is compared as it is; a longer name is no match; and what lsof printed is read back where lsof prints a byte that way, with two digits below 7f and a doubled backslash left as characters. Third line: U+001C is printed as a caret and a backslash, and the name read back from that can be the name of another folder, so it is compared only as lsof printed it, and no process in a folder named with U+001C and x41, or with U+001C and a backslash, is listed for one named with a caret and an A, or with a caret and two backslashes. Fourth line: what lsof printed with a caret before a backslash is also compared with the folders as it is, so that under an lsof that prints a name as it is a process in a folder named that way, or in one inside it, is found; under lsof 4.91 a process in a folder named with U+001C is then listed for a folder named with a caret and a backslash, and one in the folder named with a caret and a backslash is not listed for the folder named with U+001C. Fifth line: the complaint of git keeps every character of a path it names, a folder that is not there is looked for as it was given, and so is any folder where Python cannot ask for the stored name" "$o" 'a\\b\bc\td\ne\ff\rg^Ah^Ki^\j^_k\x7fl \xc3\xa9^Z~\xff
True True True True False True False True
False False True True
True True True False
True True True'
# The case above says what `as_lsof` gives, and not that lsof prints the same. For a name the filesystem takes, the cases with a
# process in such a folder say that. The filesystem here takes no name with the byte 0xff, so for that byte lsof is given a path
# that is not there: its complaint spells the name as it prints any name. A warning of lsof's may come before the complaint, so all
# that lsof says is searched.
if [[ ! -d /proc/self ]] && command -v lsof >/dev/null; then
  o="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$C" <<'PYEOF'
import importlib.util, os, subprocess, sys
spec = importlib.util.spec_from_file_location("close_check", sys.argv[1]); cc = importlib.util.module_from_spec(spec); spec.loader.exec_module(cc)
ghost = b"/nowhere/y\xff/ctl\x01/del\x7f/fs\x1cz/back\\slash"
said = subprocess.run(["lsof", ghost], env={**os.environ, "LC_ALL": "C"}, capture_output=True).stderr
want = cc.as_lsof(os.fsdecode(ghost))
print(True if want.encode() in said else (want, said))
PYEOF
)"
  is "lsof, given a path that is not there with the byte 0xff, a control character, the delete character, U+001C, and a backslash in it: its complaint spells the path as as_lsof does" "$o" True
fi
# A folder given in another case than the filesystem holds it in, or with an accented letter composed another way, where the filesystem
# takes the one for the other (as macOS's does): lsof prints the name the filesystem holds, and the folder is looked for under it.
has_getpath="$(python3 -c 'import fcntl; print(int(hasattr(fcntl, "F_GETPATH")))')"   # where Python can ask for the name the filesystem holds
mkdir "$S/Cased" "$S/$(printf 'cafe\314\201')"
if [[ -d "$S/cased" && "$has_getpath" == 1 ]]; then
  (cd "$S/Cased" && exec sleep 344) & in_cased=$!; started="$started $in_cased"; settled "$in_cased"
  o="$(python3 "$C" processes "$S/cased")"; is "processes, given a folder in another case than the filesystem holds it in: the process in it is found, under the name the filesystem holds" "$? $(grep "^$in_cased	" <<<"$o" | cut -f5,6)" "1 cwd	$S/Cased"
  kill "$in_cased" 2>/dev/null; wait "$in_cased" 2>/dev/null; forget "$in_cased"
fi
if [[ -d "$S/$(printf 'caf\303\251')" && "$has_getpath" == 1 ]]; then
  (cd "$S/$(printf 'cafe\314\201')" && exec sleep 345) & in_composed=$!; started="$started $in_composed"; settled "$in_composed"
  o="$(python3 "$C" processes "$S/$(printf 'caf\303\251')")"; is "processes, given a folder with an accented letter composed another way than the filesystem holds it: the process in it is found" "$? $(grep "^$in_composed	" <<<"$o" | cut -f5,6)" "1 cwd	$S/$(printf 'cafe\314\201')"
  kill "$in_composed" 2>/dev/null; wait "$in_composed" 2>/dev/null; forget "$in_composed"
fi
# A command line that names the folder as the filesystem holds it is found when the folder is given in another case.
if [[ -d "$S/cased" && "$has_getpath" == 1 ]]; then
  python3 -c 'import time; time.sleep(361)' "$S/Cased/a-file" & names_cased=$!; started="$started $names_cased"; settled "$names_cased"
  o="$(python3 "$C" processes "$S/cased")"; is "processes, given a folder in another case than the filesystem holds it in: a command line that names it as the filesystem holds it is found" "$(grep "^$names_cased	" <<<"$o" | cut -f5)" "command"
  kill "$names_cased" 2>/dev/null; wait "$names_cased" 2>/dev/null; forget "$names_cased"
fi
# On macOS a folder is also reached through /System/Volumes/Data, and lsof prints its name without that.
if [[ -d "/System/Volumes/Data$S/Cased" && "$has_getpath" == 1 ]]; then
  (cd "$S/Cased" && exec sleep 365) & in_data=$!; started="$started $in_data"; settled "$in_data"
  o="$(python3 "$C" processes "/System/Volumes/Data$S/Cased")"; is "processes, given a folder through /System/Volumes/Data: the process in it is found, under the name the filesystem gives the folder" "$? $(grep "^$in_data	" <<<"$o" | cut -f5,6)" "1 cwd	$S/Cased"
  kill "$in_data" 2>/dev/null; wait "$in_data" 2>/dev/null; forget "$in_data"
fi
# lsof's name for a working directory holds no symbolic link, so it is compared as it is. A link named as lsof prints another folder
# (a caret and a letter, for a control character) is not followed: the process in that folder is not in the one the link points at.
if [[ ! -d /proc/self ]] && command -v lsof >/dev/null; then
  mkdir "$S/sl"$'\001' "$S/sl-target"; ln -s "$S/sl-target" "$S/sl^A"
  (cd "$S/sl"$'\001' && exec sleep 367) & in_ctl=$!; started="$started $in_ctl"; settled "$in_ctl"
  o="$(python3 "$C" processes "$S/sl-target")"; is "processes, where a link is named as lsof prints another folder: the process in that folder is not listed for the folder the link points at" "$? $(verdict "$o")" "0 VERDICT: clean"
  o="$(python3 "$C" processes "$S/sl"$'\001')"; is "processes, where a link is named as lsof prints another folder: the process is listed for its own folder" "$? $(grep -c "^$in_ctl	" <<<"$o")" "1 1"
  kill "$in_ctl" 2>/dev/null; wait "$in_ctl" 2>/dev/null; forget "$in_ctl"
fi
# The name the filesystem holds is asked through the folder opened for search, or else for reading: a folder that may be entered and
# not listed, and one that may be listed and not entered, are both found when given in another case. A folder that may be neither is
# looked for as it was given, and the script goes on.
if [[ "$(id -u)" != 0 ]]; then   # root opens a folder whatever its mode says
  mkdir "$S/NoList" "$S/NoEnter" "$S/Shut"
  (cd "$S/NoList" && exec sleep 362) & in_nolist=$!; (cd "$S/NoEnter" && exec sleep 363) & in_noenter=$!; (cd "$S/Shut" && exec sleep 364) & in_shut=$!
  started="$started $in_nolist $in_noenter $in_shut"; settled "$in_nolist"; settled "$in_noenter"; settled "$in_shut"; chmod 311 "$S/NoList"; chmod 444 "$S/NoEnter"; chmod 000 "$S/Shut"
  o="$(python3 "$C" processes "$S/Shut" 2>&1)"; is "processes, given a folder that may be neither listed nor entered: the process in it is found, and the script ends on no error of Python's" "$? $(grep "^$in_shut	" <<<"$o" | cut -f5,6) $(grep -c Traceback <<<"$o")" "1 cwd	$S/Shut 0"
  if [[ -d "$S/cased" && "$has_getpath" == 1 ]]; then
    o="$(python3 "$C" processes "$S/nolist")"; is "processes, given in another case a folder that may be entered and not listed: the process in it is found" "$? $(grep "^$in_nolist	" <<<"$o" | cut -f5,6)" "1 cwd	$S/NoList"
    o="$(python3 "$C" processes "$S/noenter")"; is "processes, given in another case a folder that may be listed and not entered: the process in it is found" "$? $(grep "^$in_noenter	" <<<"$o" | cut -f5,6)" "1 cwd	$S/NoEnter"
  fi
  chmod 700 "$S/NoList" "$S/NoEnter" "$S/Shut"
  kill "$in_nolist" "$in_noenter" "$in_shut" 2>/dev/null; wait "$in_nolist" "$in_noenter" "$in_shut" 2>/dev/null; forget "$in_nolist"; forget "$in_noenter"; forget "$in_shut"
fi
# A command line may hold a form feed, which Python's splitlines() breaks a line at: what follows it is no row of ps. The stand-in
# adds one row to what ps prints, for a pid no system gives out, with a form feed and then what reads as the row of another.
mkdir "$S/ff-ps"; printf '%s\n' '#!/bin/sh' "\"$(command -v ps)\" \"\$@\" || exit" 'printf "99999998 %s 0 S Mon Dec 28 00:00:00 2026 x\f99999999 %s 0 S Mon Dec 28 00:00:00 2026 y\n" "$ANC" "$ANC"' > "$S/ff-ps/ps"; chmod +x "$S/ff-ps/ps"
o="$(ANC=$$ PATH="$S/ff-ps:$PATH" python3 "$C" processes --descendants-of $$)"; is "a row of ps whose command holds a form feed is one process, and what follows the form feed is none" "$(grep -c '^9999999[89]	' <<<"$o") $(grep -c '^99999998	' <<<"$o")" "1 1"
# A ps that prints a control character of a command line as it is (macOS's prints one in another, printable form, `^[` for the escape character):
# it is printed as ?, because a terminal obeys an escape sequence, and one in a command line could wipe out the pid and the start
# time before it, which `stop` is given. The stand-in adds a row with an escape sequence and a tab in its command.
mkdir "$S/esc-ps"; printf '%s\n' '#!/bin/sh' "\"$(command -v ps)\" \"\$@\" || exit" 'printf "99999997 %s 0 S Mon Dec 28 00:00:00 2026 x\033[2Ky\tz\n" "$ANC"' > "$S/esc-ps/ps"; chmod +x "$S/esc-ps/ps"
o="$(ANC=$$ PATH="$S/esc-ps:$PATH" python3 "$C" processes --descendants-of $$)"; is "a row of ps whose command holds an escape sequence: the escape character is printed as ?, and a tab as it is" "$(grep '^99999997	' <<<"$o" | cut -f7-)" "x?[2Ky	z"
if [[ ! -d /proc/self ]]; then
  mkdir "$S/no-lsof"; ln -s "$(command -v ps)" "$S/no-lsof/ps"
  o="$(PATH="$S/no-lsof" "$PY" "$C" processes "$S/work" 2>/dev/null)"; is "lsof missing, so working directories cannot be read: exit" "$?" 3; has "lsof missing: an error, not clean" "$o" "^VERDICT: error .*lsof"
  mkdir "$S/bad-lsof"; ln -s "$(command -v ps)" "$S/bad-lsof/ps"; printf '%s\n' '#!/bin/sh' 'printf "lsof: denied\342\200\250twice\n" >&2' 'exit 1' > "$S/bad-lsof/lsof"; chmod +x "$S/bad-lsof/lsof"
  o="$(PATH="$S/bad-lsof" "$PY" "$C" processes "$S/work" 2>/dev/null)"; is "lsof fails: exit" "$?" 3; has "lsof fails: an error with the whole first line of its words, which holds U+2028, and not clean" "$o" "^VERDICT: error .*denied"$'\342\200\250'"twice"
  mkdir "$S/mute-lsof"; ln -s "$(command -v ps)" "$S/mute-lsof/ps"; printf '%s\n' '#!/bin/sh' 'exit 1' > "$S/mute-lsof/lsof"; chmod +x "$S/mute-lsof/lsof"
  o="$(PATH="$S/mute-lsof" "$PY" "$C" processes "$S/work" 2>/dev/null)"; is "lsof fails and says nothing: an error that says so" "$? $(verdict "$o")" "3 VERDICT: error (lsof could not read working directories: it printed nothing)"
fi
o="$(python3 "$C" stop "$in_dir" "Mon Jan  1 00:00:00 2001")"; is "stop with another start time: exit" "$?" 1
has "stop with another start time: refused" "$o" "^VERDICT: refused .*reused"
is "stop with another start time: still alive" "$(kill -0 "$in_dir" 2>/dev/null && echo yes || echo no)" yes
# The ancestor asked about is a shell between this test and the script, and not this test: a script that stops it leaves the test to say so.
# shellcheck disable=SC2016  # the inner shell expands these
o="$(bash -c 'at="$(LC_ALL=C ps -o lstart= -p $$ | xargs)"; python3 "$1" stop $$ "$at"; echo "the shell lived, and the script exited $?"' _ "$C")"
has "stop a shell that the script runs under, with its true start time: refused" "$o" "^VERDICT: refused .*ancestors"
has "stop a shell that the script runs under: the shell lived, and the script exited 1" "$o" "^the shell lived, and the script exited 1$"
o="$(python3 "$C" stop "$in_dir" "$start")"; is "stop with the printed start time: exit" "$?" 0
is "stop with the printed start time: verdict" "$(verdict "$o")" "VERDICT: stopped (pid $in_dir)"
kill -KILL "$in_dir" 2>/dev/null; wait "$in_dir" 2>/dev/null; forget "$in_dir"   # the kill is for a failed stop, which would otherwise hang this wait
is "the others were left alone" "$(kill -0 "$by_cmd" 2>/dev/null && kill -0 "$other" 2>/dev/null && echo yes || echo no)" yes
o="$(python3 "$C" stop "$in_dir" "$start")"; is "stop a pid that has gone: exit" "$?" 0; has "stop a pid that has gone: said so" "$o" "^VERDICT: gone"
bash -c 'trap "echo term > \"$0\"; exit 0" TERM; while [ "$SECONDS" -lt 300 ]; do sleep 0.2; done' "$S/term.flag" & polite=$!; started="$started $polite"
bash -c 'trap "" TERM; while [ "$SECONDS" -lt 300 ]; do sleep 0.2; done' & deaf=$!; started="$started $deaf"; sleep 0.5
polite_start="$(started_at "$polite")"
o="$(python3 "$C" stop "$polite" "${polite_start/ /   }")"; is "a start time with extra spaces is the same start time" "$(verdict "$o")" "VERDICT: stopped (pid $polite)"
is "the signal sent is the one a process can catch" "$(cat "$S/term.flag" 2>/dev/null)" term
kill -KILL "$polite" 2>/dev/null; wait "$polite" 2>/dev/null; forget "$polite"   # the kill is for a failed stop, which would otherwise hang this wait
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
# Every pid this shell has now waited for is free for another process to get, so none of them stays in the list the EXIT trap kills.
# The orphan is no child of this shell, so `wait` does not cover it: look until it has gone.
started="$orphan"
for _ in $(seq 1 50); do kill -0 "$orphan" 2>/dev/null || break; sleep 0.2; done
started=""
o="$(python3 "$C" processes "$S/work" "$S/link")"; is "none left: exit" "$?" 0; is "none left: verdict" "$(verdict "$o")" "VERDICT: clean"
python3 "$C" processes "$S/no-such-dir" >/dev/null 2>&1; is "a folder that does not exist: exit" "$?" 3
python3 "$C" processes >/dev/null 2>&1; is "no folder and no pid: exit" "$?" 3

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
