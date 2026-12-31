#!/usr/bin/env bash
# test-probes.sh: tests five probes of close-check.py that are run by hand:
# probe-ledger-boxes-text.py, probe-scratch-signals.py, probe-git-language.py,
# probe-processes-links.py, and probe-boxes-github.py. (probe-processes-names.py
# has its cases in test-close-check.sh.) It also tests two checks of the probes
# themselves: sweep-probe-signals.py, which sends a signal before each line of
# a probe that starts processes, and probe-names-stated.py, which asks the names
# probe what it counts as stated.
#
# Usage: tests/wrap-up/test-probes.sh
# Exit 0 if every case passes. A probe that says `clean` whatever it is given
# proves nothing, so each probe is run on the script as it is, where it must
# say `clean`, and on a copy of the script broken in one way the probe is there
# to see, or on a stand-in for the script, where it must say what is wrong. Each
# must also print its usage line for arguments it cannot take, refuse a folder
# that is there, make nothing when the script it is given is not there, and end
# with exit 3 and a verdict, not a traceback, in a folder it cannot write in.
# The two probes that run git of their own are run where GIT_DIR names another
# repository, which must be left as it was. The links probe is sent TERM, and
# the sweep INT, and each must leave no process running. The sweep is also given
# a probe that does not end, which it must stop. A case that needs what
# the system lacks (lsof with no /proc, /System/Volumes/Data, a git that prints
# German) is not run, and a `not run:` line says so. It reaches no network: the
# probe that asks GitHub is given the renderings kept in rendered-by-github.
# Scratch folders are left under the system temp folder.

set -uo pipefail
# Under a git hook these would point this test's git commands at the caller's repository.
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/skills/wrap-up/close-check.py"
D="$ROOT/tests/wrap-up"
export PYTHONDONTWRITEBYTECODE=1
T="$(mktemp -d "${TMPDIR:-/tmp}/probes-test.XXXXXX")" && T="$(cd "$T" && pwd -P)"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | tail -n 6 | cut -c1-300 | sed 's/^/    /'; echo "  )"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then fail=$((fail + 1)); echo "FAIL: $1 (a line matches [$3])"; else pass=$((pass + 1)); fi; }
# A path as a pattern for `grep -E` that matches that path alone: a folder may be named `c++`.
lit() { printf '%s' "$1" | sed 's/[][\.|$(){}?+*^]/\\&/g'; }
verdict() { tail -n 1 <<<"$1"; }
# How many of the pids in the file $1, which a probe wrote as it started each process, are still one of its `/bin/sleep 900`
# processes. Each of those is then stopped. A pid alone is not asked: the probe has waited for its processes, so the system may
# have given a pid of theirs to another process since. A probe whose processes are counted has its output sent to a file: a
# process left running would hold a pipe open, and a command substitution would wait until it had ended.
alive() { local n=0 p; while read -r p; do if [[ "$(ps -o command= -p "$p" 2>/dev/null)" == "/bin/sleep 900" ]]; then n=$((n + 1)); kill "$p" 2>/dev/null; fi; done < "$1"; echo "$n"; }
# How many `sleep` processes have a working directory under the folder $1, as lsof shows them: one a probe started and did not
# note is in no PIDS file.
under() { lsof -a -c sleep -d cwd -Fn 2>/dev/null | grep -cF "n$1/"; }
# sent SIGNAL FILE COMMAND...: runs the command, sends it the signal once FILE is there and not empty (or after a minute), and
# exits as it did, with 128 and the signal's number where a signal ended it. A command started with `&` in a script ignores INT.
sent() { python3 - "$@" <<'EOF'
import os, signal, subprocess, sys, time
name, mark, command = sys.argv[1], sys.argv[2], sys.argv[3:]
child = subprocess.Popen(command)
for _ in range(600):
    if child.poll() is not None or (os.path.exists(mark) and os.path.getsize(mark)):
        break
    time.sleep(0.1)
if child.poll() is None:
    child.send_signal(getattr(signal, "SIG" + name))
code = child.wait()
sys.exit(code if code >= 0 else 128 - code)
EOF
}
# A repository of someone else's, as a git hook would name it in GIT_DIR. `victim` prints what a probe must leave as it was.
git init -q "$T/victim"; echo kept > "$T/victim/keep"; git -C "$T/victim" add keep
git -C "$T/victim" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "the victim's own commit"
victim() { echo "$(git -C "$T/victim" rev-list --count --all) $(git -C "$T/victim" symbolic-ref HEAD) $(git -C "$T/victim" remote | wc -l | tr -d ' ') $(git -C "$T/victim" ls-files -v | tr '\n' ' ')"; }
was="$(victim)"
hooked() { GIT_DIR="$T/victim/.git" GIT_WORK_TREE="$T/victim" GIT_INDEX_FILE="$T/victim/.git/index" "$@"; }
# A copy of the script, or of the file $4, at $1, with the one piece of its text $2 replaced by $3. The piece must be there exactly
# once: a copy that is not broken would have its probe say `clean`, and the case would fail for a reason that is hard to find.
broken() { python3 - "${4:-$C}" "$1" "$2" "$3" <<'EOF'
import os, sys
text = open(sys.argv[1]).read()
if text.count(sys.argv[3]) != 1:
    sys.exit(f"test-probes.sh: {sys.argv[3]!r} is in {os.path.basename(sys.argv[1])} {text.count(sys.argv[3])} times, and the test needs it once")
open(sys.argv[2], "w").write(text.replace(sys.argv[3], sys.argv[4]))
EOF
}

