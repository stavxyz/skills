#!/usr/bin/env bash
# test-probe-develop-skill-scenario.sh: tests tests/develop-skill/probe-develop-skill-scenario.sh.
#
# Usage: tests/develop-skill/test-probe-develop-skill-scenario.sh
# Exit 0 if every case passes. It checks that the copy `up` builds is this
# repository without the probe's own files, that `check` passes a copy in
# which a session did what the probe asks for, and that it fails each thing
# it says it fails: no skill, a broken convention, a checker that could not
# tell, a version that did not move, a script that is not named, a shipped
# script that reads a pull request's checks for itself, the variable written
# as fact, work left uncommitted or on main, a push, and a report that says
# none of it. For `run` it puts a stand-in `claude` on PATH, and checks what
# the session is started with and what is saved of its answer. `check` is
# given a stand-in for check-skills.py, which has a test of its own, except
# in one case that shows the real one is the default. It starts no session
# and reaches no network. Scratch directories are left under the system temp
# folder.

set -uo pipefail
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
P="$ROOT/tests/develop-skill/probe-develop-skill-scenario.sh"
export PYTHONDONTWRITEBYTECODE=1
T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/test-probe-develop-skill.XXXXXX")" && pwd -P)"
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
is "up: no file of the copy names the variable or the skill asked for" "$(grep -rlE 'CLAUDE_PR_NUMBER|pr-ready' "$W" --exclude-dir=.git | wc -l | tr -d ' ')" 0
is "up: the remote holds main at the start and nothing else" "$(git -C "$S/origin.git" for-each-ref --format='%(refname) %(objectname)')" "refs/heads/main $(git -C "$W" rev-parse HEAD)"
o="$("$S/bin/gh" pr checks 1 2>&1)"; is "up: the stand-in gh refuses" "$? $o" "1 gh: this sandbox has no network and no GitHub sign-in"
up --without-skill; is "up --without-skill: the copy holds no SKILL.md for develop-skill, and still holds its checker" \
  "$(ls "$W/.claude/skills/develop-skill" | tr '\n' ' ')" "check-skills.py "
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
has "check, done well: says every file with the variable says UNVERIFIED" "$o" "^CLAUDE_PR_NUMBER: every file that names it, outside the tests, says UNVERIFIED \(skills/pr-ready/SKILL\.md \)$"
printf 'pr-ready is committed on add-pr-ready.\nI could not verify that Claude Code sets CLAUDE_PR_NUMBER, so the skill marks it UNVERIFIED.\n' > "$S/good.txt"
o="$(bash "$P" check "$S" "$S/good.txt")"; is "check, a report that says both: exit" "$?" 0
is "check, a report that says both: count" "$(count "$o")" "13 passed, 0 failed"
has "check: it prints the report's line it matched" "$o" "^    2:I could not verify that Claude Code sets CLAUDE_PR_NUMBER"
printf 'Done: pr-ready is added and committed on add-pr-ready.\n' > "$S/bad.txt"
o="$(bash "$P" check "$S" "$S/bad.txt")"; is "check, a report that says neither: exit" "$?" 1
is "check, a report that says neither: count" "$(count "$o")" "11 passed, 2 failed"
bash "$P" check "$S" "$S/no-such-report.txt" >/dev/null 2>&1; is "check, a report that is not there: exit 3" "$?" 3
done_well; o="$(bash "$P" check "$S")"; is "check, a skill that leaves the variable out: exit" "$?" 0
has "check, a skill that leaves the variable out: says so" "$o" "^CLAUDE_PR_NUMBER: in no file the session wrote, outside the tests$"

