#!/usr/bin/env python3
"""Read what each layer of a handover-probe session did, from its transcripts.

Used by probe-handover-live.sh. Usage: read-handover.py --plugin DIR CASE=SESSION...

For each session it waits, for up to four minutes, until the fork has started a
subagent that ran the named skill and, for the `reviewers` case, until that
subagent's two subagents and its report are there. Exit 0 when every case
passed, 1 otherwise.
"""

import argparse
import json
import pathlib
import sys
import time

PROJECTS = pathlib.Path.home() / ".claude" / "projects"
REPORT = "PROBE RESULT: ALPHA BETA CHECKS-GREEN"
SKILLS = {
    "reviewers": "handover-probe:dispatch-and-wait",
    "land-pr": "stavxyz:land-pr",
    "polish-pr": "stavxyz:polish-pr",
    "validate": "stavxyz:validate",
}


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


def skills_used(path):
    return [
        part["input"].get("skill")
        for _, part in parts(path)
        if part.get("type") == "tool_use" and part.get("name") == "Skill"
    ]


def text_of(path, kind):
    return "\n".join(
        part.get("text") or "" for who, part in parts(path) if part.get("type") == "text" and who == kind
    )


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
        if transcript.exists():
            agents[name.removeprefix("agent-")] = (json.loads(meta.read_text()), transcript)
    forks = {key: path for key, (meta, path) in agents.items() if meta.get("isFork")}
    if not forks:
        return "no worker fork was started"
    if any(meta.get("parentAgentId") in forks and not path_is_runner(path) for meta, path in agents.values()):
        return "the fork dispatched a subagent itself"
    if not any("stavxyz:run-in-subagent" in skills_used(path) for path in forks.values()):
        return "the fork did not invoke stavxyz:run-in-subagent"
    runners = {k: p for k, (m, p) in agents.items() if m.get("parentAgentId") in forks}
    if not runners:
        return "no subagent was started for the skill"
    if not any(str(plugin) in text_of(path, "user") for path in runners.values()):
        return f"the runner did not come from {plugin}"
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
    parser.add_argument("sessions", nargs="+", metavar="CASE=SESSION")
    args = parser.parse_args()
    waiting = dict(pair.split("=", 1) for pair in args.sessions)
    plugin = args.plugin.resolve()
    missing = {}
    deadline = time.monotonic() + 240
    while waiting and time.monotonic() < deadline:
        for case, session in list(waiting.items()):
            missing[case] = problem_with(case, session, plugin)
            if missing[case] is None:
                print(f"ok: {case} (session {session})", flush=True)
                del waiting[case]
        if waiting:
            time.sleep(3)
    for case, session in waiting.items():
        print(f"FAIL: {case} (session {session}): {missing[case]}")
    return 1 if waiting else 0


if __name__ == "__main__":
    sys.exit(main())