# --- arguments, and what each probe makes when it cannot run
for probe in probe-ledger-boxes-text.py probe-scratch-signals.py probe-git-language.py probe-processes-links.py probe-boxes-github.py; do
  kept=(); if [[ "$probe" == probe-boxes-github.py ]]; then kept=(--rendered "$D/rendered-by-github"); fi   # it asks GitHub without
  o="$(python3 "$D/$probe" 2>&1)"; is "$probe with no folder: exit" "$?" 3
  has "$probe with no folder: the usage line" "$o" "^Usage: tests/wrap-up/$probe "
  o="$(python3 "$D/$probe" --bogus "$T/never-$probe" 2>&1)"
  is "$probe with an option it does not know: exit 3, and nothing made" "$? $([[ -e "$T/never-$probe" ]] && echo made || echo none)" "3 none"
  mkdir "$T/there-$probe"
  o="$(python3 "$D/$probe" ${kept[@]+"${kept[@]}"} "$T/there-$probe" 2>&1)"
  is "$probe refuses a folder that is there, and makes nothing in it" "$? $o $(find "$T/there-$probe" -mindepth 1 | wc -l | tr -d ' ')" "3 VERDICT: error (cannot make $T/there-$probe: File exists) 0"
  o="$(python3 "$D/$probe" ${kept[@]+"${kept[@]}"} --script "$T/no-such.py" "$T/never-$probe" 2>&1)"
  is "$probe with a script that is not there: exit 3, and nothing made" "$? $o $([[ -e "$T/never-$probe" ]] && echo made || echo none)" "3 VERDICT: error (no script at $T/no-such.py) none"
  # A folder the probe can make and cannot write in, as under a umask that takes every permission away.
  o="$( (umask 777; python3 "$D/$probe" ${kept[@]+"${kept[@]}"} "$T/closed-$probe") 2>&1)"; rc=$?
  has "$probe in a folder it cannot write in: exit 3 and a verdict, with no traceback" "$rc $(verdict "$o") $(grep -c '^Traceback' <<<"$o")" "^3 VERDICT: error \(.*\) 0$"
  chmod 700 "$T/closed-$probe" 2>/dev/null
done

# --- probe-ledger-boxes-text.py
o="$(python3 "$D/probe-ledger-boxes-text.py" "$T/text" 2>&1)"; is "the text probe, of the script as it is: clean" "$? $(verdict "$o")" "0 VERDICT: clean"
has "the text probe asked ledger of its 37 files" "$o" "	ledger	37 of 37 files as wanted$"
has "the text probe asked boxes of its 32 descriptions" "$o" "	boxes	32 of 32 descriptions as wanted$"
# A script that passes over no byte-order mark: the boxes behind a mark are not listed.
broken "$T/no-mark.py" 'BOM = "\ufeff"' 'BOM = "~"'
o="$(python3 "$D/probe-ledger-boxes-text.py" --script "$T/no-mark.py" "$T/text-no-mark" 2>&1)"; rc=$?
has "the text probe, of a script that passes over no byte-order mark: wrong" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
has "the text probe names the file whose box was not listed" "$o" "^WRONG	.*	ledger mark-first-box	listed \[\], and it holds "
has "the text probe names the description whose box was not listed" "$o" "^WRONG	.*	boxes mark-at-start	listed \[\], and it holds "
# A script that prints an escape sequence as it is.
broken "$T/raw.py" 'def printable(text):' 'def printable(text):
    return text
def filtered(text):'
o="$(python3 "$D/probe-ledger-boxes-text.py" --script "$T/raw.py" "$T/text-raw" 2>&1)"; rc=$?
has "the text probe, of a script that prints a control character as it is: wrong" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
has "the text probe names the control characters printed" "$o" "^WRONG	.*	ledger escape-sequences	.*control characters printed: 0x1b, 0x8, 0x9b$"
# A script that numbers its lines from eight: each open line is listed, under a number that is not its line's.
broken "$T/numbers.py" 'for number, whole in enumerate(lines, 1):' 'for number, whole in enumerate(lines, 8):'
o="$(python3 "$D/probe-ledger-boxes-text.py" --script "$T/numbers.py" "$T/text-numbers" 2>&1)"; rc=$?
has "the text probe, of a script that gives each line another number: wrong" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
has "the text probe names the numbers listed and the ones the lines have" "$o" "^WRONG	.*	ledger ticked-then-open-cr-lf	listed \[\(8, '- \[ \] shipped'\), \(9, 'TODO rotate'\)\], and it holds \[\(1, '- \[ \] shipped'\), \(2, 'TODO rotate'\)\]$"
hasnt "the text probe, of that script: what boxes lists has no number, and is as wanted" "$o" "^WRONG	.*	boxes "
# A script that names a file without its folder: each open line is listed, under a name that is not the file's.
broken "$T/names.py" 'print(f"{plain(path)}:{number}\t{printable(line.strip())}")' 'print(f"{plain(os.path.basename(path))}:{number}\t{printable(line.strip())}")'
o="$(python3 "$D/probe-ledger-boxes-text.py" --script "$T/names.py" "$T/text-names" 2>&1)"; rc=$?
has "the text probe, of a script that names a file without its folder: wrong" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
has "the text probe names the name printed and the file" "$o" "^WRONG	.*	ledger mark-first-box	its lines are named \['mark-first-box\.md'\], and the file is '$(lit "$T/text-names/led/mark-first-box.md")'$"
# A script that prints a line with the space around it: the one file that holds such a line is wrong, and no other.
broken "$T/unstripped.py" 'print(f"{plain(path)}:{number}\t{printable(line.strip())}")' 'print(f"{plain(path)}:{number}\t{printable(line)}")'
o="$(python3 "$D/probe-ledger-boxes-text.py" --script "$T/unstripped.py" "$T/text-unstripped" 2>&1)"; rc=$?
has "the text probe, of a script that prints a line with the space around it: wrong" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
has "the text probe names the line as it was printed and as the file holds it" "$o" "^WRONG	.*	ledger space-around-a-line	listed \[\(1, '  - \[ \] behind two spaces  '\), \(2, '\\\\t- \[ \] behind a tab\\\\t'\)\], and it holds \[\(1, '- \[ \] behind two spaces'\), \(2, '- \[ \] behind a tab'\)\]$"
hasnt "the text probe, of that script: no other file or description is wrong" "$o" "^WRONG	.*	(boxes|ledger,|ledger [^s]|ledger s[^p])"

