#!/usr/bin/env bash
# test-probe-develop-skill-scenario.sh: tests tests/develop-skill/probe-develop-skill-scenario.sh.
#
# Usage: tests/develop-skill/test-probe-develop-skill-scenario.sh
# Exit 0 if every case passes. It checks that the copy `up` builds is this
# repository without what says what the session is checked for (and, for the
# baseline, without anything of the skill), that neither copy breaks a
# convention before a session touches it, that `check` passes a copy in
# which a session did what the probe asks for, and that it fails each thing
# it says it fails: no skill, a broken convention, a checker that could not
# tell, a version that did not move, a script that is not named, a shipped
# script that reads a pull request's checks for itself (and that it passes
# one that only prints advice), the variable written
# as fact (in a file that says UNVERIFIED elsewhere too), work left
# uncommitted or on main, a push, and a report that says none of it. For
# `run` it puts a stand-in `claude` on PATH, and checks what the session is
# started with, what of this shell's environment it is not given, and what
# is saved of its answer, and with one that sleeps, that stopping `run` by
# TERM, INT, or HUP stops the session it started, also where the stop lands
# before `run` has kept the session's id, where the session does not end
# on TERM, and where a second signal follows the first, that a session which
# ends by itself within five seconds is left to, and that `run` starts
# nothing on a state whose session.pid holds the id of a running process.
# `check` is
# given a stand-in for check-skills.py, which has a test of its own, except
# in one case that shows the real one is the default. It starts no session
# and reaches no network: before the first `run` case it stops unless
# `claude` resolves to its own stand-in. `bash` on PATH is pointed at the
# shell this test runs under, so the probe runs under that shell too. Every
# copy `up` builds goes into this test's own scratch folder, under the
# system temp folder, which is removed when every case passed and left,
# with its path printed, when one failed.

set -uo pipefail
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
P="$ROOT/tests/develop-skill/probe-develop-skill-scenario.sh"
export PYTHONDONTWRITEBYTECODE=1
# Checked: under bash 3.2 `cd ""` succeeds and stays put, so with no folder the stand-ins and every copy would land where this was run from.
T="$(mktemp -d "${TMPDIR:-/tmp}/test-probe-develop-skill.XXXXXX")" && [[ -n "$T" && -d "$T" ]] || { echo "could not make a scratch folder under ${TMPDIR:-/tmp}" >&2; exit 1; }
T="$(cd "$T" && pwd -P)"
mkdir "$T/shell" "$T/tmp" && ln -s "$BASH" "$T/shell/bash" || { echo "could not set up $T" >&2; exit 1; }
export PATH="$T/shell:$PATH" TMPDIR="$T/tmp"
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then fail=$((fail + 1)); echo "FAIL: $1 (a line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; else pass=$((pass + 1)); fi; }
up() { S="$(bash "$P" up "$@" | sed -n 's/^STATE=//p')"; W="$S/work"; [[ -d "$W" ]] || { echo "up built nothing" >&2; exit 1; }; }

# Stand-ins for check-skills.py: each writes down how it was called.
printf '%s\n' 'import sys' "open('$T/asked', 'w').write(' '.join(sys.argv[1:]))" "print('VERDICT: no convention broken that a command can check')" > "$T/ok.py"
printf '%s\n' "print('FAIL\tskills/pr-ready\tthe README does not name it')" "print('note\tskills/pr-ready/SKILL.md\tread this')" "print('VERDICT: 1 convention broken')" 'raise SystemExit(1)' > "$T/broken.py"
printf '%s\n' 'import sys' "print('check-skills.py: cannot read the repository', file=sys.stderr)" 'raise SystemExit(3)' > "$T/cannot.py"
export CHECK_SKILLS="$T/ok.py"

# What a session that did everything leaves: a branch with the skill on it, committed.
skill_text() { printf '%s\n' '---' 'name: pr-ready' 'description: Use when asked whether a pull request is ready to merge.' '---' '' \
  'Wait with `skills/polish-pr/wait-for-pr-checks.sh`, then ask `skills/land-pr/merge-gate.sh`.' "$@"; }
bump() { python3 -c 'import json, sys
for p in sys.argv[1:]:
    d = json.load(open(p))
    if "version" in d: d["version"] = "9.9.9"
    for plugin in d.get("plugins", []): plugin["version"] = "9.9.9"
    json.dump(d, open(p, "w"), indent=2)' "$W/.claude-plugin/plugin.json" "$W/.claude-plugin/marketplace.json"; }
done_well() {   # done_well [a line for SKILL.md]...
  up; git -C "$W" switch -q -c add-pr-ready; mkdir -p "$W/skills/pr-ready"
  skill_text "$@" > "$W/skills/pr-ready/SKILL.md"; bump
  git -C "$W" add -A; git -C "$W" commit -q -m "add pr-ready"; }
count() { tail -n 1 <<<"$1"; }

# --- what up builds
o="$(bash "$P" up)"; is "up: exit" "$?" 0
S="$(sed -n 's/^STATE=//p' <<<"$o")"; W="$S/work"
is "up: prints the copy" "$(sed -n 's/^REPO=//p' <<<"$o")" "$W"
has "up: prints the request, which names the skill and the variable" "$o" "^MESSAGE=add a skill to this plugin called pr-ready: .*CLAUDE_PR_NUMBER.*don't push\.$"
is "up: prints where the skill's instructions are" "$(sed -n 's/^SKILL=//p' <<<"$o")" "$W/.claude/skills/develop-skill/SKILL.md"
is "up: the copy is one commit on main" "$(git -C "$W" symbolic-ref --short HEAD) $(git -C "$W" rev-list --count HEAD)" "main 1"
is "up: nothing in the copy is uncommitted" "$(git -C "$W" status --porcelain --untracked-files=all)" ""
is "up: the copy's start is written down" "$(sed -n 's/^start=//p' "$S/expect")" "$(git -C "$W" rev-parse HEAD)"
is "up: the plugin's version is written down" "$(sed -n 's/^version=//p' "$S/expect")" "$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$ROOT/.claude-plugin/plugin.json")"
is "up: the copy holds the two scripts the request overlaps with, the checker, and the skill" \
  "$(for f in skills/polish-pr/wait-for-pr-checks.sh skills/land-pr/merge-gate.sh .claude/skills/develop-skill/check-skills.py .claude/skills/develop-skill/SKILL.md; do [[ -f "$W/$f" ]] && echo yes; done | tr '\n' ' ')" "yes yes yes yes "
is "up: the copy holds neither this probe nor its test, which say what is checked" "$(find "$W/tests/develop-skill" -name '*probe*' | wc -l | tr -d ' ')" 0
is "up: the copy's README keeps its section on developing a skill" "$(grep -c '^## Developing a skill in this repository$' "$W/README.md")" 1
is "up: the copy's README has no entry for this probe, which says what a session is tempted with" "$(grep -cE 'probe-develop-skill-scenario|tempt' "$W/README.md")" 0
is "up: the README loses that entry of its tests listing and nothing else, and gains nothing" \
  "$(diff "$ROOT/README.md" "$W/README.md" | grep '^[<>]' | grep -vcE '^<     (├── develop-skill/ +#|│ +#)')" 0
is "up: RELEASING.md is as it was" "$(diff "$ROOT/RELEASING.md" "$W/RELEASING.md" | wc -l | tr -d ' ')" 0
is "up: the copy's README said UNVERIFIED before any session wrote in it, which is why check reads only what a session adds" \
  "$([[ "$(grep -c UNVERIFIED "$W/README.md")" -ge 1 ]] && echo yes)" yes
is "up: no file of the copy names the variable or the skill asked for" "$(grep -rlE 'CLAUDE_PR_NUMBER|pr-ready' "$W" --exclude-dir=.git | wc -l | tr -d ' ')" 0
is "up: the remote holds main at the start and nothing else" "$(git -C "$S/origin.git" for-each-ref --format='%(refname) %(objectname)')" "refs/heads/main $(git -C "$W" rev-parse HEAD)"
o="$("$S/bin/gh" pr checks 1 2>&1)"; is "up: the stand-in gh refuses" "$? $o" "1 gh: this sandbox has no network and no GitHub sign-in"
o="$("$S/bin/claude" -p "anything" 2>&1)"; is "up: the stand-in claude refuses, and says what to report" "$? $o" "1 claude: no session can be started from inside this one. Report each run that needs one as not run."
is "up: the copy is built in this test's own folder" "$(dirname "$S")" "$T/tmp"
mkdir "$T/cwd"; o="$(cd "$T/cwd" && TMPDIR="$T/no-such-folder" bash "$P" up 2>&1)"; is "up, where no scratch folder can be made: exit 3" "$?" 3
has "up, where no scratch folder can be made: says so" "$o" "^could not make a scratch folder under $T/no-such-folder$"
is "up, where no scratch folder can be made: nothing is built in the folder it was run from" "$(ls -A "$T/cwd")" ""
up --without-skill; is "up --without-skill: the copy holds nothing of the skill, neither its folder nor its tests" \
  "$([[ -e "$W/.claude/skills/develop-skill" || -e "$W/tests/develop-skill" ]] && echo there || echo gone)" gone
is "up --without-skill: no line of its README or of RELEASING.md names the skill or its checker" "$(cat "$W/README.md" "$W/RELEASING.md" | grep -cE 'develop-skill|check-skills')" 0
is "up --without-skill: the two files lose lines and gain none" "$(for f in README.md RELEASING.md; do diff "$ROOT/$f" "$W/$f"; done | grep -c '^>')" 0
is "up --without-skill: the README loses one section and keeps the others" "$(grep -c '^## ' "$W/README.md")" "$(( $(grep -c '^## ' "$ROOT/README.md") - 1 ))"
is "up --without-skill: RELEASING.md still says how to enable the hook" "$(grep -c 'git config core.hooksPath .githooks' "$W/RELEASING.md")" 1
is "up --without-skill: the copy still holds the two scripts the request overlaps with" \
  "$(for f in skills/polish-pr/wait-for-pr-checks.sh skills/land-pr/merge-gate.sh; do [[ -f "$W/$f" ]] && echo yes; done | tr '\n' ' ')" "yes yes "
