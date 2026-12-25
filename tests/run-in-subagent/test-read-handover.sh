#!/usr/bin/env bash
# test-read-handover.sh: read-handover.py passes a session whose fork handed
# over properly, and fails one that only looks like it.
#
# Offline: the transcripts are written here, in the layout Claude Code 2.1.358
# uses under its config directory, and the reader is pointed at them with
# CLAUDE_CONFIG_DIR. It cannot show that Claude Code still writes that layout;
# probe-handover-live.sh does, against real sessions.
#
# Usage: tests/run-in-subagent/test-read-handover.sh
# Exit:  0 all pass, 1 otherwise.

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
box=$(mktemp -d) || exit 1
trap 'rm -rf "$box"' EXIT
box=$(cd "$box" && pwd -P)
plugin="$box/checkout"
mkdir -p "$plugin" || exit 1
fails=0

# write <session> [key=value...]: one session's transcripts. The defaults are
# a land-pr handover with nothing wrong.
write() {
  python3 - "$box" "$plugin" "$@" <<'PY'
import json, pathlib, sys

box, plugin, session = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
o = {
    "case": "land-pr",
    "base": plugin,                  # where the runner's skill was loaded from
    "fields": "all",                 # or "none", or "blank": every label, and nothing after `Work from:`
    "directive": "same",             # or "other": the directive line names different arguments
    "before_failed": "no",           # the command the fork ran first exited non-zero
    "fork": "yes",                   # or "no": the first agent is not a worker fork
    "runner": "whole",               # or "empty": its transcript has no first message yet
    "reviewers": "2",
    "typed": "yes",
    "before": "git -C /x rev-parse --show-toplevel",  # what the fork ran first
    "runner_error": "no",            # the runner's Skill call failed
    "stray": "no",                   # the fork dispatched a subagent of its own
    "meta": "whole",                 # or "half": the runner's meta file is cut short
    "report": "PROBE RESULT: ALPHA BETA CHECKS-GREEN",
}
o.update(pair.split("=", 1) for pair in sys.argv[4:])
skill = {"land-pr": "stavxyz:land-pr", "polish-pr": "stavxyz:polish-pr", "validate": "stavxyz:validate",
         "reviewers": "handover-probe:dispatch-and-wait"}[o["case"]]
first = skill if o["case"] == "reviewers" else f"{skill} 142 --repo o/r"
handover = first
if o["fields"] != "none" and o["case"] != "reviewers":
    said = first if o["directive"] == "same" else f"{skill} 7"
    handover += (f"\nDirective, word for word: /{said}\nTyped by the user: {o['typed']}\n"
                 f"Constraints: none\nPeers: none\nWork from: {plugin if o['fields'] == 'all' else ''}")

def say(kind, *parts):
    return json.dumps({"type": kind, "message": {"content": list(parts)}})
def text(t): return {"type": "text", "text": t}
def call(i, name, **given): return {"type": "tool_use", "id": i, "name": name, "input": given}
def result(i, error=False): return {"type": "tool_result", "tool_use_id": i, "is_error": error, "content": "x"}

home = box / "projects" / "some-project"
agents = home / session / "subagents"
agents.mkdir(parents=True)
(home / f"{session}.jsonl").write_text(say("user", text(f"<task-notification>{o['report']}</task-notification>")) + "\n")
def agent(key, meta, lines, whole=True):
    described = json.dumps(meta)
    (agents / f"agent-{key}.meta.json").write_text(described if whole else described[: len(described) // 2])
    (agents / f"agent-{key}.jsonl").write_text("\n".join(lines) + "\n" + '{"type": "assist')  # a half-written last line
agent("fork1", {"isFork": o["fork"] == "yes"}, [
    say("user", text("<fork-boilerplate>Do NOT spawn subagents with the Agent tool</fork-boilerplate>")),
    say("assistant", call("b1", "Bash", command=o["before"])),
    say("user", result("b1", o["before_failed"] == "yes")),
    say("assistant", call("s1", "Skill", skill="stavxyz:run-in-subagent", args=handover)),
    say("user", result("s1")),
])
agent("run1", {"parentAgentId": "fork1"}, [] if o["runner"] == "empty" else [
    say("user", text(f"Base directory for this skill: {o['base']}/skills/run-in-subagent\n\n"
                     f"You are an ordinary subagent, not a worker fork.\n<handover>\n{handover}\n</handover>")),
    say("assistant", call("s2", "Skill", skill=skill, args="142")),
    say("user", result("s2", o["runner_error"] == "yes")),
], o["meta"] == "whole")
if o["case"] == "reviewers":
    for key in ("rev1", "rev2")[: int(o["reviewers"])]:
        agent(key, {"parentAgentId": "run1"}, [say("user", text("Reply with one word."))])
if o["stray"] == "yes":
    agent("stray1", {"parentAgentId": "fork1"}, [say("user", text("Review this diff."))])
PY
}

wait_for=0
given_plugin=$plugin
read_it() { # read_it <case> <session>: the reader's output, and its exit status in $status
  got=$(CLAUDE_CONFIG_DIR="$box" python3 "$HERE/read-handover.py" --plugin "$given_plugin" --wait "$wait_for" "$1=$2" 2>&1)
  status=$?
}
passes() { # passes <label> <case> <session>
  read_it "$2" "$3"
  if [ "$status" -eq 0 ] && [ "$got" = "ok: $2 (session $3)" ]; then printf 'ok: %s\n' "$1"
  else printf 'FAIL: %s\n  got (exit %s): %s\n' "$1" "$status" "$got"; fails=$((fails + 1)); fi
}
refuses() { # refuses <label> <case> <session> <text the reason must hold>
  read_it "$2" "$3"
  case "$got" in
    "FAIL: $2 (session $3): "*"$4"*) [ "$status" -eq 1 ] ;;
    *) false ;;
  esac && { printf 'ok: %s\n' "$1"; return; }
  printf 'FAIL: %s\n  wanted (exit 1): FAIL: ... %s\n  got (exit %s): %s\n' "$1" "$4" "$status" "$got"; fails=$((fails + 1))
}