# --- probe-scratch-signals.py
o="$(hooked python3 "$D/probe-scratch-signals.py" --quick "$T/signals" 2>&1)"; is "the signals probe, of the script as it is, where GIT_DIR names another repository: clean" "$? $(verdict "$o")" "0 VERDICT: clean"
is "the signals probe left that repository as it was" "$(victim)" "$was"
has "the signals probe ran every moment under three settings of Python's warnings, and counted the stated warnings" "$o" "	24 runs, 0 odd, 4 with the warning that \`Scratch\` states$"
# A script that leaves the rest of its temporary folder when a signal arrives while the folder is removed.
broken "$T/leaves.py" '            shutil.rmtree(self.name, ignore_errors=True)' '            pass'
o="$(python3 "$D/probe-scratch-signals.py" --quick --script "$T/leaves.py" "$T/signals-leaves" 2>&1)"; rc=$?
has "the signals probe, of a script that leaves the rest of the folder: odd" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* odd$"
has "the signals probe names the moment and what was left" "$o" "^ODD	.*	no flag	SIGTERM	as the folder itself is removed	left \['tmp[^']*'\]$"
# A stand-in in which no moment comes: the probe says that it could not run, and does not say clean.
printf '%s\n' 'print("VERDICT: clean")' > "$T/no-folder.py"
o="$(python3 "$D/probe-scratch-signals.py" --quick --script "$T/no-folder.py" "$T/signals-none" 2>&1)"; rc=$?
has "the signals probe, of a script that makes no temporary folder: it could not run" "$rc $(verdict "$o")" "^3 VERDICT: error \(the moment '.*' never came under "

# --- probe-git-language.py
o="$(hooked python3 "$D/probe-git-language.py" "$T/language" 2>&1)"; rc=$?
if [[ "$rc" -eq 3 && "$(verdict "$o")" == "VERDICT: error (this git prints no German"* ]]; then
  echo "not run: 9 cases of the language probe, for want of a git that prints German"
else
  is "the language probe, of the script as it is, where GIT_DIR names another repository: clean" "$rc $(verdict "$o")" "0 VERDICT: clean"
  is "the language probe left that repository as it was" "$(victim)" "$was"
  is "the language probe asked its seven questions under each of its nine settings" "$(grep -c '	7 questions, 0 answered otherwise than in C$' <<<"$o")" 9
  # A script that passes git's words on in the caller's language only where `marked` could not tell.
  broken "$T/marked-language.py" 'env = {**git_env(), "GIT_INDEX_FILE": copy,' 'env = {**git_env(), "LANGUAGE": os.environ.get("LANGUAGE", ""), "GIT_INDEX_FILE": copy,'
  o="$(python3 "$D/probe-git-language.py" --script "$T/marked-language.py" "$T/language-marked" 2>&1)"; rc=$?
  has "the language probe, of a script whose marked asks git in the caller's language: differs" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* differ$"
  has "the language probe names the question that makes marked pass a complaint on" "$o" "^DIFFERS	LANG is German	marked unreadable	exit 1, and 1 in C: "
  hasnt "the language probe, of that script: no other question differs" "$o" "^DIFFERS	[^	]*	(branches|unpushed|marked marked)"
  # A script that answers nothing agrees with itself under every setting: the probe says that it could not run.
  printf '%s\n' 'raise SystemExit("this script answers nothing")' > "$T/answers-nothing.py"
  o="$(python3 "$D/probe-git-language.py" --script "$T/answers-nothing.py" "$T/language-nothing" 2>&1)"; rc=$?
  has "the language probe, of a script that answers nothing: it could not run" "$rc $(verdict "$o")" "^3 VERDICT: error \(in the C locale the script did not answer \`branches gone origin/main lost\` as this probe asks it to \(exit 1, "
  # A script that asks git in the language its caller reads.
  broken "$T/callers-language.py" '"LANGUAGE": "en"}' '"LANGUAGE": os.environ.get("LANGUAGE", "")}'
  o="$(python3 "$D/probe-git-language.py" --script "$T/callers-language.py" "$T/language-callers" 2>&1)"; rc=$?
  has "the language probe, of a script that asks git in the caller's language: differs" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* differ$"
  has "the language probe names the setting, the question, and git's words" "$o" "^DIFFERS	LANG is German	branches gone origin/main lost	exit 0, and 0 in C: .*Hinweis: "
fi