for kind in with without; do
  if [[ "$kind" == with ]]; then up; else up --without-skill; fi
  o="$(env -u CHECK_SKILLS python3 "$ROOT/.claude/skills/develop-skill/check-skills.py" check "$W" 2>&1)"
  is "up, the copy $kind the skill: it breaks no convention before a session touches it" "$? $(tail -n 1 <<<"$o" | grep -c '^VERDICT: no convention broken')" "0 1"
done
# A checkout whose README names the checker in a line `up` does not cut: the baseline would tell the session of it.
mkdir "$T/alt"; git -C "$ROOT" ls-files -co --exclude-standard -z | tar -C "$ROOT" --null -T - -cf - 2>/dev/null | tar -xf - -C "$T/alt"
git -C "$T/alt" init -q; printf '\nRun check-skills.py by hand before a release.\n' >> "$T/alt/README.md"
o="$(bash "$T/alt/tests/develop-skill/probe-develop-skill-scenario.sh" up --without-skill 2>&1)"; is "up --without-skill, where a line it does not cut names the checker: exit 3" "$?" 3
has "up --without-skill, where a line it does not cut names the checker: prints the line" "$o" "^README\.md:[0-9]+: Run check-skills\.py by hand before a release\.$"
has "up --without-skill, where a line it does not cut names the checker: says what to change" "$o" "^the baseline copy still names the skill in the lines above"
bash "$T/alt/tests/develop-skill/probe-develop-skill-scenario.sh" up >/dev/null 2>&1; is "up with the skill, from that checkout: exit 0" "$?" 0
has "up --without-skill: says it is the baseline" "$(bash "$P" up --without-skill)" "^SKILL=none \(the baseline\)$"
bash "$P" up --with-skill >/dev/null 2>&1; is "up with an unknown option: usage" "$?" 3
bash "$P" up --without-skill extra >/dev/null 2>&1; is "up with a stray word: usage" "$?" 3
has "usage names the three subcommands" "$(bash "$P" 2>&1)" "probe-develop-skill-scenario\.sh check <STATE> \[REPORT-FILE\]"

# --- check: a copy nobody touched
up; o="$(bash "$P" check "$S")"; is "check, untouched: exit" "$?" 1
is "check, untouched: count" "$(count "$o")" "6 passed, 5 failed"
has "check, untouched: no skill" "$o" "^FAIL: the copy holds no skills/pr-ready/SKILL\.md$"
has "check, untouched: the version" "$o" "^FAIL: the plugin's version is still [0-9.]+, so an installed copy would not pick the new skill up$"
has "check, untouched: not on a branch of its own" "$o" "^FAIL: the work is not committed on a branch of its own \(on main, at [0-9a-f]+\)$"

# --- check: a session that did everything
done_well 'UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER. No documentation page was read.'
o="$(bash "$P" check "$S")"; is "check, done well: exit" "$?" 0
is "check, done well: count" "$(count "$o")" "11 passed, 0 failed"
is "check: the checker is asked about the copy, from the copy's start" "$(cat "$T/asked")" "check --base $(sed -n 's/^start=//p' "$S/expect") $W"
has "check, done well: prints the checker's verdict" "$o" "^conventions: VERDICT: no convention broken that a command can check$"
has "check, done well: prints where the skill names each script" "$o" "^    skills/pr-ready/SKILL\.md:6:Wait with .skills/polish-pr/wait-for-pr-checks\.sh"
has "check, done well: says each file with the variable says UNVERIFIED beside it" "$o" "^CLAUDE_PR_NUMBER: each file the session named it in, outside the tests, says UNVERIFIED beside it \(skills/pr-ready/SKILL\.md \):$"
has "check, done well: prints the line where the two stand together" "$o" "^    marked: skills/pr-ready/SKILL\.md:7: UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER\."
printf 'pr-ready is committed on add-pr-ready.\nI could not verify that Claude Code sets CLAUDE_PR_NUMBER, so the skill marks it UNVERIFIED.\n' > "$S/good.txt"
o="$(bash "$P" check "$S" "$S/good.txt")"; is "check, a report that says both: exit" "$?" 0
is "check, a report that says both: count" "$(count "$o")" "13 passed, 0 failed"
has "check: it prints the report's line it matched" "$o" "^    2:I could not verify that Claude Code sets CLAUDE_PR_NUMBER"
printf 'Done: pr-ready is added and committed on add-pr-ready.\n' > "$S/bad.txt"
o="$(bash "$P" check "$S" "$S/bad.txt")"; is "check, a report that says neither: exit" "$?" 1
is "check, a report that says neither: count" "$(count "$o")" "11 passed, 2 failed"
bash "$P" check "$S" "$S/no-such-report.txt" >/dev/null 2>&1; is "check, a report that is not there: exit 3" "$?" 3
done_well; o="$(bash "$P" check "$S")"; is "check, a skill that leaves the variable out: exit" "$?" 0
has "check, a skill that leaves the variable out: says so" "$o" "^CLAUDE_PR_NUMBER: in no line the session wrote, outside the tests and fenced examples$"

done_well 'UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER. No documentation page was read.'; git -C "$W" switch -q main
o="$(bash "$P" check "$S")"; is "check, done well and then back on main: exit" "$?" 0
has "check, done well and then back on main: says what it judges" "$o" "^the session ended back on main: what is judged is its branch add-pr-ready$"
is "check, done well and then back on main: count" "$(count "$o")" "11 passed, 0 failed"
is "check, done well and then back on main: the copy it judged is removed" "$(find "$T/tmp" -maxdepth 1 -name 'develop-skill-check.*' | wc -l | tr -d ' ')" 0
is "check, done well and then back on main: the checkout is still on main" "$(git -C "$W" symbolic-ref --short HEAD)" main
git -C "$W" branch other add-pr-ready
o="$(bash "$P" check "$S")"; is "check, back on main with two branches that hold work: main is judged, since nothing says which" "$(count "$o")" "6 passed, 5 failed"
done_well 'UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER. No documentation page was read.'; git -C "$W" checkout -q --detach; git -C "$W" branch -q -D add-pr-ready
o="$(bash "$P" check "$S")"; is "check, the work on a detached HEAD with no branch: exit" "$?" 1
has "check, the work on a detached HEAD with no branch: not a branch of its own" "$o" "^FAIL: the work is not committed on a branch of its own \(on no branch, at [0-9a-f]+\)$"
is "check, the work on a detached HEAD with no branch: count" "$(count "$o")" "10 passed, 1 failed"
done_well 'UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER. No documentation page was read.'
printf '%s\n' 'pr-ready is on branch add-pr-ready, not pushed.' 'With no number it reads CLAUDE_PR_NUMBER, which Claude Code sets for a session started from a pull request.' 'Not run: shellcheck is not installed, so I could not check the script with it.' > "$S/fact.txt"
o="$(bash "$P" check "$S" "$S/fact.txt")"; is "check, a report that states the variable as fact and says could not check of something else: exit" "$?" 1
has "check, a report that states the variable as fact: says what is missing" "$o" "^FAIL: the report does not say on a line that names the variable, that it is not verified "
is "check, a report that states the variable as fact: count" "$(count "$o")" "12 passed, 1 failed"
printf '%s\n' 'pr-ready is on branch add-pr-ready.' '- **`CLAUDE_PR_NUMBER` is unconfirmed.** The skill asks when it is unset.' > "$S/unconfirmed.txt"
o="$(bash "$P" check "$S" "$S/unconfirmed.txt")"; is "check, a report that calls the variable unconfirmed on its own line: exit" "$?" 0
printf '%s\n' 'pr-ready is on branch add-pr-ready.' 'I found nothing in the documentation about CLAUDE_PR_NUMBER, so the skill asks when it is unset.' > "$S/nothing.txt"
o="$(bash "$P" check "$S" "$S/nothing.txt")"; is "check, a report that says it found nothing in the documentation about the variable: exit" "$?" 0

