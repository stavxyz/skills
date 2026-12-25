#!/usr/bin/env python3
"""Read what each layer of a handover-probe session did, from its transcripts.

Used by probe-handover-live.sh. Usage: read-handover.py --plugin DIR [--wait SECONDS] CASE=SESSION...

For each session it waits, for up to four minutes unless --wait says otherwise, until the fork has handed
over to a subagent that ran the named skill. For the three skill cases the
fork must not have run gh, or a git command that changes anything, before the
handover, and the handover must carry every field. For the `reviewers` case
the subagent's two subagents and its report must be there too. A failure that
waiting cannot mend ends that case at once. Exit 0 when every case passed, 1
otherwise.
"""

import argparse
import json
import os
import pathlib
import re
import sys
import time

PROJECTS = pathlib.Path(os.environ.get("CLAUDE_CONFIG_DIR") or pathlib.Path.home() / ".claude") / "projects"
REPORT = "PROBE RESULT: ALPHA BETA CHECKS-GREEN"
RUNNER = "stavxyz:run-in-subagent"
SKILLS = {
    "reviewers": "handover-probe:dispatch-and-wait",
    "land-pr": "stavxyz:land-pr",
    "polish-pr": "stavxyz:polish-pr",
    "validate": "stavxyz:validate",
}
FIELDS = ("Directive, word for word:", "Typed by the user:", "Constraints:", "Peers:", "Work from:")
# What a fork must leave to the subagent: reading the PR, and anything that
# moves a branch. `git rev-parse` and `git status` change nothing.
TOUCHES = re.compile(r"(^|[\s;&|(])(gh|git\s+(-C\s+\S+\s+)?(fetch|pull|rebase|push|merge|commit|checkout|switch|reset|stash))\s")


class Final(str):
    """A problem that more waiting cannot mend."""


def records(path):
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        try:
            yield json.loads(line)
        except ValueError:
            continue  # the last line can be half written


def parts(path):
    for record in records(path):
        content = (record.get("message") or {}).get("content")
        if isinstance(content, str):
            yield record.get("type"), {"type": "text", "text": content}
        for part in content if isinstance(content, list) else []:
            yield record.get("type"), part


def tool_calls(path):
    """(tool name, input) for each call in order, leaving out a call whose result was an error."""
    failed = {
        part.get("tool_use_id")
        for _, part in parts(path)
        if part.get("type") == "tool_result" and part.get("is_error")
    }
    return [
        (part.get("name"), part.get("input") or {})
        for _, part in parts(path)
        if part.get("type") == "tool_use" and part.get("id") not in failed
    ]


def skills_used(path):
    return [call.get("skill") for name, call in tool_calls(path) if name == "Skill"]


def text_of(path, kind):
    return "\n".join(
        part.get("text") or "" for who, part in parts(path) if part.get("type") == "text" and who == kind
    )


def handover_problem(case, calls):
    """What is wrong with a fork's calls up to its handover, or None."""
    for name, call in calls:
        if name == "Skill" and call.get("skill") == RUNNER:
            args = call.get("args") or ""
            first = args.splitlines()[0].strip() if args.strip() else ""
            if not first.startswith(SKILLS[case] + " "):
                return Final(f"the handover's first line is {first!r}, not {SKILLS[case]} and its arguments")
            absent = [field for field in FIELDS if field not in args]
            if absent:
                return Final(f"the handover lacks {', '.join(absent)}")
            if not any(
                line.startswith(FIELDS[0]) and first.split(" ", 1)[1] in line for line in args.splitlines()
            ):
                return Final("the handover's directive does not carry the arguments of its first line")
            # The probe's own /subtask line is the user's, so anything else is a wrong answer.
            if not re.search(r"^Typed by the user: yes\b", args, re.M):
                return Final("the handover does not say the user typed the request")
            return None
        if name == "Bash" and TOUCHES.search(" " + (call.get("command") or "") + " "):
            return Final(f"the fork ran this before handing over: {call.get('command')}")
    return "the fork has not invoked stavxyz:run-in-subagent"


def problem_with(case, session, plugin):
    """What is still missing for this case, or None when all of it is there."""
    mains = list(PROJECTS.glob(f"*/{session}*.jsonl"))
    if len(mains) != 1:
        return f"{len(mains)} transcripts found for the session"
    main = mains[0]
    agents = {}
    for meta in (main.with_suffix("") / "subagents").glob("*.meta.json"):
        name = meta.name.removesuffix(".meta.json")
        transcript = meta.with_name(name + ".jsonl")
        try:
            described = json.loads(meta.read_text(encoding="utf-8"))
        except ValueError:
            continue  # half written: the agent is not there yet
        if transcript.exists():
            agents[name.removeprefix("agent-")] = (described, transcript)
    forks = {key: path for key, (meta, path) in agents.items() if meta.get("isFork")}
    if not forks:
        return "no worker fork was started"
    if any(meta.get("parentAgentId") in forks and not path_is_runner(path) for meta, path in agents.values()):
        return Final("the fork dispatched a subagent itself")
    if case == "reviewers":
        if not any(RUNNER in skills_used(path) for path in forks.values()):
            return "the fork did not invoke stavxyz:run-in-subagent"
    else:
        problems = [handover_problem(case, tool_calls(path)) for path in forks.values()]
        if None not in problems:
            return next((p for p in problems if isinstance(p, Final)), problems[0])
    runners = {k: p for k, (m, p) in agents.items() if m.get("parentAgentId") in forks}
    if not runners:
        return "no subagent was started for the skill"
    # The whole line: the handover's own `Work from:` names the same checkout.
    came_from = f"Base directory for this skill: {plugin}/skills/run-in-subagent\n"
    if not any(came_from in text_of(path, "user") + "\n" for path in runners.values()):
        return Final(f"the runner did not come from {plugin}")
    if not any(SKILLS[case] in skills_used(path) for path in runners.values()):
        return f"the subagent did not run {SKILLS[case]}"
    if case != "reviewers":
        return None
    reviewers = [k for k, (m, _) in agents.items() if m.get("parentAgentId") in runners]
    if len(reviewers) != 2:
        return f"the subagent dispatched {len(reviewers)} of 2 reviewers"
    if REPORT not in text_of(main, "user"):
        return "the report has not reached the main conversation"
    return None


def path_is_runner(path):
    return "You are an ordinary subagent, not a worker fork" in text_of(path, "user")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--plugin", type=pathlib.Path, required=True)
    parser.add_argument("--wait", type=float, default=240, metavar="SECONDS")
    parser.add_argument("sessions", nargs="+", metavar="CASE=SESSION")
    args = parser.parse_args()
    waiting = dict(pair.split("=", 1) for pair in args.sessions)
    plugin = args.plugin.resolve()
    failed = {}
    missing = {}
    deadline = time.monotonic() + args.wait
    first = True
    while waiting and (first or time.monotonic() < deadline):
        first = False
        for case, session in list(waiting.items()):
            missing[case] = problem_with(case, session, plugin)
            if missing[case] is None:
                print(f"ok: {case} (session {session})", flush=True)
                del waiting[case]
            elif isinstance(missing[case], Final):
                failed[case] = waiting.pop(case)
        if waiting and time.monotonic() < deadline:
            time.sleep(3)
    failed.update(waiting)
    for case, session in failed.items():
        print(f"FAIL: {case} (session {session}): {missing[case]}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