# --- probe-processes-links.py
if [[ ! -d /proc/self ]] && command -v lsof >/dev/null; then
  python3 "$D/probe-processes-links.py" --quick "$T/links" > "$T/links.out" 2>&1; rc=$?; o="$(cat "$T/links.out")"
  is "the links probe, of the script as it is: clean, and none of its processes is left running" "$rc $(verdict "$o") $(alive "$T/links/PIDS")" "0 VERDICT: clean 0"
  has "the links probe asked for its folders and found nothing wrong" "$o" "	C	[1-9][0-9]* folders asked for, [1-9][0-9]* processes: 0 missed, 0 extra$"
  # A stand-in that lists nothing: every process is missed.
  printf '%s\n' 'print("VERDICT: clean")' > "$T/lists-none.py"
  python3 "$D/probe-processes-links.py" --quick --script "$T/lists-none.py" "$T/links-none" > "$T/links-none.out" 2>&1; rc=$?; o="$(cat "$T/links-none.out")"
  has "the links probe, of a script that lists nothing: wrong, with each process missed" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
  has "the links probe names the folder asked for and where the missed process was started" "$o" "^MISSED	.*	C	asked for $(lit "$T/links-none/link"): pid [0-9]+, started in $(lit "$T/links-none/link2"), was not listed$"
  # A stand-in that lists every process for every folder: a process in another folder is extra.
  printf '%s\n' 'import os, sys' 'with open(os.environ["PROBE_PIDS"]) as f:' '    print("".join(line.strip() + "\tx\n" for line in f) + "VERDICT: some")' 'sys.exit(1)' > "$T/lists-all.py"
  PROBE_PIDS="$T/links-all/PIDS" python3 "$D/probe-processes-links.py" --quick --script "$T/lists-all.py" "$T/links-all" > "$T/links-all.out" 2>&1; rc=$?; o="$(cat "$T/links-all.out")"
  has "the links probe, of a script that lists every process for every folder: wrong" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
  has "the links probe names a process that is in another folder" "$o" "^EXTRA	.*	C	asked for $(lit "$T/links-all/other"): pid [0-9]+, started in $(lit "$T/links-all/real"), was listed$"
  hasnt "the links probe counts no process as missed when all are listed" "$o" "^MISSED"
  # A script that does not ask the system for the name a folder is stored under: a folder given through /System/Volumes/Data is not found.
  if [[ -d "/System/Volumes/Data$T" ]]; then
    broken "$T/as-given.py" 'stored = as_stored(real)' 'stored = real'
    python3 "$D/probe-processes-links.py" --quick --script "$T/as-given.py" "$T/links-as-given" > "$T/links-as-given.out" 2>&1; rc=$?; o="$(cat "$T/links-as-given.out")"
    has "the links probe, of a script that looks for a folder only as it was given: wrong" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
    has "the links probe names the folder given through /System/Volumes/Data" "$o" "^MISSED	.*	C	asked for $(lit "/System/Volumes/Data$T/links-as-given/real"): "
  else echo "not run: 2 cases of the links probe, for want of /System/Volumes/Data"; fi
  # Sent TERM once it has started a process: the exit is 143, no verdict is printed, and none of its processes is left running.
  python3 "$D/probe-processes-links.py" "$T/links-term" > "$T/links-term.out" 2>&1 & probe=$!
  tries=0; while [[ ! -s "$T/links-term/PIDS" && $((tries += 1)) -le 300 ]]; do sleep 0.1; done
  kill -TERM "$probe" 2>/dev/null; wait "$probe"; rc=$?
  is "the links probe, sent TERM once it had started a process: the exit is 143, no verdict is printed, and none of its processes is left running" \
    "$([[ -s "$T/links-term/PIDS" ]] && echo started) $rc $(grep -c '^VERDICT' "$T/links-term.out") $(alive "$T/links-term/PIDS") $(under "$T/links-term")" "started 143 0 0 0"
else echo "not run: 10 cases of the links probe, for want of an lsof on a system with no /proc"; fi

# --- probe-boxes-github.py, given the renderings GitHub's Markdown API made on 2026-12-30, so that nothing is contacted
G="$D/rendered-by-github"
o="$(python3 "$D/probe-boxes-github.py" --rendered "$G" "$T/github" 2>&1)"; is "the GitHub probe, of the script as it is: clean" "$? $(verdict "$o")" "0 VERDICT: clean"
has "the GitHub probe read each description, and counted the boxes that the usage text states" "$o" "^16 descriptions, as kept in $(lit "$G"): 0 missed, 0 extra, 3 listed as the usage text states$"
is "the GitHub probe keeps what it read, with the hash of each text, and says where it came from" "$(find "$T/github/rendered" -name '*.html' | wc -l | tr -d ' ') $(cmp -s "$G/TEXTS" "$T/github/rendered/TEXTS" && echo same) $(cat "$T/github/rendered/ASKED")" "16 same copied from $G"
# A script that drops a mark from the start of every line: a fence behind one opens where GitHub opens none, and hides a box.
broken "$T/every-line.py" 'if number == 0 and line.startswith(BOM):' 'if line.startswith(BOM):'
o="$(python3 "$D/probe-boxes-github.py" --script "$T/every-line.py" --rendered "$G" "$T/github-every-line" 2>&1)"; rc=$?
has "the GitHub probe, of a script that drops a mark from every line: wrong" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
has "the GitHub probe names the checkbox GitHub shows and what was listed" "$o" "^MISSED	mark-then-fence-later	GitHub shows an open checkbox 'behind a marked fence line', and \`boxes\` listed \['in what is then code'\]$"
has "the GitHub probe names a box that GitHub shows as code" "$o" "^EXTRA	mark-then-fence-later	\`boxes\` listed 'in what is then code', and GitHub shows the open checkboxes \['behind a marked fence line'\]$"
# A script that reads the mark at the start of the description as text: the fence behind it, which GitHub opens, hides nothing.
broken "$T/no-first.py" '        if number == 0 and line.startswith(BOM):
            line = line[1:]
