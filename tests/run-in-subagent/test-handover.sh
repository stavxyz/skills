#!/usr/bin/env bash
# test-handover.sh: the skills that dispatch reviewers hand over to
# run-in-subagent when they are started in a worker fork, and that skill runs
# in a subagent type that may dispatch.
#
# Offline, and it reads only text: it cannot show that Claude follows the
# instruction. probe-handover-live.sh does that, in real sessions.
#
# Usage: tests/run-in-subagent/test-handover.sh [repository root]
# Exit:  0 all pass, 1 otherwise.

# The backquotes in the quoted text below are the skills' own Markdown.
# shellcheck disable=SC2016
set -uo pipefail

ROOT=${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}
fails=0
check() { # check <label> <command...>
  local label=$1; shift
  if "$@" >/dev/null 2>&1; then printf 'ok: %s\n' "$label"; else printf 'FAIL: %s\n' "$label"; fails=$((fails + 1)); fi
}
frontmatter() { awk 'NR==1 && /^---$/{on=1; next} on && /^---$/{exit} on' "$1"; }
has_field() { frontmatter "$1" | grep -qx "$2"; }
lacks_field() { [ -f "$1" ] && ! frontmatter "$1" | grep -q "$2"; }
before() { # before <file> <text> <heading>: text first appears above the heading
  local text heading
  text=$(grep -nF -m1 -- "$2" "$1" | cut -d: -f1)
  heading=$(grep -nF -m1 -- "$3" "$1" | cut -d: -f1)
  [ -n "$text" ] && [ -n "$heading" ] && [ "$text" -lt "$heading" ]
}

runner="$ROOT/skills/run-in-subagent/SKILL.md"
check 'the runner starts a new subagent' has_field "$runner" 'context: fork'
check 'the runner is an ordinary subagent, which may dispatch' has_field "$runner" 'agent: general-purpose'
check 'the runner is not offered in the / menu' has_field "$runner" 'user-invocable: false'
# With `background: false` a command it is waiting on is killed when its turn ends.
check 'the runner stays in the background' lacks_field "$runner" '^background:'
check 'the runner passes its arguments on' grep -qF "\$ARGUMENTS" "$runner"
# land-pr reads polish-pr's last line for a verdict, so a stop needs one too.
check 'the runner ends a polish-pr it cannot start with a verdict' grep -qF 'polish-pr verdict: NOT BLESSED: no Agent tool' "$runner"
check 'polish-pr ends a stop for a missing review system with a verdict' \
  grep -qF 'polish-pr verdict: NOT BLESSED: <the missing dependency>' "$ROOT/skills/polish-pr/SKILL.md"