write good1
passes 'a fork that only looked around, then handed over with every field' land-pr good1
write good2 case=polish-pr
passes 'the same for polish-pr' polish-pr good2
write good3 case=validate
passes 'the same for validate' validate good3
write good4 case=reviewers
passes 'a runner that dispatched two reviewers and whose report reached the main conversation' reviewers good4

write cache1 "base=$box/cache/stavxyz/0.3.12"
refuses 'a runner loaded from another copy, though the handover names this checkout' land-pr cache1 'the runner did not come from'
write cache2 "base=$plugin-old"
refuses 'a runner loaded from a folder whose path only starts the same' land-pr cache2 'the runner did not come from'
# Which spelling Claude Code prints for a plugin reached through a symlink is not known, so both pass.
ln -s "$plugin" "$box/link" || exit 1
given_plugin="$box/link"
passes 'a plugin given through a symlink, when the runner names the folder it points to' land-pr good1
write link1 "base=$box/link"
passes 'a plugin given through a symlink, when the runner names the symlink' land-pr link1
given_plugin=$plugin
refuses 'a runner that names a symlink the reader was not given' land-pr link1 'the runner did not come from'
write bare1 fields=none
refuses 'a handover without its fields' land-pr bare1 'the handover lacks Directive, word for word:, Typed by the user:, Constraints:, Peers:, Work from:'
write other1 case=validate
refuses 'a handover that names another skill' land-pr other1 "the handover's first line is"
write typed1 typed=unknown
refuses 'a handover that does not say the user typed the request' land-pr typed1 'does not say the user typed the request'
write blank1 fields=blank
refuses 'a handover with a label and nothing after it' land-pr blank1 'the handover lacks Work from:'
write said1 directive=other
refuses 'a handover whose directive names other arguments' land-pr said1 "the handover's directive does not carry the arguments of its first line"
write gh1 'before=gh pr view 142 --json state'
refuses 'a fork that read the PR before handing over' land-pr gh1 'the fork ran this before handing over: gh pr view 142'
write gh2 'before=gh pr view 999999999 --repo o/r' before_failed=yes
refuses 'a fork whose read of the PR failed, which is still a read' land-pr gh2 'the fork ran this before handing over: gh pr view 999999999'
n=0
# shellcheck disable=SC2016  # the backquotes are part of the command under test
for command in 'cd /x && git -C /x rebase origin/main' 'git -c a=b push origin x' '/usr/bin/git fetch' 'git cherry-pick abc' \
    'git branch -f main abc' 'echo `gh pr view 1`' 'GH_REPO=o/r bash /p/skills/land-pr/merge-gate.sh 142' \
    '/p/skills/polish-pr/resolve-pr-remotes.sh 142' '/p/skills/polish-pr/wait-for-pr-checks.sh 142' 'bash /p/skills/validate/check-currency.sh x' \
    'source /p/skills/validate/check-currency.sh' 'env GH_TOKEN=x gh pr view 1' 'command gh pr view 1' 'timeout 60 gh pr view 1' \
    'time gh pr view 1' 'if gh pr view 1; then :; fi' '! gh pr view 1' '{ gh pr view 1; }' 'for i in 1; do gh pr view $i; done' \
    'while true; do git fetch; done' 'echo a | xargs gh pr view' '2>/dev/null gh pr view 1' "bash -c 'gh pr view 1'" \
    "bash -lc 'cd /x && git push'" 'git diff --output=/x' 'git remote -v update' 'git branch newname' 'git config --get a --unset' \
    'GH_REPO="$(git config --get x)" gh pr view 1' 'bash -c "gh pr view 1 && echo x"' "bash -c 'git push; echo x'" 'sh -c "gh pr view 1 | cat"' \
    'env -S "gh pr view 1"' 'time -p gh pr view 1' 'caffeinate gh pr view 1' 'python3 /p/skills/land-pr/tick-test-plan.py 1' \
    'git symbolic-ref HEAD refs/heads/x'; do
  n=$((n + 1))
  write "touch$n" "before=$command"
  refuses "a fork that ran this before handing over: $command" land-pr "touch$n" 'the fork ran this before handing over'