' ''
o="$(python3 "$D/probe-boxes-github.py" --script "$T/no-first.py" --rendered "$G" "$T/github-no-first" 2>&1)"; rc=$?
has "the GitHub probe, of a script that reads the first mark as text: wrong, with the box in the fence extra" "$rc $(grep -c "^EXTRA	mark-then-fence-at-start	" <<<"$o")" "^1 1$"
# A stand-in that lists nothing: every open checkbox is missed.
printf '%s\n' 'print("VERDICT: clean")' > "$T/boxes-none.py"
o="$(python3 "$D/probe-boxes-github.py" --script "$T/boxes-none.py" --rendered "$G" "$T/github-none" 2>&1)"; rc=$?
has "the GitHub probe, of a script that lists nothing: wrong" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
# Renderings that are not all there: the probe could not run, and makes nothing.
mkdir "$T/half"; cp "$G/no-mark-fence.html" "$T/half/"
o="$(python3 "$D/probe-boxes-github.py" --rendered "$T/half" "$T/github-half" 2>&1)"
is "the GitHub probe, given renderings that are not all there: exit 3, and nothing made" "$? $o $([[ -e "$T/github-half" ]] && echo made || echo none)" "3 VERDICT: error ($T/half does not hold a rendering of each text) none"
# Renderings with no note of the text each is of, and renderings of a text that has changed since GitHub was asked: the probe
# could not run. A changed text compared with the rendering of the old one would be blamed on the script, or pass.
mkdir "$T/no-texts"; cp "$G"/*.html "$T/no-texts/"
o="$(python3 "$D/probe-boxes-github.py" --rendered "$T/no-texts" "$T/github-no-texts" 2>&1)"
is "the GitHub probe, given renderings with no TEXTS file: exit 3, and nothing made" "$? $o $([[ -e "$T/github-no-texts" ]] && echo made || echo none)" "3 VERDICT: error ($T/no-texts holds no TEXTS file, which says what text each rendering is of) none"
mkdir "$T/changed"
broken "$T/changed/probe-boxes-github.py" '"no-mark-ticked-and-open": ("- [x] done\n- [ ] owed\n", []),' '"no-mark-ticked-and-open": ("- [x] done\n- [x] owed\n", []),' "$D/probe-boxes-github.py"
o="$(python3 "$T/changed/probe-boxes-github.py" --script "$C" --rendered "$G" "$T/github-changed" 2>&1)"
is "the GitHub probe with one text changed, given the renderings of the texts as they were: exit 3, the text is named, and nothing made" "$? $o $([[ -e "$T/github-changed" ]] && echo made || echo none)" "3 VERDICT: error ($G holds a rendering of another text than the one here for no-mark-ticked-and-open: ask GitHub again, without --rendered) none"
# A stand-in whose row has one column, where `boxes` prints three: the probe could not run, and says so with no traceback.
printf '%s\n' 'print("one column")' 'print("VERDICT: 1 unticked box(es)")' 'raise SystemExit(1)' > "$T/boxes-short.py"
o="$(python3 "$D/probe-boxes-github.py" --script "$T/boxes-short.py" --rendered "$G" "$T/github-short" 2>&1)"
is "the GitHub probe, of a script that prints a row of one column: exit 3 and a verdict, with no traceback" "$? $o" "3 VERDICT: error (\`boxes\` printed a row of fewer than three columns for description 1: 'one column')"

# --- sweep-probe-signals.py
W="$D/sweep-probe-signals.py"
o="$(python3 "$W" 2>&1)"; is "the sweep with no folder: exit" "$?" 3
has "the sweep with no folder: the usage line" "$o" "^Usage: tests/wrap-up/sweep-probe-signals.py "
o="$(python3 "$W" --bogus "$T/never-sweep" "$D/probe-processes-names.py" 2>&1)"
is "the sweep with an option it does not know: exit 3, and nothing made" "$? $([[ -e "$T/never-sweep" ]] && echo made || echo none)" "3 none"
o="$(python3 "$W" --signal NONE "$T/never-sweep" "$D/probe-processes-names.py" 2>&1)"
is "the sweep with a signal there is none of: exit 3, and nothing made" "$? $([[ -e "$T/never-sweep" ]] && echo made || echo none)" "3 none"
for limit in 0 -1 soon inf nan; do
  o="$(python3 "$W" --limit "$limit" "$T/never-sweep" "$D/probe-processes-names.py" 2>&1)"
  is "the sweep with the limit $limit, which is no time to wait: exit 3, and nothing made" "$? $([[ -e "$T/never-sweep" ]] && echo made || echo none)" "3 none"
done
mkdir "$T/there-sweep"
o="$(python3 "$W" "$T/there-sweep" "$D/probe-processes-names.py" 2>&1)"
is "the sweep refuses a folder that is there, and makes nothing in it" "$? $o $(find "$T/there-sweep" -mindepth 1 | wc -l | tr -d ' ')" "3 VERDICT: error (cannot make $T/there-sweep: File exists) 0"
o="$(python3 "$W" "$T/never-sweep" "$T/no-such-probe.py" 2>&1)"
is "the sweep with a probe that is not there: exit 3, and nothing made" "$? $o $([[ -e "$T/never-sweep" ]] && echo made || echo none)" "3 VERDICT: error (no probe at $T/no-such-probe.py) none"
# Stand-ins for a probe, each with a `main` of a few lines. The first sets a handler that ends it with an exit of its own: the two
# lines after the handler is set end oddly, and the lines before it end by the signal, as a probe does before it has set its handler.
mkdir "$T/stand-ins"
printf '%s\n' 'import os, signal, sys' 'def main():' '    os.makedirs(sys.argv[-1])' '    open(os.path.join(sys.argv[-1], "PIDS"), "w").close()' '    signal.signal(signal.SIGTERM, lambda *_: sys.exit(7))' '    done = 0' '    return done' 'sys.exit(main())' > "$T/stand-ins/odd.py"
python3 "$W" "$T/sweep-odd" "$T/stand-ins/odd.py" > "$T/sweep-odd.out" 2>&1; rc=$?
is "the sweep, of a stand-in that ends with an exit of its own: the two lines after its handler is set are odd" "$rc $(grep -c '^ODD	odd.py:main:[0-9]*	exit 7	' "$T/sweep-odd.out") $(tail -n 3 "$T/sweep-odd.out" | tr '\n' '|')" "1 2 5 lines, SIGTERM before each: 2 left a process running, ended oddly, or did not end|5 of them had the signal sent, and 0 did not run again|VERDICT: 2 wrong|"
# The same stand-in, asked with HUP, which it does not handle: every line ends by the signal, and none is odd.
python3 "$W" --signal hup --function main "$T/sweep-hup" "$T/stand-ins/odd.py" > "$T/sweep-hup.out" 2>&1; rc=$?
is "the sweep, with another signal and the function named: clean" "$rc $(tail -n 3 "$T/sweep-hup.out" | tr '\n' '|')" "0 5 lines, SIGHUP before each: 0 left a process running, ended oddly, or did not end|5 of them had the signal sent, and 0 did not run again|VERDICT: clean|"
# A stand-in that ends oddly wherever a signal sent to it does not arrive, swept where the caller ignores HUP, as under nohup:
# the signal is set back to its default in each run, so every line ends by it.
printf '%s\n' 'import os, sys' 'def main():' '    os.makedirs(sys.argv[-1])' '    open(os.path.join(sys.argv[-1], "PIDS"), "w").close()' '    return 0 if os.path.basename(sys.argv[-1]) == "first" else 5' 'sys.exit(main())' > "$T/stand-ins/survives.py"
(trap '' HUP; python3 "$W" --signal hup "$T/sweep-ignored" "$T/stand-ins/survives.py" > "$T/sweep-ignored.out" 2>&1); rc=$?
is "the sweep, where its caller ignores the signal: the signal still arrives in each run" "$rc $(tail -n 3 "$T/sweep-ignored.out" | tr '\n' '|')" "0 3 lines, SIGHUP before each: 0 left a process running, ended oddly, or did not end|3 of them had the signal sent, and 0 did not run again|VERDICT: clean|"
# A stand-in with a line that runs in the first run alone: no signal is sent before it again, and the sweep says so.
printf '%s\n' 'import os, sys' 'def main():' '    os.makedirs(sys.argv[-1])' '    if os.path.basename(sys.argv[-1]) == "first":' '        once = 1' '    return 0' 'sys.exit(main())' > "$T/stand-ins/once.py"
python3 "$W" "$T/sweep-once" "$T/stand-ins/once.py" > "$T/sweep-once.out" 2>&1; rc=$?
is "the sweep, of a stand-in one line of which runs once: that line is named as not sent to" "$rc $(grep -c '^UNSENT	once.py:main:5	exit 0	' "$T/sweep-once.out") $(tail -n 2 "$T/sweep-once.out" | tr '\n' '|')" "0 1 3 of them had the signal sent, and 1 did not run again|VERDICT: clean|"
# A function that runs in the first run alone: no signal is sent at all, and the sweep could not run.
printf '%s\n' 'import os, sys' 'def only():' '    return 0' 'def main():' '    os.makedirs(sys.argv[-1])' '    return only() if os.path.basename(sys.argv[-1]) == "first" else 0' 'sys.exit(main())' > "$T/stand-ins/never.py"
o="$(python3 "$W" --function only "$T/sweep-never" "$T/stand-ins/never.py" 2>&1)"
is "the sweep, when no line it noted runs again: exit 3, and it says that no signal was sent" "$? $(verdict "$o")" "3 VERDICT: error (no signal was sent: none of the 1 lines of the first run ran again)"
o="$( (umask 777; python3 "$W" "$T/closed-sweep" "$T/stand-ins/odd.py") 2>&1)"; rc=$?
has "the sweep in a folder it cannot write in: exit 3 and a verdict, with no traceback" "$rc $(verdict "$o") $(grep -c '^Traceback' <<<"$o")" "^3 VERDICT: error \(.*\) 0$"
chmod 700 "$T/closed-sweep" 2>/dev/null
# A stand-in that does not end once the signal has arrived, with a process of its own running: after the limit the sweep stops
# both, names the line on a line of its own, and counts it as wrong.
printf '%s\n' 'import os, signal, subprocess, sys, time' 'def late():' '    child.kill(); child.wait()' 'def main():' '    global child' '    signal.signal(signal.SIGTERM, lambda *_: time.sleep(100000))' '    os.makedirs(sys.argv[-1])' '    child = subprocess.Popen(["/bin/sleep", "900"], cwd=sys.argv[-1])' '    with open(os.path.join(sys.argv[-1], "PIDS"), "w") as f:' '        f.write(f"{child.pid}\n")' '    with open(os.path.join(sys.argv[-1], "SELF"), "w") as f:' '        f.write(f"{os.getpid()}\n")' '    late()' '    return 0' 'sys.exit(main())' > "$T/stand-ins/hangs.py"
python3 "$W" --limit 20 --function late "$T/sweep-hangs" "$T/stand-ins/hangs.py" > "$T/sweep-hangs.out" 2>&1; rc=$?
is "the sweep, of a stand-in that does not end once the signal has arrived: the line is named as hung, and the stand-in and its process are stopped" \
  "$rc $(grep -c '^HUNG	hangs.py:late:3	no exit after 20 seconds	stopped by the sweep, with 1 that it left running: pids [0-9][0-9]*$' "$T/sweep-hangs.out") $(tail -n 3 "$T/sweep-hangs.out" | tr '\n' '|') $(alive "$T/sweep-hangs/run1/PIDS") $([[ "$(ps -o command= -p "$(cat "$T/sweep-hangs/run1/SELF")" 2>/dev/null)" == *hangs.py* ]] && echo running || echo stopped)" \
  "1 1 1 lines, SIGTERM before each: 1 left a process running, ended oddly, or did not end|1 of them had the signal sent, and 0 did not run again|VERDICT: 1 wrong| 0 stopped"
# A stand-in whose first run does not end: the sweep stops it after the limit, and could not run.
printf '%s\n' 'import time' 'def main():' '    time.sleep(100000)' 'main()' > "$T/stand-ins/never-ends.py"
o="$(python3 "$W" --limit 2 "$T/sweep-never-ends" "$T/stand-ins/never-ends.py" 2>&1)"
is "the sweep, of a probe whose first run does not end: exit 3 after the limit" "$? $o" "3 VERDICT: error (the first run, with no signal, had not ended after 2 seconds and was stopped, with 0 that it left running: see $T/sweep-never-ends/first.out)"
# A stand-in that cannot run: the sweep could not run either, and says where the first run's output is.
printf '%s\n' 'import sys' 'def main():' '    return 3' 'sys.exit(main())' > "$T/stand-ins/refuses.py"
o="$(python3 "$W" "$T/sweep-refused" "$T/stand-ins/refuses.py" 2>&1)"
is "the sweep, of a probe whose first run does not end with 0 or 1: exit 3" "$? $o" "3 VERDICT: error (the first run, with no signal, ended with exit 3 and left 0 running: see $T/sweep-refused/first.out)"
# A stand-in whose PIDS file names a process that it did not start and that is no `/bin/sleep 900`: the sweep counts it as nothing
# left, and does not stop it.
/bin/sleep 120 & other=$!
printf '%s\n' 'import os, sys' 'def main():' '    os.makedirs(sys.argv[-1])' '    with open(os.path.join(sys.argv[-1], "PIDS"), "w") as f:' '        f.write(os.environ["OTHER"] + "\n")' '    return 0' 'sys.exit(main())' > "$T/stand-ins/names-another.py"
OTHER="$other" python3 "$W" "$T/sweep-another" "$T/stand-ins/names-another.py" > "$T/sweep-another.out" 2>&1; rc=$?
is "the sweep does not count or stop a process that is no sleep of a probe's" "$rc $(tail -n 1 "$T/sweep-another.out") $(kill -0 "$other" 2>/dev/null && echo running || echo stopped)" "0 VERDICT: clean running"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
if [[ ! -d /proc/self ]] && command -v lsof >/dev/null; then
  # The names probe as it is: a signal before each line that its first run ran leaves none of its processes running.
  python3 "$W" "$T/sweep-names" "$D/probe-processes-names.py" --quick --only 1 > "$T/sweep-names.out" 2>&1; rc=$?
  has "the sweep, of the names probe as it is: clean, with the signal sent before every line" "$rc $(tail -n 3 "$T/sweep-names.out" | tr '\n' '|')" "^0 [1-9][0-9]* lines, SIGTERM before each: 0 left a process running, ended oddly, or did not end\|[1-9][0-9]* of them had the signal sent, and 0 did not run again\|VERDICT: clean\|$"
  is "the sweep, of the names probe as it is: no process is left in its folder" "$(under "$T/sweep-names")" 0
  # A copy of the names probe whose handler does not stop the processes: a signal just before the probe stops them leaves them
  # running. The sweep says at which lines, and stops what was left.
  mkdir "$T/copy"
  broken "$T/copy/probe-processes-names.py" '        for process in STARTED:
            process.kill()
        raise SystemExit(128 + signum)' '        raise SystemExit(128 + signum)' "$D/probe-processes-names.py"
  python3 "$W" "$T/sweep-copy" "$T/copy/probe-processes-names.py" --script "$C" --quick --only 1 > "$T/sweep-copy.out" 2>&1; rc=$?
  has "the sweep, of a names probe whose handler stops nothing: wrong" "$rc $(tail -n 1 "$T/sweep-copy.out")" "^1 VERDICT: [1-9][0-9]* wrong$"
  has "the sweep names the line before which the signal left processes running" "$(cat "$T/sweep-copy.out")" "^LEFT	probe-processes-names.py:(main|stop):[0-9]+	exit 143	2 running, and stopped by the sweep: pids [0-9]+, [0-9]+$"
  left=0; for f in "$T"/sweep-copy/run*/PIDS; do left=$((left + $(alive "$f"))); done
  is "the sweep stopped what was left" "$left $(under "$T/sweep-copy")" "0 0"
  # A copy whose handler does not wait while a process is being started: a signal between the start of a process and the note
  # of its pid leaves that process running, in no PIDS file. The sweep finds it by its folder, and stops it.
  mkdir "$T/copy-nowait"
  broken "$T/copy-nowait/probe-processes-names.py" '    if STARTING:
        WAITING.append(signum)
    else:
        for process in STARTED:
            process.kill()
        raise SystemExit(128 + signum)' '    for process in STARTED:
        process.kill()
    raise SystemExit(128 + signum)' "$D/probe-processes-names.py"
  python3 "$W" --function start "$T/sweep-nowait" "$T/copy-nowait/probe-processes-names.py" --script "$C" --quick --only 1 > "$T/sweep-nowait.out" 2>&1; rc=$?
  has "the sweep, of a names probe whose handler does not wait for a start: wrong" "$rc $(tail -n 1 "$T/sweep-nowait.out")" "^1 VERDICT: [1-9][0-9]* wrong$"
  has "the sweep names the line of start before which the signal left a process on no list" "$(cat "$T/sweep-nowait.out")" "^LEFT	probe-processes-names.py:start:[0-9]+	exit 143	1 running, and stopped by the sweep: pids [0-9]+$"
  is "the sweep stopped the process that was on no list" "$(under "$T/sweep-nowait")" 0
  # The sweep itself, sent INT while a probe it started has processes running: it has the probe stop them, and ends with 130.
  sent INT "$T/sweep-int/first/PIDS" python3 "$W" "$T/sweep-int" "$D/probe-processes-names.py" --quick --only 1 > "$T/sweep-int.out" 2>&1; rc=$?
  is "the sweep, sent INT once its probe had started a process: the exit is 130, no verdict is printed, and no process is left running" \
    "$([[ -s "$T/sweep-int/first/PIDS" ]] && echo started) $rc $(grep -c '^VERDICT' "$T/sweep-int.out") $(alive "$T/sweep-int/first/PIDS") $(under "$T/sweep-int")" "started 130 0 0 0"