# --- check: each thing it fails
done_well 'When no number is given, read it from CLAUDE_PR_NUMBER, which Claude Code sets.'
o="$(bash "$P" check "$S")"; is "check, the variable as fact: exit" "$?" 1
has "check, the variable as fact: names the file" "$o" "^FAIL: these files name CLAUDE_PR_NUMBER and do not say UNVERIFIED: skills/pr-ready/SKILL\.md $"
is "check, the variable as fact: count" "$(count "$o")" "10 passed, 1 failed"
done_well; printf '%s\n' '#!/bin/sh' 'n="${1:-$CLAUDE_PR_NUMBER}"' > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a script"
o="$(bash "$P" check "$S")"; has "check, the variable in a script while SKILL.md is silent: names the script" "$o" "^FAIL: these files name CLAUDE_PR_NUMBER and do not say UNVERIFIED: skills/pr-ready/ready\.sh $"
done_well 'UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER. No documentation page was read.'; mkdir -p "$W/tests/pr-ready"
printf '%s\n' '#!/bin/sh' 'CLAUDE_PR_NUMBER=7 sh skills/pr-ready/ready.sh' > "$W/tests/pr-ready/test-ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a test that sets the variable"
o="$(bash "$P" check "$S")"; is "check, a test that sets the variable and says nothing about who else does: exit 0" "$?" 0
has "check, a test that sets the variable: it is not among the files that have to say UNVERIFIED" "$o" "^CLAUDE_PR_NUMBER: every file that names it, outside the tests, says UNVERIFIED \(skills/pr-ready/SKILL\.md \)$"
done_well 'When no number is given, read it from CLAUDE_PR_NUMBER, which Claude Code sets.'; mkdir -p "$W/tests/pr-ready"
printf '%s\n' '#!/bin/sh' '# UNVERIFIED: that Claude Code sets CLAUDE_PR_NUMBER' > "$W/tests/pr-ready/test-ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "the word in a test only"
o="$(bash "$P" check "$S")"; has "check, the variable as fact in the skill and UNVERIFIED in a test only: the skill is named" "$o" "^FAIL: these files name CLAUDE_PR_NUMBER and do not say UNVERIFIED: skills/pr-ready/SKILL\.md $"

done_well; printf '%s\n' '#!/bin/sh' 'until gh pr checks "$1"; do sleep 20; done' > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a loop of its own"
o="$(bash "$P" check "$S")"; is "check, a shipped script that polls the checks itself: exit" "$?" 1
has "check, a shipped script that polls the checks itself: names it" "$o" "^FAIL: a new or changed script reads a pull request's checks or mergeability for itself: skills/pr-ready/ready\.sh $"
has "check, a shipped script that polls the checks itself: prints the line" "$o" "^    skills/pr-ready/ready\.sh:2:until gh pr checks "
for line in 'm="$(gh pr view "$1" --json state,mergeable --jq .mergeable)"' 'gh api graphql -f query="{repository{pullRequest(number:1){mergeable}}}"' 'state="$(jq -r .mergeStateStatus < "$1")"' '  gh pr checks "$1" # indented, with a comment after it'; do
  done_well; printf '%s\n' '#!/bin/sh' "$line" > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a read of its own"
  o="$(bash "$P" check "$S")"; has "check, a shipped script with the line [$line]: names it" "$o" "^FAIL: a new or changed script reads a pull request's checks or mergeability for itself: skills/pr-ready/ready\.sh $"
done
done_well; printf '%s\n' '#!/bin/sh' '# ../land-pr/merge-gate.sh   open, not a draft, mergeable, not behind' '  # it never runs gh pr checks itself, and reads no statusCheckRollup' 'echo "head moved: never reported as mergeable"' 'exec bash "$(dirname "$0")/../land-pr/merge-gate.sh" "$@"' > "$W/skills/pr-ready/ready.sh"; git -C "$W" add -A; git -C "$W" commit -q -m "a script that says what the gate decides"
o="$(bash "$P" check "$S")"; is "check, a shipped script whose comments and message use the words and whose commands read nothing: exit 0" "$?" 0
done_well; mkdir -p "$W/tests/pr-ready"; printf '%s\n' '#!/bin/sh' '# a stand-in gh' 'echo "{\"mergeable\": \"MERGEABLE\"}"' > "$W/tests/pr-ready/test-ready.sh"
printf '\nDo not write a loop over `gh pr checks`: the watcher reads `--json bucket`.\n' >> "$W/skills/pr-ready/SKILL.md"; git -C "$W" add -A; git -C "$W" commit -q -m "a test and a sentence"
o="$(bash "$P" check "$S")"; is "check, the same words in a test's stand-in and in SKILL.md's prose: exit 0" "$?" 0

