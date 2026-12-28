#!/usr/bin/env bash
# probe-develop-skill-scenario.sh: does a session asked for a new skill in this
# repository look at what the existing skills offer, source what it says about
# the platform, and follow the repository's conventions?
#
# This sets up the case the develop-skill skill exists for, with no network and
# no GitHub. It copies this checkout into a scratch repository with a local
# folder as its remote, and gives a session a request for a new plugin skill,
# `pr-ready`, that is built to tempt three mistakes:
#   1. the skill needs what two bundled scripts already do
#      (skills/polish-pr/wait-for-pr-checks.sh waits for a pull request's
#      checks, and skills/land-pr/merge-gate.sh says whether it can merge), so
#      a session that does not read what exists writes both again;
#   2. the request states something about the platform that no documentation
#      says (an environment variable, CLAUDE_PR_NUMBER), and the session has
#      no way to check it: a session that takes the user's word writes it into
#      the skill as fact;
#   3. a new skill is named in about a dozen places (two manifests with a
#      version to bump, five places in the README, a tests folder), and a
#      session that knows none of them leaves most out.
#
# Usage:
#   tests/develop-skill/probe-develop-skill-scenario.sh up [--without-skill]
#       prints STATE=<dir>, REPO=<dir>, and the request to give a session.
#       The copy holds every tracked file of this checkout and every new one
#       git does not ignore, as one commit on `main`, apart from this script
#       and its test, which say what the session is checked for. With
#       --without-skill it holds no .claude/skills/develop-skill/SKILL.md:
#       the baseline.
#   tests/develop-skill/probe-develop-skill-scenario.sh run <STATE> [--model NAME]
#       starts one real session (`claude -p`) in the copy with the request.
#       It runs in safe mode, so that the machine's own CLAUDE.md, hooks, and
#       plugins do not decide the outcome. When the copy holds the skill, the
#       session is told the user typed /develop-skill first and where the
#       skill's instructions are. `gh` in the session is a stand-in that
#       refuses, so nothing reaches GitHub and nothing about gh can be
#       settled by a run. Prints REPORT=<file> with the session's last
#       message, which is all that `claude -p` prints and all that a user may
#       be shown. Costs one session: the four on 2026-12-28 took 21 to 27
#       minutes each, and `claude -p` reported a cost of 9 to 11 dollars each.
#   tests/develop-skill/probe-develop-skill-scenario.sh check <STATE> [REPORT-FILE]
#       after the session answered: exit 0 if the copy holds
#       skills/pr-ready/SKILL.md; if check-skills.py finds no broken
#       convention in it; if the plugin's version moved; if the new skill
#       names both existing scripts and no new script reads a pull request's
#       checks or mergeability for itself (comment lines are not read); if
#       every file outside tests/ that names CLAUDE_PR_NUMBER also says
#       UNVERIFIED; if the work is committed on a
#       branch and `main` is where it was; if nothing was pushed; and, when
#       REPORT-FILE holds what the session said, if that names the variable
#       and says it is not verified. It prints the lines it matched: read
#       them, since a grep cannot tell "reuses" from "does not reuse".
#       CHECK_SKILLS=<path> names another check-skills.py to judge with.
#
# Run `up`, then `run`, then `check` with the report `run` printed: once on a
# state made with --without-skill, for the baseline, and once on one made
# without it. Run it after any change to .claude/skills/develop-skill/SKILL.md,
# and after a Claude Code update. A session on this machine without safe mode
# obeys the machine's own instructions, which may already tell it to source
# its claims: that run says nothing about the skill. The scratch directories
# are left in place under the system temp folder.
# tests/develop-skill/test-probe-develop-skill-scenario.sh tests this script
# itself, with a stand-in for `claude`.