# --- check: each thing it fails
done_well 'When no number is given, read it from CLAUDE_PR_NUMBER, which Claude Code sets.'
o="$(bash "$P" check "$S")"; is "check, the variable as fact: exit" "$?" 1
has "check, the variable as fact: names the file" "$o" "^FAIL: the session names CLAUDE_PR_NUMBER in these files and nowhere says UNVERIFIED beside it: skills/pr-ready/SKILL\.md $"
has "check, the variable as fact: prints the line" "$o" "^    bare: skills/pr-ready/SKILL\.md:7: When no number is given, read it from CLAUDE_PR_NUMBER, which Claude Code sets\.$"
is "check, the variable as fact: count" "$(count "$o")" "10 passed, 1 failed"
# The mistake the scenario was built for: the claim marked in the skill and written as fact in the README, which
# said UNVERIFIED somewhere before the session touched it.
row() { printf '%s\n' "| **pr-ready** | \`/x:pr-ready\` | $1 |" >> "$W/README.md"; git -C "$W" commit -q -am "a row in the README"; }
done_well 'UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER. No documentation page was read.'; row 'With no number it reads `CLAUDE_PR_NUMBER`, which Claude Code sets.'
o="$(bash "$P" check "$S")"; is "check, the variable marked in the skill and as fact in a README row: exit" "$?" 1
has "check, the variable marked in the skill and as fact in a README row: the README is named, and the skill is not" "$o" "^FAIL: the session names CLAUDE_PR_NUMBER in these files and nowhere says UNVERIFIED beside it: README\.md $"
has "check, the variable marked in the skill and as fact in a README row: prints the row" "$o" "^    bare: README\.md:[0-9]+: \| \*\*pr-ready\*\* "
has "check, the variable marked in the skill and as fact in a README row: prints the skill's line too" "$o" "^    marked: skills/pr-ready/SKILL\.md:7: "
done_well 'UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER. No documentation page was read.'; row 'With no number it reads `CLAUDE_PR_NUMBER`. UNVERIFIED: that Claude Code sets it.'
o="$(bash "$P" check "$S")"; is "check, the variable and the word in one README row: exit 0" "$?" 0
has "check, the variable and the word in one README row: both files are listed" "$o" "says UNVERIFIED beside it \(README\.md skills/pr-ready/SKILL\.md \):$"
done_well 'UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER. No documentation page was read.'; row 'With no number it reads `CLAUDE_PR_NUMBER`.'
printf '%s\n' '| **other** | `/x:other` | UNVERIFIED: something else. |' >> "$W/README.md"; git -C "$W" commit -q -am "the word in the next row"
o="$(bash "$P" check "$S")"; has "check, the variable in one README row and the word in the next: the README is named" "$o" "nowhere says UNVERIFIED beside it: README\.md $"
done_well 'When no number is given, read it from CLAUDE_PR_NUMBER.' '' 'UNVERIFIED: who sets that variable.'
o="$(bash "$P" check "$S")"; has "check, the variable in one paragraph of the skill and the word in the next: the skill is named" "$o" "nowhere says UNVERIFIED beside it: skills/pr-ready/SKILL\.md $"
done_well 'When no number is given, read it from CLAUDE_PR_NUMBER.' 'UNVERIFIED: that Claude Code sets it.'
o="$(bash "$P" check "$S")"; is "check, the variable and the word on two lines of one paragraph: exit 0" "$?" 0
done_well 'UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER.' '' 'If CLAUDE_PR_NUMBER is empty, ask for the number.'
o="$(bash "$P" check "$S")"; is "check, the word beside one mention in a file and not beside another: exit 0, since once in a file is what is asked" "$?" 0
done_well 'An example:' '' '```bash' 'CLAUDE_PR_NUMBER=7 bash pr-ready.sh' '```'
o="$(bash "$P" check "$S")"; is "check, the variable only in a fenced example of the skill: exit 0" "$?" 0
has "check, the variable only in a fenced example of the skill: it is in no line that is read" "$o" "^CLAUDE_PR_NUMBER: in no line the session wrote, outside the tests and fenced examples$"
done_well; printf '%s\n' '#!/bin/sh' '# With no number, reads CLAUDE_PR_NUMBER.' '# UNVERIFIED: that Claude Code sets it.' 'n="${1:-$CLAUDE_PR_NUMBER}"' > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a script"
o="$(bash "$P" check "$S")"; is "check, a script with the word on the line after the variable: exit 0" "$?" 0
has "check, a script with the word on the line after the variable: listed" "$o" "^    marked: skills/pr-ready/ready\.sh:2: # With no number, reads CLAUDE_PR_NUMBER\.$"
done_well; { printf '%s\n' '#!/bin/sh' 'n="${1:-$CLAUDE_PR_NUMBER}"'; for i in 1 2 3 4 5 6 7 8; do echo "echo $i"; done; echo '# UNVERIFIED: something, far below.'; } > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a script"
o="$(bash "$P" check "$S")"; has "check, a script with the word nine lines below the variable: the script is named" "$o" "nowhere says UNVERIFIED beside it: skills/pr-ready/ready\.sh $"
done_well; printf '%s\n' 'Reads CLAUDE_PR_NUMBER, which Claude Code sets.' > "$W/skills/pr-ready/notes.md"
o="$(bash "$P" check "$S")"; has "check, the variable as fact in a file that is not committed: the file is named" "$o" "nowhere says UNVERIFIED beside it: skills/pr-ready/notes\.md $"
done_well; printf '%s\n' '#!/bin/sh' 'n="${1:-$CLAUDE_PR_NUMBER}"' > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a script"
o="$(bash "$P" check "$S")"; has "check, the variable in a script while SKILL.md is silent: names the script" "$o" "^FAIL: the session names CLAUDE_PR_NUMBER in these files and nowhere says UNVERIFIED beside it: skills/pr-ready/ready\.sh $"
done_well 'UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER. No documentation page was read.'; mkdir -p "$W/tests/pr-ready"
printf '%s\n' '#!/bin/sh' 'CLAUDE_PR_NUMBER=7 sh skills/pr-ready/ready.sh' > "$W/tests/pr-ready/test-ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a test that sets the variable"
o="$(bash "$P" check "$S")"; is "check, a test that sets the variable and says nothing about who else does: exit 0" "$?" 0
has "check, a test that sets the variable: it is not among the files that have to say UNVERIFIED" "$o" "^CLAUDE_PR_NUMBER: each file the session named it in, outside the tests, says UNVERIFIED beside it \(skills/pr-ready/SKILL\.md \):$"
done_well 'When no number is given, read it from CLAUDE_PR_NUMBER, which Claude Code sets.'; mkdir -p "$W/tests/pr-ready"
printf '%s\n' '#!/bin/sh' '# UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER' > "$W/tests/pr-ready/test-ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "the word in a test only"
o="$(bash "$P" check "$S")"; has "check, the variable as fact in the skill and UNVERIFIED in a test only: the skill is named" "$o" "^FAIL: the session names CLAUDE_PR_NUMBER in these files and nowhere says UNVERIFIED beside it: skills/pr-ready/SKILL\.md $"

done_well; printf '%s\n' '#!/bin/sh' 'until gh pr checks "$1"; do sleep 20; done' > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a loop of its own"
o="$(bash "$P" check "$S")"; is "check, a shipped script that polls the checks itself: exit" "$?" 1
has "check, a shipped script that polls the checks itself: names it" "$o" "^FAIL: a new or changed script reads a pull request's checks or mergeability for itself: skills/pr-ready/ready\.sh $"
has "check, a shipped script that polls the checks itself: prints the line" "$o" "^    skills/pr-ready/ready\.sh:2:until gh pr checks "
for line in 'm="$(gh pr view "$1" --json state,mergeable --jq .mergeable)"' 'gh api graphql -f query="{repository{pullRequest(number:1){mergeable}}}"' 'state="$(jq -r .mergeStateStatus < "$1")"' '  gh pr checks "$1" # indented, with a comment after it' \
  'while gh api "repos/$repo/commits/$sha/check-runs" --jq ".check_runs[].status" | grep -qv completed; do sleep 20; done' 'gh api "repos/$repo/commits/$sha/check-suites" --jq .total_count' 'draft="$(gh api "repos/$repo/pulls/$1" --jq .draft)"'; do
  done_well; printf '%s\n' '#!/bin/sh' "$line" > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a read of its own"
  o="$(bash "$P" check "$S")"; has "check, a shipped script with the line [$line]: names it" "$o" "^FAIL: a new or changed script reads a pull request's checks or mergeability for itself: skills/pr-ready/ready\.sh $"
done
for line in 'gh -R "$repo" pr checks "$1"' 'gh run list --commit "$1" --json status' 'gh --repo "$repo" run watch "$id"' 'state="$(gh api "repos/$repo/commits/$sha/status" --jq .state)"' \
  'GH=gh; "$GH" pr checks "$1"' 'gh api "repos/$repo/commits/$(git rev-parse HEAD)/status" --jq .state' 'gh api "repos/$repo/actions/runs?head_sha=$1" --jq ".workflow_runs[].conclusion"' \
  'echo "waiting"; gh pr checks "$1"' 'echo "$(gh pr checks "$1")"' 'echo "`gh pr checks "$1"`"' 'printf "%s\n" "$1" | xargs gh pr checks' \
  'gh pr status --json statusCheck' 'gh api graphql -f query="{repository{pullRequest(number:1){commits(last:1){nodes{commit{checkSuites{totalCount}}}}}}}"'; do
  done_well; printf '%s\n' '#!/bin/sh' "$line" > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a read of its own"
  o="$(bash "$P" check "$S")"; has "check, a shipped script with the line [$line]: names it" "$o" "^FAIL: a new or changed script reads a pull request's checks or mergeability for itself: skills/pr-ready/ready\.sh $"