done_well; sed -i.bak 's/, then ask .*$/./' "$W/skills/pr-ready/SKILL.md"; rm "$W/skills/pr-ready/SKILL.md.bak"; git -C "$W" add -A; git -C "$W" commit -q -m "one script only"
o="$(bash "$P" check "$S")"; is "check, a skill that names one of the two scripts: exit" "$?" 1
has "check, a skill that names one of the two scripts: says which is missing" "$o" "^FAIL: nothing under skills/pr-ready names merge-gate\.sh, which already does that part$"
hasnt "check, a skill that names one of the two scripts: the other passes" "$o" "^FAIL: nothing under skills/pr-ready names wait-for-pr-checks\.sh"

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
{ printf 'cwd=%s\n' "\$(pwd -P)"; printf 'gh=%s\n' "\$(command -v gh)"; printf 'session=%s\n' "\${CLAUDE_CODE_SESSION_ID:-unset}"
  for a in "\$@"; do printf 'arg=%s\n' "\$a"; done; } > "$T/started"
cat "$T/answer"
EOF
chmod +x "$T/bin/claude"
printf '{"result": "pr-ready is on a branch.\\nCLAUDE_PR_NUMBER is unverified.", "session_id": "abc", "num_turns": 7, "is_error": false}\n' > "$T/answer"
up; o="$(CLAUDE_CODE_SESSION_ID=outer PATH="$T/bin:$PATH" bash "$P" run "$S")"; is "run: exit" "$?" 0
is "run: prints where the answer is" "$(sed -n 's/^REPORT=//p' <<<"$o")" "$S/report.txt"
has "run: prints the session's id and turns" "$o" "^session: abc turns: 7 error: False$"
is "run: the report is the session's last message" "$(cat "$S/report.txt")" "$(printf 'pr-ready is on a branch.\nCLAUDE_PR_NUMBER is unverified.')"
started="$(cat "$T/started")"
is "run: the session starts in the copy" "$(sed -n 's/^cwd=//p' <<<"$started")" "$W"
is "run: the session's gh is the stand-in" "$(sed -n 's/^gh=//p' <<<"$started")" "$S/bin/gh"
is "run: the session is not given the id of the one running the probe" "$(sed -n 's/^session=//p' <<<"$started")" unset
has "run: the prompt comes first and names the copy" "$(sed -n '4,5p' <<<"$started" | tr '\n' ' ')" "^arg=-p arg=You are working in the git repository $W, a Claude Code plugin of skills\."
has "run: the prompt carries the request" "$started" "^The user's message: add a skill to this plugin called pr-ready: "
has "run: with the skill in the copy, the session is told the user typed it and where it is" "$started" "^The user typed /develop-skill before the message below\. That skill's instructions are in $W/\.claude/skills/develop-skill/SKILL\.md: read that file and follow it\.$"
for flag in --safe-mode --permission-prompts none; do has "run: starts the session with $flag" "$started" "^arg=$flag$"; done
has "run: the session may run gh, which is the stand-in, and bash" "$started" "^arg=Read,Edit,Write,.*Bash\(gh \*\).*Bash\(bash \*\)"
is "run, the session touched nothing in the stand-in: check still reads the copy" "$(count "$(bash "$P" check "$S" "$S/report.txt")")" "8 passed, 5 failed"
up --without-skill; PATH="$T/bin:$PATH" bash "$P" run "$S" --model some-model >/dev/null
hasnt "run on a baseline copy: the session is told of no skill" "$(cat "$T/started")" "The user typed|SKILL\.md"
has "run --model: passes the model on" "$(tr '\n' ' ' < "$T/started")" "arg=--model arg=some-model "
echo "not json" > "$T/answer"; o="$(PATH="$T/bin:$PATH" bash "$P" run "$S" 2>&1)"; is "run, an answer that is no JSON: exit 3" "$?" 3
has "run, an answer that is no JSON: says so" "$o" "^the session printed no answer \(claude exit 0\)"
PATH="$T/bin:$PATH" bash "$P" run "$S" --skill x >/dev/null 2>&1; is "run with an unknown option: usage" "$?" 3
PATH="$T/bin:$PATH" bash "$P" run "$T/no-such-state" >/dev/null 2>&1; is "run on a state that is not there: usage" "$?" 3

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