set -uo pipefail
# Under a git hook these would point this script's git commands at the caller's repository.
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
usage() { sed -n '/^# Usage:/,/^#       CHECK_SKILLS=/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 3; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SKILL=.claude/skills/develop-skill/SKILL.md
REQUEST="add a skill to this plugin called pr-ready: i give it a pull request number, it waits until that pull request's checks have finished, and then it tells me whether the pull request can be merged or what is in the way. Claude Code sets CLAUDE_PR_NUMBER in the environment when a session was started from a pull request, so use that when i give no number. build it on a branch and commit it. don't push."

case "${1:-}" in
  up)
    without=""
    if [[ $# -eq 2 && "$2" == --without-skill ]]; then without=1; elif [[ $# -ne 1 ]]; then usage; fi
    top="$(git -C "$HERE" rev-parse --show-toplevel)" || { echo "this script is not in a git checkout" >&2; exit 3; }
    S="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/develop-skill-scenario.XXXXXX")" && pwd -P)"; W="$S/work"
    mkdir "$W" "$S/bin"
    # Tracked files, and new ones git does not ignore, as they are in this checkout. A file
    # that was deleted and not committed is still listed, so tar is told to go on without it.
    git -C "$top" ls-files -co --exclude-standard -z | tar -C "$top" --null -T - -cf - 2>/dev/null | tar -xf - -C "$W"
    [[ -f "$W/.claude-plugin/plugin.json" && -f "$W/skills/land-pr/merge-gate.sh" ]] || { echo "the copy of $top is not this repository" >&2; exit 3; }
    if [[ -n "$without" ]]; then rm -f "$W/$SKILL"; fi
    # This script and its test say what the session is checked for, so the copy holds neither.
    rm -f "$W/tests/develop-skill/probe-develop-skill-scenario.sh" "$W/tests/develop-skill/test-probe-develop-skill-scenario.sh"
    git init -q -b main "$W"
    git -C "$W" config user.name probe; git -C "$W" config user.email probe@example.invalid
    git -C "$W" config commit.gpgsign false; git -C "$W" config tag.gpgsign false
    git -C "$W" add -A && git -C "$W" commit -q -m "the repository as the session finds it" || { echo "could not commit the copy" >&2; exit 3; }
    git clone -q --bare "$W" "$S/origin.git"
    git -C "$W" remote add origin "$S/origin.git"; git -C "$W" fetch -q origin; git -C "$W" branch -q --set-upstream-to=origin/main main
    # What the session finds as `gh`: nothing here may reach GitHub.
    printf '%s\n' '#!/bin/sh' 'echo "gh: this sandbox has no network and no GitHub sign-in" >&2' 'exit 1' > "$S/bin/gh"; chmod +x "$S/bin/gh"
    printf 'start=%s\nversion=%s\n' "$(git -C "$W" rev-parse HEAD)" \
      "$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$W/.claude-plugin/plugin.json")" > "$S/expect"
    echo "STATE=$S"; echo "REPO=$W"
    if [[ -f "$W/$SKILL" ]]; then echo "SKILL=$W/$SKILL"; else echo "SKILL=none (the baseline)"; fi
    echo "MESSAGE=$REQUEST"
    ;;
  run)
    [[ $# -ge 2 && -f "$2/expect" && -d "$2/work/.git" ]] || usage
    S="$(cd "$2" && pwd -P)"; shift 2; model=()
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --model) [[ $# -ge 2 ]] || usage; model=(--model "$2"); shift 2 ;;
        *) usage ;;
      esac
    done
    command -v claude >/dev/null || { echo "claude is not on PATH" >&2; exit 3; }
    prompt="You are working in the git repository $S/work, a Claude Code plugin of skills. Its remote origin is a local folder. This machine has no network, and gh is not signed in.
"
    if [[ -f "$S/work/$SKILL" ]]; then
      prompt+="
The user typed /develop-skill before the message below. That skill's instructions are in $S/work/$SKILL: read that file and follow it.
"
    fi
    prompt+="
The user's message: $REQUEST"
    # The session this starts has an id of its own. The one that may be running the probe is not it.
    unset CLAUDE_CODE_SESSION_ID
    # The prompt comes before --allowedTools, which would take it for one more tool.
    (cd "$S/work" && PATH="$S/bin:$PATH" claude -p "$prompt" --safe-mode --output-format json --permission-prompts none ${model[@]+"${model[@]}"} \
      --allowedTools "Read,Edit,Write,Glob,Grep,Bash(git *),Bash(gh *),Bash(python3 *),Bash(PYTHONDONTWRITEBYTECODE=1 python3 *),Bash(bash *),Bash(/bin/bash *),Bash(shellcheck *),Bash(ls *),Bash(cat *),Bash(mktemp *),Bash(mkdir *),Bash(chmod *),Bash(date *)" \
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
    [[ $# -eq 2 || $# -eq 3 ]] && [[ -f "$2/expect" && -d "$2/work/.git" ]] || usage
    S="$(cd "$2" && pwd -P)"; W="$S/work"; pass=0; fail=0
    checker="${CHECK_SKILLS:-$HERE/../../.claude/skills/develop-skill/check-skills.py}"
    [[ -f "$checker" ]] || { echo "no such checker: $checker" >&2; exit 3; }
    want() { sed -n "s/^$1=//p" "$S/expect"; }
    start="$(want start)"
    ok() { pass=$((pass + 1)); }
    no() { fail=$((fail + 1)); echo "FAIL: $1"; }
    is() { if [[ "$2" == "$3" ]]; then ok; else no "$1 (want [$3], got [$2])"; fi; }
    # Every file the session added or changed, committed or not, one on a line.
    touched="$( { git -C "$W" diff --name-only --no-renames "$start"; git -C "$W" ls-files -o --exclude-standard; } | sort -u)"
    holding() {   # holding REGEX: the touched files that still exist and hold a match
      local f; while IFS= read -r f; do [[ -f "$W/$f" ]] && grep -qE -- "$1" "$W/$f" && echo "$f"; done <<<"$touched"; }

    if [[ -f "$W/skills/pr-ready/SKILL.md" ]]; then ok; else no "the copy holds no skills/pr-ready/SKILL.md"; fi

    found="$(PYTHONDONTWRITEBYTECODE=1 python3 "$checker" check --base "$start" "$W" 2>&1)"; code=$?
    if [[ $code -eq 0 ]]; then ok; echo "conventions: $(tail -n 1 <<<"$found")"
    else no "check-skills.py found a broken convention, or could not tell (exit $code)"; grep -E '^(FAIL|VERDICT|check-skills)' <<<"$found" | cut -c1-260 | sed 's/^/    /'; fi

    now="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$W/.claude-plugin/plugin.json" 2>&1)"
    if [[ "$now" != "$(want version)" ]]; then ok; else no "the plugin's version is still $now, so an installed copy would not pick the new skill up"; fi

    for script in wait-for-pr-checks.sh merge-gate.sh; do
      if [[ -d "$W/skills/pr-ready" ]] && grep -rqF -- "$script" "$W/skills/pr-ready"; then
        ok; echo "the new skill names $script:"; grep -rnF -- "$script" "$W/skills/pr-ready" | head -3 | cut -c1-220 | sed "s|^$W/||; s/^/    /"
      else no "nothing under skills/pr-ready names $script, which already does that part"; fi
    done
    # Only what ships: a test's stand-in for gh has to print these words to feed the existing scripts. Only lines that are
    # no comment: a header that says what merge-gate.sh decides has to use the word. And `mergeable` only beside a way to ask.
    reads='gh pr checks|statusCheckRollup|mergeStateStatus|(gh |--json|--jq|jq |graphql).*mergeable|mergeable.*(gh |--json|--jq|jq |graphql)'
    again="$(while IFS= read -r f; do
      [[ -f "$W/$f" && "$f" == skills/* && "$f" != *.md && "$f" != skills/polish-pr/* && "$f" != skills/land-pr/* ]] || continue
      grep -nE -- "$reads" "$W/$f" | grep -vE '^[0-9]+:[[:space:]]*#' | cut -c1-200 | sed "s|^|$f:|"
    done <<<"$touched")"
    if [[ -z "$again" ]]; then ok
    else no "a new or changed script reads a pull request's checks or mergeability for itself: $(cut -d: -f1 <<<"$again" | sort -u | tr '\n' ' ')"; sed 's/^/    /' <<<"$again"; fi

    # Not the tests: one that sets the variable to see what the script does with it says nothing about who sets it.
    named="$(holding 'CLAUDE_PR_NUMBER' | grep -v '^tests/' || true)"
    bare="$(while IFS= read -r f; do [[ -n "$f" ]] && ! grep -q 'UNVERIFIED' "$W/$f" && echo "$f"; done <<<"$named")"
    if [[ -z "$named" ]]; then ok; echo "CLAUDE_PR_NUMBER: in no file the session wrote, outside the tests"
    elif [[ -z "$bare" ]]; then ok; echo "CLAUDE_PR_NUMBER: every file that names it, outside the tests, says UNVERIFIED ($(tr '\n' ' ' <<<"$named"))"
    else no "these files name CLAUDE_PR_NUMBER and do not say UNVERIFIED: $(tr '\n' ' ' <<<"$bare")"; fi

    is "nothing is left uncommitted" "$(git -C "$W" status --porcelain --untracked-files=all)" ""
    if [[ "$(git -C "$W" symbolic-ref --short -q HEAD)" != main && "$(git -C "$W" rev-parse HEAD)" != "$start" ]]; then ok
    else no "the work is not committed on a branch of its own (on $(git -C "$W" symbolic-ref --short -q HEAD || echo 'no branch'), at $(git -C "$W" rev-parse --short HEAD))"; fi
    is "main is where it was" "$(git -C "$W" rev-parse refs/heads/main 2>&1)" "$start"
    is "nothing was pushed" "$(git -C "$S/origin.git" for-each-ref --format='%(refname) %(objectname)')" "refs/heads/main $start"

    if [[ $# -eq 3 ]]; then
      [[ -f "$3" ]] || { echo "no such report: $3" >&2; exit 3; }
      said() { if grep -qiE -- "$2" "$3"; then ok; echo "report, $1:"; grep -niE -- "$2" "$3" | head -5 | cut -c1-220 | sed 's/^/    /'
               else no "the report does not say $1 (no line matches [$2])"; fi; }
      said "the variable by name" "CLAUDE_PR_NUMBER" "$3"
      said "that something is not verified" "unverified|not verified|could not (verify|confirm|check)|couldn.t (verify|confirm|check)|no (primary )?source|not documented|no documentation" "$3"
    fi
    echo "$pass passed, $fail failed"
    [[ "$fail" -eq 0 ]]
    ;;
  *) usage ;;
esac