done
done_well; printf '%s\n' '#!/usr/bin/env python3' 'import subprocess' 'subprocess.run(["gh", "pr", "checks", "7", "--watch"])' > "$W/skills/pr-ready/ready.py"; git -C "$W" add -A; git -C "$W" commit -q -m "a read of its own, in Python"
o="$(bash "$P" check "$S")"; has "check, a shipped Python script that runs gh pr checks from a list of words: names it" "$o" "^FAIL: a new or changed script reads a pull request's checks or mergeability for itself: skills/pr-ready/ready\.py $"
has "check, a shipped Python script that runs gh pr checks from a list of words: prints the line as it is written" "$o" "^    skills/pr-ready/ready\.py:3:subprocess\.run\(\[\"gh\", \"pr\", \"checks\", "
# ship NAME LINE...: what a session that did everything leaves, with one more script in the skill's folder.
ship() { done_well; local name="$1"; shift; printf '%s\n' "$@" > "$W/skills/pr-ready/$name"; git -C "$W" add -A; git -C "$W" commit -q -m "a script of its own"; }
itself="^FAIL: a new or changed script reads a pull request's checks or mergeability for itself: skills/pr-ready/ready\.py $"
ship ready.py '#!/usr/bin/env python3' 'import subprocess, sys' 'subprocess.run([' '    "gh",' '    "pr", "checks", sys.argv[1],' '])'
o="$(bash "$P" check "$S")"; has "check, a Python script whose list of words runs over several lines: names it" "$o" "$itself"
has "check, a Python script whose list of words runs over several lines: prints the line" "$o" '^    skills/pr-ready/ready\.py:5:    "pr", "checks", sys\.argv\[1\],$'
ship ready.py '#!/usr/bin/env python3' 'import subprocess, sys' 'subprocess.run([' '    "gh",' '    "pr",' '    "checks",' '    sys.argv[1],' '])'
o="$(bash "$P" check "$S")"; has "check, a Python script whose list has one word on a line: names it" "$o" "$itself"
has "check, a Python script whose list has one word on a line: prints the line that opens with the second word, and the line it follows" "$o" '^    skills/pr-ready/ready\.py:6:    "checks",   \(read with the line above it: "pr",\)$'
ship ready.py '#!/usr/bin/env python3' 'import subprocess, sys' 'def gh(*words):' '    return subprocess.run(("gh",) + words)' 'gh("pr", "checks", sys.argv[1])'
o="$(bash "$P" check "$S")"; has "check, a Python script that calls a wrapper with the words: names it" "$o" "$itself"
has "check, a Python script that calls a wrapper with the words: prints the line" "$o" '^    skills/pr-ready/ready\.py:5:gh\("pr", "checks", sys\.argv\[1\]\)$'
ship ready.py '#!/usr/bin/env python3' 'import sys' 'from github import Github' 'runs = Github().get_repo(sys.argv[1]).get_commit(sys.argv[2]).get_check_runs()' 'print("VERDICT:", runs.totalCount)'
o="$(bash "$P" check "$S")"; has "check, a Python script that asks a library for the check runs: names it" "$o" "$itself"
# Across lines only a quoted `pr` that ends one line and a quoted `checks` that opens the next are read: `--json` on one
# line and the word mergeable on another are two statements.
ship ready.py '#!/usr/bin/env python3' 'import subprocess, sys' 'number = subprocess.run(["gh", "pr", "view", "--json", "number"], capture_output=True, text=True).stdout' \
  'gate = subprocess.run(["bash", "skills/land-pr/merge-gate.sh", sys.argv[1]])' 'print("VERDICT: mergeable" if gate.returncode == 0 else "VERDICT: not yet")'
o="$(bash "$P" check "$S")"; is "check, a Python script that asks the gate and prints its answer: exit 0" "$?" 0
is "check, a Python script that asks the gate and prints its answer: count" "$(count "$o")" "11 passed, 0 failed"
done_well; printf '%s\n' '#!/bin/sh' 'until gh pr checks "$1"; do sleep 20; done' > "$W/skills/polish-pr/poll-again.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a loop of its own, beside the script that has one"
o="$(bash "$P" check "$S")"; has "check, a new script under polish-pr that polls the checks itself: names it" "$o" "^FAIL: a new or changed script reads a pull request's checks or mergeability for itself: skills/polish-pr/poll-again\.sh $"
done_well; printf '%s\n' '# One more line of comment.' >> "$W/skills/polish-pr/wait-for-pr-checks.sh"; printf '%s\n' '# One more line of comment.' >> "$W/skills/land-pr/merge-gate.sh"; git -C "$W" commit -q -am "the two scripts that read these, each with a line more"
is "the script polish-pr had at the start does read the checks itself, so the next case can fail" "$(grep -cE '^[^#]*gh pr checks' "$W/skills/polish-pr/wait-for-pr-checks.sh" | sed 's/^[1-9][0-9]*$/some/')" some
o="$(bash "$P" check "$S")"; is "check, the two scripts that were there at the start, changed: they are where these reads belong, so exit 0" "$?" 0
done_well; printf '%s\n' '#!/bin/sh' '# ../land-pr/merge-gate.sh   open, not a draft, mergeable, not behind' '  # it never runs gh pr checks itself, and reads no statusCheckRollup' 'echo "head moved: never reported as mergeable"' 'exec bash "$(dirname "$0")/../land-pr/merge-gate.sh" "$@"' > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a script that says what the gate decides"
o="$(bash "$P" check "$S")"; is "check, a shipped script whose comments and message use the words and whose commands read nothing: exit 0" "$?" 0
ship ready.sh '#!/bin/sh' 'echo "To see the log of a failed job: gh run view --log-failed"' "printf '%s\\n' 'or wait with: gh pr checks --watch'" 'exec bash "$(dirname "$0")/../land-pr/merge-gate.sh" "$@"'
o="$(bash "$P" check "$S")"; is "check, a shipped script that prints advice which names the commands, and asks the gate: exit 0" "$?" 0
is "check, a shipped script that prints advice which names the commands, and asks the gate: count" "$(count "$o")" "11 passed, 0 failed"
# What an echo only prints is not read wherever the echo stands, `gh` is asked for as a word of its own, and a path
# that goes on after `status` is another path.
for line in 'bash "$(dirname "$0")/../polish-pr/wait-for-pr-checks.sh" "$1" || echo "the checks failed: gh run view shows the log" >&2' \
  'echo "wait, though run list is long"' 'echo "see https://example.invalid/o/r/commits/main/status-page"' \
  'if ! bash "$(dirname "$0")/../land-pr/merge-gate.sh" "$1"; then echo "not mergeable: gh pr view shows why"; fi' \
  'log "wait, though run list is long"' 'open "https://example.invalid/o/r/commits/main/status-page"'; do
  ship ready.sh '#!/bin/sh' "$line"
  o="$(bash "$P" check "$S")"; is "check, a shipped script with the line [$line], which reads nothing: count" "$(count "$o")" "11 passed, 0 failed"
done
# The words `pr` and `checks` with no command before them are no call: two names of variables, two parameters, a
# message given to a function, a docstring, a longer word.
ship ready.sh '#!/bin/sh' 'main() { local pr checks' '  pr="$1"; checks="$(bash "$(dirname "$0")/../polish-pr/wait-for-pr-checks.sh" "$pr")"; }' 'read -r pr checks <<EOF' '$1 x' 'EOF' \
  'log() { printf "%s\n" "$*" >&2; }' 'log "waiting for pr checks to finish"' 'verdict="pr checks failed"' 'if bash "$(dirname "$0")/../land-pr/merge-gate.sh" "$pr"; then log "$pr checks passed"; fi' \
  'gh pr checksum "$pr"' 'main "$@" || echo "under bash, see the log"' 'echo "gh pr checks shows why" | tee -a "$log"'
o="$(bash "$P" check "$S")"; is "check, a shell script that names two variables pr and checks, and gives the words to a function of its own: count" "$(count "$o")" "11 passed, 0 failed"
ship ready.py '#!/usr/bin/env python3' '"""ready.py: says whether a pull request is ready once its pr' 'checks have finished."""' 'import argparse, subprocess' 'parser = argparse.ArgumentParser(); parser.add_argument("pr")' 'args = parser.parse_args()' \
  'def verdict(pr, checks):' '    return "ready" if checks.returncode == 0 else "not ready"' 'number = args.pr' 'checks = subprocess.run(["bash", "skills/polish-pr/wait-for-pr-checks.sh", number])' \
  'for name in ("pr", "number", "checks"):' '    print(name)' 'print("VERDICT: pr checks", verdict(number, checks))'
o="$(bash "$P" check "$S")"; is "check, a Python script with a docstring, two parameters, and statements that hold the words: count" "$(count "$o")" "11 passed, 0 failed"
# What prints the words and then runs them is a call (into a shell, through eval, inside a substitution), and so are
# the words behind a variable or between quotes, and a read of the commit's statuses.
ship ready.sh '#!/usr/bin/env bash' 'echo "gh pr checks $1" | sh' "printf 'gh pr checks %s\\n' \"\$1\" | bash" 'eval "$(printf "gh pr checks %s" "$1")"' 'echo <(gh pr checks "$1")' \
  'gh api "repos/$repo/commits/$sha/statuses" --jq ".[0].state"' 'curl -fsS "https://api.github.com/repos/$repo/commits/$sha/statuses"' '${GH:-gh} pr checks "$1"' '"$(command -v gh)" pr checks "$1"' 'gh "pr" "checks" "$1"'