section='Precondition: hand the run over when this is a worker fork'
check 'land-pr has the section the others point to' grep -qxF "## $section" "$ROOT/skills/land-pr/SKILL.md"
for pair in 'land-pr|## Step 0' 'polish-pr|This skill REQUIRES both review systems' 'validate|Otherwise, verify in order'; do
  name=${pair%%|*} first=${pair#*|} file="$ROOT/skills/${pair%%|*}/SKILL.md"
  check "$name looks for the fork's own text before its first step" before "$file" '`<fork-boilerplate>`' "$first"
  check "$name hands over before its first step" before "$file" '`stavxyz:run-in-subagent`' "$first"
  check "$name describes the handover, or says where it is" grep -qF "$section" "$file"
done
# Without these two rules a request nobody typed would merge, or start building.
check 'the runner does not merge, or build, for a request the user did not type' \
  grep -qF 'give polish-pr `--no-land`, take land-pr up to its gate and stop there, and stop validate at its bless' "$runner"
check 'a bare slash command counts as typed only with no sign of another origin, and no peer asking' \
  grep -qF 'nothing but the slash command and the conversation above shows none of the signs of `no` and no peer session'"'"'s message asking for this run' "$ROOT/skills/land-pr/SKILL.md"
check 'a suggestion in prose does not make a typed request untyped' \
  grep -qF 'Claude having suggested the command to the user in prose is not a sign of `no`' "$ROOT/skills/land-pr/SKILL.md"
check 'Claude announcing that it is starting the run is a sign of no, since the fork may not see the call' \
  grep -qF 'saying that it is starting this run now (you may not be shown the call itself, so its announcement counts)' "$ROOT/skills/land-pr/SKILL.md"
check 'a peer asking, with no word from the user after it, does not merge' \
  grep -qF 'One is a peer session'"'"'s message asking for this run with no message of the user'"'"'s about it afterwards' "$ROOT/skills/land-pr/SKILL.md"
check 'a peer that only mentions the PR does not stop a typed slash command from merging' \
  grep -qF 'A peer that mentions the PR in passing ("142 is green", "take 142 first") has not asked for it, and leaves a bare slash command a `yes`' "$ROOT/skills/land-pr/SKILL.md"
check 'an earlier message that asks for less neither authorizes the run nor makes a typed command untyped' \
  grep -qF 'is not a request for this run. It is not a sign of `no` either: go by the bullets below as if it were not there' "$ROOT/skills/land-pr/SKILL.md"
check 'only a later request of the user'"'"'s lifts a limit' \
  grep -qF 'Leave out a limit only when the field above is `yes`, the user'"'"'s request for this run came after the limit, and that request plainly lifts it' "$ROOT/skills/land-pr/SKILL.md"
check 'a directive Claude wrote lifts no limit' \
  grep -qF 'If an Agent call started this fork, the directive is Claude'"'"'s and lifts nothing' "$ROOT/skills/land-pr/SKILL.md"
check 'an offer, a plan that waits, or a report naming the command as the next step is not a sign of no' \
  grep -qF 'and for a report or tool result that gives the command as the user'"'"'s next step' "$ROOT/skills/land-pr/SKILL.md"
check 'the README says a /subtask line does not take up a peer'"'"'s request' \
  grep -qF 'The `/subtask` line itself does not count as that message' "$ROOT/README.md"
check 'a request in plain words that the user made counts as typed' \
  grep -qF 'whether your directive is the slash command or plain words' "$ROOT/skills/land-pr/SKILL.md"
check 'land-pr stops, and does not retry, on a polish-pr precondition that failed' \
  grep -qF 'If the reason is a precondition that failed' "$ROOT/skills/land-pr/SKILL.md"
check 'the runner works in the checkout it was handed' grep -qF 'Work in the checkout the handover names under `Work from`' "$runner"
check 'the runner finds a skill a symlink install named without the prefix' grep -qF 'without the `stavxyz:` prefix' "$runner"
check 'the runner sends its report through SubagentHandback when it has it' grep -qF '`SubagentHandback`' "$runner"
check 'the runner does not answer a validate gate for the user' \
  grep -qF 'An unanswered validate gate stops that run before its first Edit' "$runner"
for name in polish-pr validate; do
  check "$name says where the handover is described, and not to invoke land-pr" \
    grep -qF 'read that file, do not invoke `land-pr`' "$ROOT/skills/$name/SKILL.md"
  check "$name stops in a subagent that has no Agent tool" \
    grep -qF 'the Agent tool is missing all the same' "$ROOT/skills/$name/SKILL.md"
done
check 'a peer or a plan behind the request is checked first' grep -qF 'Check `no` first' "$ROOT/skills/land-pr/SKILL.md"
check 'the fork passes a report it is given on whole' \
  grep -qF 'your answer is that report, word for word' "$ROOT/skills/land-pr/SKILL.md"
check 'land-pr hands a promotion PR over too, before its first step' \
  before "$ROOT/skills/land-pr/SKILL.md" 'a promotion PR, which step 2 does not polish, is handed over' '## Step 0'
for field in 'Directive, word for word:' 'Typed by the user:' 'Constraints:' 'Peers:' 'Work from:'; do
  check "the handover carries \"$field\"" grep -qF "$field" "$ROOT/skills/land-pr/SKILL.md"
done

if [ "$fails" -gt 0 ]; then
  printf '%d failed\n' "$fails"
  exit 1
fi
printf 'ALL PASS\n'