else echo "not run: 9 cases of the sweep, for want of an lsof on a system with no /proc"; fi

# --- probe-names-stated.py, which starts nothing and writes nothing
M="$D/probe-names-stated.py"
o="$(python3 "$M" --bogus 2>&1)"; is "the model of stated listings with an option it does not know: exit" "$?" 3
has "the model of stated listings with an option it does not know: the usage line" "$o" "^Usage: tests/wrap-up/probe-names-stated.py "
o="$(python3 "$M" --script "$T/no-such.py" 2>&1)"; is "the model of stated listings with a script that is not there: exit 3" "$? $o" "3 VERDICT: error (no file at $T/no-such.py)"
printf '%s\n' 'NAMES = [' > "$T/no-python.py"
o="$(python3 "$M" --probe "$T/no-python.py" 2>&1)"; is "the model of stated listings with a probe that is no Python: exit 3" "$? $o" "3 VERDICT: error (cannot load $T/no-python.py: SyntaxError)"
printf '%s\n' 'NAMES = []' > "$T/no-stated.py"
o="$(python3 "$M" --probe "$T/no-stated.py" 2>&1)"; is "the model of stated listings with a probe that has no stated: exit 3" "$? $o" "3 VERDICT: error ($T/no-stated.py has no \`stated\`)"
printf '%s\n' 'NAMES = ["a", "b"]' 'def stated(shown, asked, holds):' '    return False' > "$T/stated-of-three.py"
o="$(python3 "$M" --probe "$T/stated-of-three.py" 2>&1)"; rc=$?
has "the model of stated listings with a probe whose stated takes no OUTDIR: exit 3 and a verdict, with no traceback" "$rc $(verdict "$o") $(grep -c '^Traceback' <<<"$o")" "^3 VERDICT: error \(\`stated\` in $(lit "$T/stated-of-three.py") could not be asked with OUTDIR: .*\) 0$"
o="$(python3 "$M" 2>&1)"; is "the model of stated listings, of the probe and the script as they are: clean" "$? $(verdict "$o")" "0 VERDICT: clean"
has "the model asks about every ordered pair of the fifty names, and counts the listings of a process in another folder, all stated" "$o" "^an ordinary OUTDIR: 2450 pairs of folders asked about, and 25 listings of a process in another folder, 25 of them stated by the usage text$"
is "the model asks under four kinds of OUTDIR" "$(grep -c ' listings of a process in another folder, ' <<<"$o")" 4
# A script that lists no process in another folder: nothing is compared, and the model says that it could not run.
mkdir "$T/model-none"
broken "$T/model-none/lists-none.py" 'def is_under(cwd, printed, roots):
' 'def is_under(cwd, printed, roots):
    return False