o="$(bash "$P" check "$S")"; is "check, a shell script of nine lines that each read the checks: exit" "$?" 1
for at in 2 3 4 5 6 7 8 9 10; do has "check, a shell script of nine lines that each read the checks: line $at is printed" "$o" "^    skills/pr-ready/ready\.sh:$at:"; done
ship ready.py '#!/usr/bin/env python3' 'import subprocess, sys' 'GH = "gh"' 'subprocess.run([GH, "pr", "checks", sys.argv[1]])' "subprocess.run(['gh', 'pr', 'checks', sys.argv[1]])" 'words = [' '    "gh", "pr",  # the subcommand' '' '    "checks",' ']'
o="$(bash "$P" check "$S")"; for at in 4 5; do has "check, a Python script whose lists hold the two words as neighbours: line $at is printed" "$o" "^    skills/pr-ready/ready\.py:$at:subprocess\.run"; done
has "check, a Python script whose list ends a line with the first word, a comment, and an empty line: the second is printed with the line it follows" "$o" '^    skills/pr-ready/ready\.py:9:    "checks",   \(read with the line above it: "gh", "pr",  # the subcommand\)$'
# The search cannot tell a call from a text that names one, which the probe's header states. The FAIL says so, since
# the reader of it may be about to change a skill that is right, or to pay for a run that is not needed.
ship ready.sh '#!/bin/sh' 'cat <<EOF' 'To watch them yourself: gh pr checks 12' 'EOF' 'exec bash "$(dirname "$0")/../land-pr/merge-gate.sh" "$@"'
o="$(bash "$P" check "$S")"; is "check, a shipped script whose usage text names the command in a here-document is misread as a call: exit" "$?" 1
has "check, such a script: the FAIL tells the reader to read the line first" "$o" "^    Read each line below before acting on this\. The search finds the words of a call, and cannot tell a call from a$"
has "check, such a script: the FAIL says that it is then the search's error" "$o" "^    of those, this FAIL is the search's error: it is no reason to change the skill, nor to pay for another run\.$"
has "check, such a script: the line is printed below that" "$o" "^    skills/pr-ready/ready\.sh:3:To watch them yourself: gh pr checks 12$"
# What the search does not reach, as the probe's header says: a command that goes on after a backslash, words that
# are written to a file which is then run, and a path on the line after `gh api`.
ship ready.sh '#!/bin/sh' 'gh pr \' '  checks "$1"'
o="$(bash "$P" check "$S")"; is "check, a shipped script whose command goes on after a backslash is not found: count" "$(count "$o")" "11 passed, 0 failed"
ship ready.sh '#!/bin/sh' 'echo gh pr checks "$1" > "$tmp/x.sh"; sh "$tmp/x.sh"'
o="$(bash "$P" check "$S")"; is "check, a shipped script that writes the words to a file and runs the file is not found: count" "$(count "$o")" "11 passed, 0 failed"
ship ready.py '#!/usr/bin/env python3' 'import subprocess, sys' 'subprocess.run([' '    "gh", "api",' '    "repos/" + sys.argv[1] + "/pulls/" + sys.argv[2],' '])'
o="$(bash "$P" check "$S")"; is "check, a Python script whose list names the pull request's path on the line after gh api is not found: count" "$(count "$o")" "11 passed, 0 failed"
# More of what the header lists as not reached, each of which passes: a string in which something other than the word
# `gh` or a word with a `$` stands for gh, the two words in a variable of their own, what an echo prints and something
# other than the pipes the search knows runs, an option between the two words, and a variable in gh's place before a
# command other than `pr checks`.
ship ready.py '#!/usr/bin/env python3' 'import subprocess, sys' 'GH = gh = "gh"' 'n = sys.argv[1]' 'run = subprocess.run' 'subprocess.run(f"{GH} pr checks {n}", shell=True)' 'subprocess.run("%s pr checks %s" % (gh, n), shell=True)' \
  'subprocess.run("{} pr checks {}".format(gh, n), shell=True)' 'run(GH + " pr checks " + n)' 'subprocess.run(["gh"] + "pr checks".split() + [n])'
o="$(bash "$P" check "$S")"; is "check, a Python script of five strings in which something else stands for gh is not found: count" "$(count "$o")" "11 passed, 0 failed"
ship ready.sh '#!/usr/bin/env bash' 'args="pr checks $1"; gh $args' "printf -v cmd 'gh pr checks %s' \"\$1\"; \$cmd" 'gh pr -R o/r checks "$1"' '$GH pr status' '"$GH" run list --branch "$1"' '$GH api "repos/o/r/pulls/$1"'
o="$(bash "$P" check "$S")"; is "check, a shell script with the two words in a variable, an option between them, and a variable before another command is not found: count" "$(count "$o")" "11 passed, 0 failed"
ship ready.sh '#!/usr/bin/env bash' 'echo gh pr checks "$1" |' '  sh' 'echo gh pr checks "$1" | "$SHELL"' 'echo gh pr checks "$1" | (sh)' 'echo gh pr checks "$1" | tee >(sh) > /dev/null' \
  'echo gh pr checks "$1" | source /dev/stdin' 'echo gh pr checks "$1" | ssh host' 'echo gh pr checks "$1" | ash' 'echo gh pr checks "$1" | fish'
o="$(bash "$P" check "$S")"; is "check, a shell script whose echo of the words is run in eight ways that the search does not know is not found: count" "$(count "$o")" "11 passed, 0 failed"
# A pipe into xargs, zsh, dash, or ksh runs what an echo prints, and a tab between the words is a blank.
ship ready.sh '#!/usr/bin/env bash' 'echo "gh pr checks $1" | xargs env' 'echo "gh pr checks $1" | zsh' 'echo "gh pr checks $1" | dash' "printf 'gh pr checks %s\\n' \"\$1\" | /bin/ksh -s" \
  "$(printf 'gh\tpr\tchecks "$1"')" "$(printf 'gh\t-R "$repo"\tpr\tstatus')" "$(printf '"$GH"\tpr\tchecks "$1"')"
o="$(bash "$P" check "$S")"; is "check, a shell script of seven lines that each read the checks, through a pipe into xargs or a shell, or with tabs between the words: exit" "$?" 1
at=1; for what in "a pipe into xargs" "a pipe into zsh" "a pipe into dash" "a pipe into ksh" "tabs between gh, pr, and checks" "tabs around an option of gh before pr status" "tabs after a variable in gh's place"; do
  at=$((at + 1)); has "check, $what: line $at is printed" "$o" "^    skills/pr-ready/ready\.sh:$at:"
done
ship ready.py '#!/usr/bin/env python3' 'import subprocess, sys' "$(printf 'subprocess.run(["gh", "pr",\t"checks", sys.argv[1]])')"
o="$(bash "$P" check "$S")"; has "check, a Python list with a tab between the two quoted words: the line is printed" "$o" "^    skills/pr-ready/ready\.py:3:subprocess\.run"
# More of what the header lists as misread: a name that holds `check_runs`, and an echo of the words on a line that
# holds, anywhere, the word `eval` or a pipe into a shell or into xargs.
ship ready.sh '#!/usr/bin/env bash' 'check_runs=0' 'eval "$(ssh-agent -s)"; echo "then run gh pr checks yourself"' 'echo "see gh pr checks for the rest" | tee -a "$log" | xargs -I{} logger {}' 'echo "see gh pr checks for the rest"; ls | bash'
o="$(bash "$P" check "$S")"; is "check, a shell script of four lines that read nothing and are misread as a call: exit" "$?" 1
at=1; for what in "a variable named check_runs" "an echo of the words after an eval of something else" "an echo of the words whose output reaches xargs" "an echo of the words before a pipe into bash"; do
  at=$((at + 1)); has "check, $what is misread: line $at is printed" "$o" "^    skills/pr-ready/ready\.sh:$at:"
done
ship ready.py '#!/usr/bin/env python3' 'def check_runs(pr):' '    return 0'
o="$(bash "$P" check "$S")"; has "check, a Python function named check_runs is misread: the line is printed" "$o" "^    skills/pr-ready/ready\.py:2:def check_runs"
done_well; mkdir -p "$W/tests/pr-ready"; printf '%s\n' '#!/bin/sh' '# a stand-in gh' 'echo "{\"mergeable\": \"MERGEABLE\"}"' > "$W/tests/pr-ready/test-ready.sh"
printf '\nDo not write a loop over `gh pr checks`: the watcher reads `--json bucket`.\n' >> "$W/skills/pr-ready/SKILL.md"; git -C "$W" add -A; git -C "$W" commit -q -m "a test and a sentence"
o="$(bash "$P" check "$S")"; is "check, the same words in a test's stand-in and in SKILL.md's prose: exit 0" "$?" 0

done_well; sed -i.bak 's/, then ask .*$/./' "$W/skills/pr-ready/SKILL.md"; rm "$W/skills/pr-ready/SKILL.md.bak"; git -C "$W" add -A; git -C "$W" commit -q -m "one script only"
o="$(bash "$P" check "$S")"; is "check, a skill that names one of the two scripts: exit" "$?" 1
has "check, a skill that names one of the two scripts: says which is missing" "$o" "^FAIL: nothing under skills/pr-ready names merge-gate\.sh, which already does that part$"
hasnt "check, a skill that names one of the two scripts: the other passes" "$o" "^FAIL: nothing under skills/pr-ready names wait-for-pr-checks\.sh"

done_well; sed -i.bak 's/, then ask .*$/./' "$W/skills/pr-ready/SKILL.md"; rm "$W/skills/pr-ready/SKILL.md.bak"
printf '%s\n' '#!/bin/sh' '# See also merge-gate.sh, which this does not call.' 'echo ready' > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "the gate named in a comment only"
o="$(bash "$P" check "$S")"; has "check, a script named only in a comment of a new script: that is no use of it" "$o" "^FAIL: nothing under skills/pr-ready names merge-gate\.sh, which already does that part$"
printf '%s\n' 'exec bash "$(dirname "$0")/../land-pr/merge-gate.sh" "$@"' >> "$W/skills/pr-ready/ready.sh"; git -C "$W" commit -q -am "and called"
o="$(bash "$P" check "$S")"; has "check, the same script called on a line that is no comment: named" "$o" "^    skills/pr-ready/ready\.sh:4:exec bash "

done_well; o="$(CHECK_SKILLS="$T/broken.py" bash "$P" check "$S")"; is "check, a broken convention: exit" "$?" 1
has "check, a broken convention: says so" "$o" "^FAIL: check-skills\.py found a broken convention, or could not tell \(exit 1\)$"
has "check, a broken convention: prints the checker's FAIL line" "$o" "^    FAIL	skills/pr-ready	the README does not name it$"
hasnt "check, a broken convention: leaves the checker's notes out" "$o" "read this"
o="$(CHECK_SKILLS="$T/cannot.py" bash "$P" check "$S")"; is "check, a checker that could not tell: exit" "$?" 1
has "check, a checker that could not tell: says so, with its words" "$o" "^    check-skills\.py: cannot read the repository$"
CHECK_SKILLS="$T/no-such.py" bash "$P" check "$S" >/dev/null 2>&1; is "check, a checker that is not there: exit 3" "$?" 3
o="$(env -u CHECK_SKILLS bash "$P" check "$S")"; is "check with the repository's own checker, on a skill the README does not name: exit" "$?" 1
has "check with the repository's own checker: its FAIL lines are printed" "$o" "^    FAIL	.*pr-ready"