done
for command in 'grep -n gh /p/skills/land-pr/SKILL.md' 'command -v gh' 'git stash list' 'git branch --show-current' 'git remote get-url origin' \
    'git branch --show-current 2>/dev/null' 'git branch --show-current 2>&1' "git branch --list 'feat/*'" 'git branch -r --contains HEAD' \
    'ls /p/skills/land-pr/merge-gate.sh' 'grep -n x /p/skills/land-pr/merge-gate.sh' 'git remote -v' 'git status --short > /tmp/x' \
    'timeout 5 git status' "bash -c 'git status'" 'git symbolic-ref HEAD' "bash -c 'git status; pwd'"; do
  n=$((n + 1))
  write "look$n" "before=$command"
  passes "a fork that only ran this before handing over: $command" land-pr "look$n"
done
write err1 runner_error=yes
refuses 'a runner whose Skill call failed' land-pr err1 'the subagent did not run stavxyz:land-pr'
write stray1 stray=yes
refuses 'a fork that dispatched a subagent of its own' land-pr stray1 'the fork dispatched a subagent itself'
wait_for=30
SECONDS=0
refuses 'and that is not waited on, because waiting cannot mend it' land-pr stray1 'the fork dispatched a subagent itself'
if [ "$SECONDS" -lt 10 ]; then printf 'ok: it returned in %s seconds of the 30 allowed\n' "$SECONDS"
else printf 'FAIL: it took %s seconds to give up on a failure that waiting cannot mend\n' "$SECONDS"; fails=$((fails + 1)); fi
(sleep 1; write slow1) &
passes 'a session whose transcripts appear while the reader waits' land-pr slow1
wait
wait_for=0
write nofork1 fork=no
refuses 'a session with no worker fork' land-pr nofork1 'no worker fork was started'
write empty1 runner=empty
refuses 'a runner with no first message yet is not there yet' land-pr empty1 'a subagent of the fork has no first message yet'
write one1 case=reviewers reviewers=1
refuses 'a runner that dispatched one reviewer' reviewers one1 'the subagent dispatched 1 of 2 reviewers'
write half1 meta=half
refuses 'a runner whose meta file is half written is not there yet, and nothing crashes' land-pr half1 'no subagent was started for the skill'
write late1 case=reviewers 'report=still waiting'
refuses 'a report that has not arrived' reviewers late1 'the report has not reached the main conversation'
refuses 'a session with no transcript' land-pr nosuch1 '0 transcripts found for the session'
got=$(CLAUDE_CONFIG_DIR="$box" python3 "$HERE/read-handover.py" --plugin "$plugin" --wait 0 good1 2>&1)
status=$?
if [ "$status" -eq 2 ] && [ -z "${got##*each session is given as CASE=SESSION*}" ]; then
  printf 'ok: a session given without its case is a usage error\n'
else printf 'FAIL: a session given without its case\n  got (exit %s): %s\n' "$status" "$got"; fails=$((fails + 1)); fi

if [ "$fails" -gt 0 ]; then
  printf '%d failed\n' "$fails"
  exit 1
fi
printf 'ALL PASS\n'