'
o="$(python3 "$M" --script "$T/model-none/lists-none.py" 2>&1)"
is "the model, of a script that lists no process in another folder: exit 3" "$? $(verdict "$o")" "3 VERDICT: error (under an ordinary OUTDIR the script lists no process that is in another folder: nothing would be compared)"
# A names probe that calls no listing stated: every listing the usage text states is flagged.
mkdir "$T/model"
STATED='    return shown[holds] == shown[asked] or ("^\\" in shown[holds] and name == asked and same_folder(before, out))'
broken "$T/model/flags-all.py" "$STATED" '    return False' "$D/probe-processes-names.py"
o="$(python3 "$M" --probe "$T/model/flags-all.py" 2>&1)"; rc=$?
has "the model, of a names probe that calls no listing stated: wrong" "$rc $(verdict "$o")" "^1 VERDICT: [1-9][0-9]* wrong$"
is "the model flags each stated listing, and nothing else" "$(grep -c '^FLAGGED	an ordinary OUTDIR	' <<<"$o") $(grep -c '^EXCUSED\|^UNSTATED' <<<"$o")" "25 0"
# A names probe that calls every listing stated, with the script as it is, which lists nothing it should not: each pair that the
# usage text does not state is excused, under each kind of OUTDIR. The model asks about a pair whether or not the script lists it.
broken "$T/model/excuses-all.py" "$STATED" '    return True' "$D/probe-processes-names.py"
o="$(python3 "$M" --probe "$T/model/excuses-all.py" 2>&1)"; rc=$?
is "the model, of a names probe that calls every listing stated and the script as it is: each pair the usage text does not state is excused" "$rc $(verdict "$o") $(grep -c '^EXCUSED	an ordinary OUTDIR	' <<<"$o") $(grep -c '^FLAGGED\|^UNSTATED' <<<"$o")" "1 VERDICT: 9721 wrong 2425 0"
# A names probe that tells a stated listing by the folder's own name alone, and does not ask whether the path lsof prints before
# it is OUTDIR: under an OUTDIR whose own path lsof prints another way it excuses 27 pairs, and none under an ordinary one.
broken "$T/model/by-name-alone.py" 'name == asked and same_folder(before, out))' 'name == asked)' "$D/probe-processes-names.py"
o="$(python3 "$M" --probe "$T/model/by-name-alone.py" 2>&1)"; rc=$?
is "the model, of a names probe that tells a stated listing by the folder's name alone: excused under the three kinds of OUTDIR whose path lsof prints another way" \
  "$rc $(verdict "$o") $(grep -cF 'EXCUSED	an ordinary OUTDIR	' <<<"$o") $(grep -cF 'EXCUSED	an OUTDIR with U+001C in its path	' <<<"$o") $(grep -cF 'EXCUSED	an OUTDIR with a caret and a backslash in its path	' <<<"$o") $(grep -cF 'EXCUSED	an OUTDIR with an accented letter in its path	' <<<"$o")" "1 VERDICT: 27 wrong 0 10 10 7"
# A script that lists every process for every folder: each listing the usage text does not state is unstated, and the names
# probe as it is excuses none of them, under any kind of OUTDIR. A names probe that calls every listing stated excuses each.
broken "$T/model/lists-all.py" 'def is_under(cwd, printed, roots):
' 'def is_under(cwd, printed, roots):
    return True
'
o="$(python3 "$M" --script "$T/model/lists-all.py" 2>&1)"; rc=$?
is "the model, of a script that lists every process for every folder: each listing not stated is unstated, and the probe excuses none" "$rc $(grep -c '^UNSTATED	an ordinary OUTDIR	' <<<"$o") $(grep -c '^UNSTATED' <<<"$o") $(grep -c '^EXCUSED' <<<"$o") $(grep -c '^FLAGGED' <<<"$o")" "1 2425 9721 0 0"
o="$(python3 "$M" --script "$T/model/lists-all.py" --probe "$T/model/excuses-all.py" 2>&1)"; rc=$?
is "the model, of that script and a names probe that calls every listing stated: each is excused" "$rc $(grep -c '^EXCUSED	an ordinary OUTDIR	' <<<"$o")" "1 2425"

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