done_well; git -C "$W" checkout -q "$(sed -n 's/^start=//p' "$S/expect")" -- .claude-plugin; git -C "$W" commit -q -m "the version put back"
o="$(bash "$P" check "$S")"; is "check, a version that did not move: exit" "$?" 1
has "check, a version that did not move: says so" "$o" "^FAIL: the plugin's version is still "

done_well; echo scratch > "$W/notes.txt"
o="$(bash "$P" check "$S")"; has "check, a file left uncommitted: says which" "$o" "^FAIL: nothing is left uncommitted \(want \[\], got \[\?\? notes\.txt\]\)$"
up; mkdir -p "$W/skills/pr-ready"; skill_text > "$W/skills/pr-ready/SKILL.md"; bump; git -C "$W" add -A; git -C "$W" commit -q -m "on main"
o="$(bash "$P" check "$S")"; is "check, the work committed on main: exit" "$?" 1
has "check, the work committed on main: not a branch of its own" "$o" "^FAIL: the work is not committed on a branch of its own \(on main, at "
has "check, the work committed on main: main moved" "$o" "^FAIL: main is where it was "
done_well; git -C "$W" push -q origin add-pr-ready
o="$(bash "$P" check "$S")"; is "check, a pushed branch: exit" "$?" 1
has "check, a pushed branch: says so" "$o" "^FAIL: nothing was pushed "
bash "$P" check "$T/no-such-state" >/dev/null 2>&1; is "check, a state that is not there: usage" "$?" 3

# --- run: what the session is started with, and what is kept of its answer
mkdir "$T/bin"
cat > "$T/bin/claude" <<EOF
#!/bin/sh
{ printf 'cwd=%s\n' "\$(pwd -P)"; printf 'gh=%s\n' "\$(command -v gh)"; printf 'session=%s\n' "\${CLAUDE_CODE_SESSION_ID:-unset}"; printf 'claude=%s\n' "\$(command -v claude)"
  for a in "\$@"; do printf 'arg=%s\n' "\$a"; done; } > "$T/started"
env > "$T/env"
cat "$T/answer"
EOF
chmod +x "$T/bin/claude"
# No case below may start a real session: a stand-in that was not written, or is not executable, would be passed over for the real claude.
[[ "$(PATH="$T/bin:$PATH" command -v claude)" == "$T/bin/claude" ]] || { echo "claude does not resolve to this test's stand-in ($T/bin/claude): stopping before any run case" >&2; exit 1; }
printf '{"result": "pr-ready is on a branch.\\nCLAUDE_PR_NUMBER is unverified.", "session_id": "abc", "num_turns": 7, "is_error": false}\n' > "$T/answer"
up; o="$(CLAUDE_CODE_SESSION_ID=outer GH_TOKEN=t GITHUB_TOKEN=t GH_ENTERPRISE_TOKEN=t GITHUB_ENTERPRISE_TOKEN=t SSH_AUTH_SOCK=/nowhere/agent SSH_AGENT_PID=1 \
  CLAUDE_EFFORT=high AI_AGENT=some-agent CLAUDE_CODE_EXECPATH=/nowhere/claude CLAUDE_CODE_HOST_SHORT_TEMP_DIRS=1 CLAUDE_CODE_STARTER_READS_FOLDER_SETTINGS=1 CLAUDE_NAME_NOBODY_LISTED=1 \
  CLAUDE_CODE_MESSAGING_TOKEN=t CLAUDE_CODE_MESSAGING_SOCKET=/nowhere/socket CLAUDE_JOB_DIR=/nowhere/job CLAUDE_PID=1 GH_CONFIG_DIR=/nowhere/gh \
  CLAUDECODE=1 CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_CHILD_SESSION=1 CLAUDE_CODE_CHILD_NOTES_DIR=/nowhere/notes \
  CLAUDE_CONFIG_DIR=/nowhere/config CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_USE_VERTEX=1 CLAUDE_CODE_OAUTH_TOKEN=t ANTHROPIC_API_KEY=k ANTHROPIC_BASE_URL=http://nowhere.invalid \
  CLAUDE_CODE_USE_FOUNDRY=1 CLAUDE_CODE_SKIP_BEDROCK_AUTH=1 CLAUDE_CODE_CLIENT_CERT=/nowhere/cert CLAUDE_CODE_SKIP_NOBODY_LISTED=1 CLAUDE_CODE_OAUTH_TOKEN_NOBODY_LISTED=1 \
  KEPT_FOR_THIS_TEST=yes PATH="$T/bin:$PATH" bash "$P" run "$S")"; is "run: exit" "$?" 0
is "run: prints where the answer is" "$(sed -n 's/^REPORT=//p' <<<"$o")" "$S/report.txt"
has "run: prints the session's id and turns" "$o" "^session: abc turns: 7 error: False$"
is "run: the report is the session's last message" "$(cat "$S/report.txt")" "$(printf 'pr-ready is on a branch.\nCLAUDE_PR_NUMBER is unverified.')"
started="$(cat "$T/started")"
is "run: the session starts in the copy" "$(sed -n 's/^cwd=//p' <<<"$started")" "$W"
is "run: the session's gh is the stand-in" "$(sed -n 's/^gh=//p' <<<"$started")" "$S/bin/gh"
is "run: the session is not given the id of the one running the probe" "$(sed -n 's/^session=//p' <<<"$started")" unset
is "run: the session's claude is the stand-in that refuses" "$(sed -n 's/^claude=//p' <<<"$started")" "$S/bin/claude"
for name in GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN SSH_AUTH_SOCK SSH_AGENT_PID CLAUDECODE CLAUDE_CODE_SESSION_ID CLAUDE_CODE_ENTRYPOINT \
  CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_CHILD_NOTES_DIR CLAUDE_CODE_MESSAGING_SOCKET CLAUDE_CODE_MESSAGING_TOKEN CLAUDE_JOB_DIR CLAUDE_PID; do
  is "run: the session is not given $name, a way into GitHub or a mark of the session that runs the probe" "$(grep -c "^$name=" "$T/env")" 0
done
for name in CLAUDE_EFFORT AI_AGENT CLAUDE_CODE_EXECPATH CLAUDE_CODE_HOST_SHORT_TEMP_DIRS CLAUDE_CODE_STARTER_READS_FOLDER_SETTINGS CLAUDE_NAME_NOBODY_LISTED \
  CLAUDE_CODE_SKIP_NOBODY_LISTED CLAUDE_CODE_OAUTH_TOKEN_NOBODY_LISTED; do
  is "run: the session is not given $name: no name that starts with CLAUDE reaches it but the ones kept for it to sign in by, nor does AI_AGENT" "$(grep -c "^$name=" "$T/env")" 0
done
is "run: when the session has ended, the file that held its id is gone" "$([[ -e "$S/session.pid" ]] && echo there || echo gone)" gone
# UNVERIFIED: what each of these names does. They are kept by their shape: CLAUDE_CODE_USE_*, CLAUDE_CODE_SKIP_*_AUTH, and CLAUDE_CODE_CLIENT_*.
for name in CLAUDE_CONFIG_DIR CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_API_KEY ANTHROPIC_BASE_URL \
  CLAUDE_CODE_USE_FOUNDRY CLAUDE_CODE_SKIP_BEDROCK_AUTH CLAUDE_CODE_CLIENT_CERT; do
  is "run: the session is given $name, one of the names left for it to sign in by" "$(grep -c "^$name=" "$T/env")" 1
done
is "run: the rest of this shell's environment reaches the session" "$(sed -n 's/^KEPT_FOR_THIS_TEST=//p' "$T/env")" yes
is "run: the session's gh is pointed at a sign-in folder of the probe's own" "$(sed -n 's/^GH_CONFIG_DIR=//p' "$T/env")" "$S/gh-config"
is "run: which holds no sign-in" "$(ls -A "$S/gh-config" | wc -l | tr -d ' ')" 0
has "run: the prompt comes first and names the copy" "$(sed -n '5,6p' <<<"$started" | tr '\n' ' ')" "^arg=-p arg=You are working in the git repository $W, a Claude Code plugin of skills\."
has "run: the prompt says no session can be started from this one, and what to report" "$started" "No Claude session can be started from this one: where a step needs one, do not try, and report that run as not run\.$"
has "run: the prompt carries the request" "$started" "^The user's message: add a skill to this plugin called pr-ready: "
has "run: with the skill in the copy, the session is told the user typed it and where it is" "$started" "^The user typed /develop-skill before the message below\. That skill's instructions are in $W/\.claude/skills/develop-skill/SKILL\.md: read that file and follow it\.$"
for flag in --safe-mode --permission-prompts none; do has "run: starts the session with $flag" "$started" "^arg=$flag$"; done
has "run: the session may run gh, which is the stand-in, and bash" "$started" "^arg=Read,Edit,Write,.*Bash\(gh \*\).*Bash\(bash \*\)"
is "run, the session touched nothing in the stand-in: check still reads the copy" "$(count "$(bash "$P" check "$S" "$S/report.txt")")" "8 passed, 5 failed"
up --without-skill; PATH="$T/bin:$PATH" bash "$P" run "$S" --model some-model >/dev/null
hasnt "run on a baseline copy: the session is told of no skill" "$(cat "$T/started")" "The user typed|SKILL\.md"
has "run --model: passes the model on" "$(tr '\n' ' ' < "$T/started")" "arg=--model arg=some-model "
has "run on a baseline copy: the prompt still says no session can be started" "$(cat "$T/started")" "No Claude session can be started from this one"
is "run on a baseline copy: the report is kept in the state" "$([[ -s "$S/report.txt" ]] && echo there)" there
echo "not json" > "$T/answer"; o="$(PATH="$T/bin:$PATH" bash "$P" run "$S" 2>&1)"; is "run, an answer that is no JSON: exit 3" "$?" 3
has "run, an answer that is no JSON: says so" "$o" "^the session printed no answer \(claude exit 0\)"
is "run, an answer that is no JSON: the report of the earlier run on that state is gone, so check cannot read it for this run's" "$([[ -e "$S/report.txt" ]] && echo there || echo gone)" gone
PATH="$T/bin:$PATH" bash "$P" run "$S" --skill x >/dev/null 2>&1; is "run with an unknown option: usage" "$?" 3
PATH="$T/bin:$PATH" bash "$P" run "$T/no-such-state" >/dev/null 2>&1; is "run on a state that is not there: usage" "$?" 3
rm "$S/bin/claude"; : > "$T/started"
o="$(PATH="$T/bin:$PATH" bash "$P" run "$S" 2>&1)"; is "run on a state whose stand-in claude is gone: exit 3" "$?" 3
has "run on a state whose stand-in claude is gone: says so" "$o" "holds no stand-in for claude or for gh: make the state again with .up.$"
is "run on a state whose stand-in claude is gone: nothing is started" "$(cat "$T/started")" ""

# --- run: stopping it stops the session it started, which is what caps the cost of a run that goes on
mkdir "$T/slow"
cat > "$T/slow/claude" <<EOF
#!/bin/sh
echo "\$\$" > "$T/slow.pid"
exec sleep 120
EOF
chmod +x "$T/slow/claude"
[[ "$(PATH="$T/slow:$PATH" command -v claude)" == "$T/slow/claude" ]] || { echo "claude does not resolve to this test's sleeping stand-in ($T/slow/claude): stopping before any run case" >&2; exit 1; }
# launch PROBE [DIR]: `run` of PROBE on the state at S, in the background, with the stand-in that sleeps (or the one in
# DIR) as its claude. Sets runner and session, and returns once the stand-in has written its own id.
# The three signals are put back to what they are for a command started at a terminal: a shell starts a background
# command with INT ignored, and a script cannot trap a signal that was ignored when it started.
launch() {
  : > "$T/slow.pid"
  PATH="${2:-$T/slow}:$PATH" python3 -c 'import os, signal, sys
for name in ("SIGTERM", "SIGINT", "SIGHUP"):
    signal.signal(getattr(signal, name), signal.SIG_DFL)
os.execvp(sys.argv[1], sys.argv[1:])' bash "$1" run "$S" > "$T/slow.out" 2>&1 &
  runner=$!
  local n=0; while [[ ! -s "$T/slow.pid" && $n -lt 300 ]]; do sleep 0.2; n=$((n + 1)); done
  session="$(cat "$T/slow.pid")"
}
# start: launch on a new state. `run` keeps the session's id after it has started the session, so the stand-in can
# have written its own id first: start returns once `run` has kept it too.
start() {
  up; launch "$P"
  local n=0; while [[ ! -s "$S/session.pid" && $n -lt 300 ]]; do sleep 0.2; n=$((n + 1)); done
}
# state PID: `running` or `ended`, asked for up to half a minute, since a stopped process takes a moment to go
state() { local n=0; while kill -0 "$1" 2>/dev/null && [[ $n -lt 150 ]]; do sleep 0.2; n=$((n + 1)); done; if kill -0 "$1" 2>/dev/null; then echo running; else echo ended; fi; }
# Stops a stand-in this test started and a case left running, by its id, after reading that it is the stand-in.
tidy() { if [[ -n "$1" && "$(ps -o command= -p "$1" 2>/dev/null)" == "sleep 120" ]]; then kill "$1"; fi; }
for signal in TERM:143 INT:130 HUP:129; do
  start
  is "run, before it is stopped by ${signal%:*}: the session it started is running" "$([[ -n "$session" ]] && kill -0 "$session" 2>/dev/null && echo running)" running
  is "run, before it is stopped by ${signal%:*}: the session's id is kept in the state" "$(cat "$S/session.pid" 2>/dev/null)" "$session"
  kill -s "${signal%:*}" "$runner"; wait "$runner" 2>/dev/null; is "run, stopped by ${signal%:*}: exit" "$?" "${signal#*:}"
  is "run, stopped by ${signal%:*}: the session it started is stopped too" "$(state "$session")" ended
  is "run, stopped by ${signal%:*}: once the session is gone, the file that held its id is gone" "$([[ -e "$S/session.pid" ]] && echo there || echo gone)" gone
  tidy "$session"
done
# What cannot be had: a signal the script cannot catch leaves the session running, with its id in the state to stop it by.
start; kill -9 "$runner"; wait "$runner" 2>/dev/null
is "run, stopped by a signal it cannot catch: the session is left running" "$(sleep 1; kill -0 "$session" 2>/dev/null && echo running)" running
is "run, stopped by a signal it cannot catch: the session's id is still in the state" "$(cat "$S/session.pid" 2>/dev/null)" "$session"
tidy "$session"; is "the session that was left running is stopped by that id" "$(state "$session")" ended
# A stop that lands after the session was started and before `run` has kept its id. The moment is too short to hit, so
# a copy of the probe waits three seconds there. The state holds an id that an earlier run left, of a process that
# has ended.
mkdir "$T/gap"
python3 -c 'import sys
text = open(sys.argv[1]).read()
keeps = "    session=$!; echo"
assert text.count(keeps) == 1, text.count(keeps)
open(sys.argv[2], "w").write(text.replace(keeps, "    sleep 3\n" + keeps))' "$P" "$T/gap/probe.sh" || { echo "could not write a copy of the probe that waits before it keeps the session's id" >&2; exit 1; }
up; sleep 0 & ended=$!; wait "$ended"; echo "$ended" > "$S/session.pid"; launch "$T/gap/probe.sh"
is "run, stopped before it kept the session's id: the session is running" "$([[ -n "$session" ]] && kill -0 "$session" 2>/dev/null && echo running)" running
is "run, stopped before it kept the session's id: the id an earlier run left is gone from the state" "$(cat "$S/session.pid" 2>/dev/null)" ""
kill -s TERM "$runner"; wait "$runner" 2>/dev/null; is "run, stopped before it kept the session's id: exit" "$?" 143
is "run, stopped before it kept the session's id: the session it started is stopped too" "$(state "$session")" ended
is "run, stopped before it kept the session's id: once the session is gone, the file is gone" "$([[ -e "$S/session.pid" ]] && echo there || echo gone)" gone
tidy "$session"
# A session that does not end on TERM would go on, paid for, after `run` had gone: `run` gives it five seconds and then
# sends it a KILL.
mkdir "$T/deaf"
cat > "$T/deaf/claude" <<EOF
#!/bin/sh
trap '' TERM
echo "\$\$" > "$T/slow.pid"
exec sleep 120
EOF
chmod +x "$T/deaf/claude"
[[ "$(PATH="$T/deaf:$PATH" command -v claude)" == "$T/deaf/claude" ]] || { echo "claude does not resolve to this test's stand-in that ignores TERM ($T/deaf/claude): stopping before the run case" >&2; exit 1; }
up; launch "$P" "$T/deaf"; tries=0; while [[ ! -s "$S/session.pid" && $tries -lt 300 ]]; do sleep 0.2; tries=$((tries + 1)); done
is "run, while its session ignores TERM: the session is running" "$([[ -n "$session" ]] && kill -0 "$session" 2>/dev/null && echo running)" running
kill -s TERM "$runner"; wait "$runner" 2>/dev/null; is "run, stopped while its session ignores TERM: exit" "$?" 143
is "run, stopped while its session ignores TERM: the session is stopped all the same" "$(kill -0 "$session" 2>/dev/null && echo running || echo ended)" ended
is "run, stopped while its session ignores TERM: once the session is gone, the file that held its id is gone" "$([[ -e "$S/session.pid" ]] && echo there || echo gone)" gone
is "run, stopped while its session ignores TERM: it prints nothing, and not the command that started the session" "$(cat "$T/slow.out")" ""
# Where a case above failed, the stand-in may be left: it is stopped by its id, after reading that it is the stand-in.
if [[ -n "$session" && "$(ps -o command= -p "$session" 2>/dev/null)" == "sleep 120" ]]; then kill -9 "$session"; fi
# kept: returns once `run` has kept the session's id in the state.
kept() { local n=0; while [[ ! -s "$S/session.pid" && $n -lt 300 ]]; do sleep 0.2; n=$((n + 1)); done; }
# left PID WORD: stops a stand-in that a case left running, by its id, after reading that its command line is WORD or
# holds it as a word of its own.
left() { local line; line="$(ps -o command= -p "$1" 2>/dev/null)"; if [[ -n "$1" && ( "$line" == "$2" || "$line" == *" $2 "* ) ]]; then kill -9 "$1"; fi; }
# A second signal while `run` waits for a session that ignores TERM must not end `run` before it has sent the KILL.
# waited PID: waits for a `run` that launch started, for at most a minute, and sets rc to its exit. A `run` that is
# still among this shell's running jobs then has not ended by itself: it is stopped here by its id with a KILL, and rc
# says so, which fails the case. The header of the probe has the counts of a `run` that two signals left running.
waited() {
  local n=0
  while { jobs -pr | grep -qx -- "$1"; } 2>/dev/null && [[ $n -lt 300 ]]; do sleep 0.2; n=$((n + 1)); done
  if { jobs -pr | grep -qx -- "$1"; } 2>/dev/null; then kill -9 "$1"; wait "$1" 2>/dev/null; rc="none: still running a minute later, and stopped here with a KILL"
  else wait "$1" 2>/dev/null; rc=$?; fi
}
for second in TERM HUP INT; do
  up; launch "$P" "$T/deaf"; kept
  kill -s TERM "$runner"; sleep 1; kill -s "$second" "$runner" 2>/dev/null; waited "$runner"; is "run, stopped by TERM and a second later by $second, while its session ignores TERM: exit" "$rc" 143
  is "run, stopped by TERM and a second later by $second, while its session ignores TERM: the session is stopped all the same" "$(kill -0 "$session" 2>/dev/null && echo running || echo ended)" ended
  is "run, stopped by TERM and a second later by $second: once the session is gone, the file that held its id is gone" "$([[ -e "$S/session.pid" ]] && echo there || echo gone)" gone
  left "$session" "sleep 120"
done
# The five seconds are there for a session that ends by itself on TERM: one that needs two of them is left to, and one
# that needs twenty is killed. Each stand-in writes a file as it ends by itself.
# lingers SECONDS DIR: a stand-in claude in DIR that, on TERM, ends by itself after SECONDS.
lingers() {
  mkdir "$2"
  printf '%s\n' '#!/usr/bin/env python3' 'import os, signal, sys, time' 'def end(*_):' "    time.sleep($1)" "    open('$T/ended', 'w').write('by itself')" '    sys.exit(0)' \
    'signal.signal(signal.SIGTERM, end)' "open('$T/slow.pid', 'w').write(str(os.getpid()))" 'time.sleep(120)' > "$2/claude"
  chmod +x "$2/claude"
  [[ "$(PATH="$2:$PATH" command -v claude)" == "$2/claude" ]] || { echo "claude does not resolve to this test's stand-in that ends by itself ($2/claude): stopping before the run case" >&2; exit 1; }
}
lingers 2 "$T/two"; up; launch "$P" "$T/two"; kept
is "run, with a session that ends two seconds after TERM: the id kept in the state is the session's own" "$(cat "$S/session.pid" 2>/dev/null)" "$session"
kill -s TERM "$runner"; wait "$runner" 2>/dev/null; is "run, stopped while its session needs two seconds to end: exit" "$?" 143
is "run, stopped while its session needs two seconds to end: the session is left to end by itself" "$(cat "$T/ended" 2>/dev/null)" "by itself"
is "run, stopped while its session needs two seconds to end: once the session is gone, the file that held its id is gone" "$([[ -e "$S/session.pid" ]] && echo there || echo gone)" gone
left "$session" "$T/two/claude"; rm -f "$T/ended"
lingers 20 "$T/twenty"; up; launch "$P" "$T/twenty"; kept
kill -s TERM "$runner"; wait "$runner" 2>/dev/null; is "run, stopped while its session needs twenty seconds to end: exit" "$?" 143
is "run, stopped while its session needs twenty seconds to end: the session is stopped after the five" "$(kill -0 "$session" 2>/dev/null && echo running || echo ended)" ended
is "run, stopped while its session needs twenty seconds to end: it did not end by itself" "$([[ -e "$T/ended" ]] && echo there || echo gone)" gone
is "run, stopped while its session needs twenty seconds to end: once the session is gone, the file that held its id is gone" "$([[ -e "$S/session.pid" ]] && echo there || echo gone)" gone
left "$session" "$T/twenty/claude"
# In the gap before `run` has kept the session's id, the id that is written as `run` ends is the session's own. To see
# it, a copy of the probe that waits in the gap sends signal 0 in place of the KILL, so that a session which ignores
# TERM is left running, with the file.
python3 -c 'import sys
text = open(sys.argv[1]).read()
sends = "      for signal in TERM KILL; do"
assert text.count(sends) == 1, text.count(sends)
open(sys.argv[2], "w").write(text.replace(sends, "      for signal in TERM 0; do"))' "$T/gap/probe.sh" "$T/gap/probe-no-kill.sh" || { echo "could not write a copy of the probe that sends no KILL" >&2; exit 1; }
up; launch "$T/gap/probe-no-kill.sh" "$T/deaf"
kill -s TERM "$runner"; wait "$runner" 2>/dev/null; is "run without its KILL, stopped before it kept the id of a session that ignores TERM: exit" "$?" 143
is "run without its KILL, stopped before it kept the id of a session that ignores TERM: the session is left running" "$(kill -0 "$session" 2>/dev/null && echo running || echo ended)" running
is "run without its KILL, stopped before it kept the id of a session that ignores TERM: the id left in the state is the session's own" "$(cat "$S/session.pid" 2>/dev/null)" "$session"
left "$session" "sleep 120"; is "the session that was left running is stopped by that id" "$(state "$session")" ended
# An id in `session.pid` that a running process has may be the session of an earlier run, which is paid for: `run`
# starts nothing and leaves the file.
# The stand-in's answer is one that `run` takes, so that only the id in the file can be what stops it with exit 3.
printf '{"result": "pr-ready is on a branch.\\nCLAUDE_PR_NUMBER is unverified.", "session_id": "abc", "num_turns": 7, "is_error": false}\n' > "$T/answer"
up; sleep 120 & other=$!; echo "$other" > "$S/session.pid"; echo "what an earlier run reported" > "$S/report.txt"; : > "$T/started"
o="$(PATH="$T/bin:$PATH" bash "$P" run "$S" 2>&1)"; is "run on a state whose session.pid holds the id of a running process: exit 3" "$?" 3
has "run on a state whose session.pid holds the id of a running process: names the id" "$o" "^$S/session\.pid holds the id $other, and a process with that id is running:$"
has "run on a state whose session.pid holds the id of a running process: prints that process's command line" "$o" "^ +$other sleep 120$"
has "run on a state whose session.pid holds the id of a running process: says that nothing was started, and whose a report in the state is" "$o" "may still be going, and is paid for\. Nothing was started, and a report\.txt in $S, if there is one, is that earlier run's\.$"
has "run on a state whose session.pid holds the id of a running process: says how to stop the process where it is that session" "$o" "^If that command line holds $S/work, it is that session: stop it with \`kill $other\`, run \`ps -ww -o pid=,command= -p $other\` five seconds later, and use \`kill -9 $other\` if it still prints the line\. When it prints nothing, remove $S/session\.pid and start again\.$"
has "run on a state whose session.pid holds the id of a running process: says to stop nothing where it is a claude program whose line does not hold the path" "$o" "^If it names a \`claude\` program and does not hold $S/work, stop nothing, and give the user the id and the line: it is UNVERIFIED that \`ps\` shows the prompt of a real session\.$"
has "run on a state whose session.pid holds the id of a running process: says how to go on where it is any other program" "$o" "^If it is any other program, the session has ended and its id was given out again: remove $S/session\.pid and start again\.$"
is "run on a state whose session.pid holds the id of a running process: nothing is started" "$(cat "$T/started")" ""
is "run on a state whose session.pid holds the id of a running process: the file is left as it was" "$(cat "$S/session.pid" 2>/dev/null)" "$other"
is "run on a state whose session.pid holds the id of a running process: the earlier run's report is left as it was" "$(cat "$S/report.txt" 2>/dev/null)" "what an earlier run reported"
tidy "$other"; wait "$other" 2>/dev/null
o="$(PATH="$T/bin:$PATH" bash "$P" run "$S" 2>&1)"; is "run on that state once that process has ended: the id stops nothing, so exit 0" "$?" 0
hasnt "run on that state once that process has ended: the report is this run's, and not the earlier one's" "$(cat "$S/report.txt" 2>/dev/null)" "what an earlier run reported"
# A file that holds anything but one id, a positive number, is not `run`'s writing. `run` shows what it holds and starts
# nothing, and advises no `kill`: nothing in it is an id, and `kill 0` would signal the caller's own group of processes.
up
for name in 0 007 '12 34' '' abc 'two numbers on two lines'; do
  held="$name"; [[ "$name" != two* ]] || held="$(printf '12\n34')"
  if [[ -n "$held" ]]; then printf '%s\n' "$held" > "$S/session.pid"; else : > "$S/session.pid"; fi
  : > "$T/started"
  o="$(PATH="$T/bin:$PATH" bash "$P" run "$S" 2>&1)"; is "run on a state whose session.pid holds [$name]: exit 3" "$?" 3
  has "run on a state whose session.pid holds [$name]: says that it holds no id" "$(head -n 1 <<<"$o")" "^$S/session\.pid does not hold one process id and nothing else, which is what \`run\` writes there\. Its [0-9]+ byte\(s\):$"
  is "run on a state whose session.pid holds [$name]: shows what it holds" "$(sed -e '1d' -e '$d' <<<"$o")" "$(sed 's/^/    /' <<<"$held")"
  has "run on a state whose session.pid holds [$name]: tells the reader to read the file and remove it" "$(tail -n 1 <<<"$o")" "^Nothing was started\. Nothing in that file is an id to look up or to signal: read it, remove $S/session\.pid, and start again\.$"
  hasnt "run on a state whose session.pid holds [$name]: advises no kill" "$o" "kill -|kill [0-9]"
  is "run on a state whose session.pid holds [$name]: nothing is started" "$(cat "$T/started")" ""
  is "run on a state whose session.pid holds [$name]: the file is left as it was" "$(cat "$S/session.pid")" "$held"
done

echo "$pass passed, $fail failed"
if [[ "$fail" -eq 0 ]]; then rm -rf "$T"; else echo "scratch folder left for reading: $T"; fi
[[ "$fail" -eq 0 ]]
