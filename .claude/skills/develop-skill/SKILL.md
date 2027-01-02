---
name: develop-skill
description: Use when adding a skill to this repository, or changing an existing skill's SKILL.md or one of its bundled scripts, before designing or writing anything.
---

Develop the skill described here, in this repository. $ARGUMENTS

The arguments, if any, are the request in the user's own words. They say what the skill is for. They do not replace a step below.

Two commands answer what a command can, and both are in `check-skills.py`, beside this file. The steps around them are the ones a session leaves out when nobody asks: saying where a claim about the platform came from in every file that repeats it, and running the instructions on a session that has never seen them.

## Step 1: read what exists, before designing

```bash
python3 .claude/skills/develop-skill/check-skills.py inventory
```

It prints every skill's description and, for each bundled script, what it does, each way to run it, and the verdicts written out in its text. `verdicts: none found in its text` means the script builds its verdict from a variable or prints none: read the script before calling it.

- For each thing the new skill has to find out or do, write down the script that already does it.
- Call that script from the new one, by its path beside the skill (`"$here/../polish-pr/wait-for-pr-checks.sh"`). Do not write its logic a second time: a rule that lives in two scripts gets fixed in one of them.
- In the new SKILL.md, name each skill it calls and each skill it sits beside ("it only reads: merging is still land-pr").

## Step 2: source every claim about an outside system

List each statement the skill or its script makes about how something outside this repository behaves: Claude Code (a variable it sets, what a hook is handed, where a file is kept), `gh`, git, and GitHub. A statement made in the user's request is on the list too, because the user saying it is not a source. Each one is then one of two things:

- **Sourced.** A documentation page fetched today, or a command run today with its output. Write the source beside the claim: the page, or the command and the date. A run that settled a claim is kept as `tests/<skill>/probe-<what>.sh`, with a usage line, arguments in place of fixed ids, no write to anything it did not create, and a line in the README's tests listing that says when to run it again.
- **`UNVERIFIED`.** That word, in capitals, at every place the claim is stated: the SKILL.md, the script's header, the README's table row and section, and the report. Write it bare, with no backticks around it and outside a fenced block: the checker's note counts the word only where Markdown shows it as text, so a marker written as code, as it is named in this paragraph, is one the note leaves out. Other words for it ("not yet checked", "meant to hold") are not the marker: the bare word is what the checker counts and what a reader searches for. Build the skill so that it still gives a right answer when the claim is false, by asking or by stopping with the reason.

## Step 3: run the instructions on a session that has never seen them

A skill's text is tested like code: watch a session get it wrong without the text, then get it right with it. This applies to a new skill and to any change in what a SKILL.md tells a session to do.

1. Before writing the SKILL.md, write the scenario: `tests/<skill>/probe-<skill>-scenario.sh` with `up`, `run`, and `check`, on the pattern of `tests/develop-skill/probe-develop-skill-scenario.sh`. `up` builds a scratch copy, `run` starts one `claude -p --safe-mode` session in it, and `check` reads what the session left behind and its last message.
2. After the user's yes (below), run it without the skill, and write down what the session got wrong.
3. Write the SKILL.md against those mistakes. A step the session already got right needs one line and no rule.
4. Run it with the skill, which needs that yes too. If a check still fails, change the text and run again, within the number of runs the user agreed to.

Each run is one real session, paid for by the user. This repository's own scenario took 21 to 27 minutes a run on 2026-12-28, and `claude -p` reported a cost of 9 to 11 dollars for each. So build the scenario to tempt the mistakes that matter and no others, and before the first run tell the user how many runs you expect and what one cost here, and wait for a yes. The yes covers that number and no more: four runs at most (two without the skill and two with it) unless the user names another number, and a run beyond it needs a new yes. If the user says no, or nobody answers, start no run: write the scenario and its test, and put each run that was not made under `Not run` in the report. With a yes, start `run` in the background, keep its process id, and give it 45 minutes, which is well past the 27 that the longest run here took. If it has not ended by then, stop that process by its id with a plain `kill`: `run` then stops the session it started (a TERM, and a KILL if the session is still there five seconds later), removes `<STATE>/session.pid` once the session is gone, and ends. A `kill -9` of `run` cannot be caught, and leaves the session running and paid for. Wait until the `run` process itself has ended, which takes up to about ten seconds, before you look at anything else: until then the session may be ending by itself, and its file is still there. If `run` is still there twenty seconds after the `kill`, stop it with `kill -9` (seen once, on 2027-01-01 under `/bin/bash` 3.2, after two signals reached `run` with no time between them; the probe's header has the counts). Then look for `<STATE>/session.pid`. When the file is gone, `run` saw the session end. UNVERIFIED: that a command the session had started ends with it. When the file is still there, run `ps -ww -o pid=,command= -p <id>` with the id the file holds, and read the line it prints. When that line holds `<STATE>/work`, which is in the session's prompt, it is the session: stop it with `kill <id>`, run the same `ps` five seconds later, and use `kill -9 <id>` if it still prints the line. Say in the report that you had to, and with which of the two. When `ps` printed nothing the first time, or the line of a program that is not named `claude`, the session has ended: stop nothing. UNVERIFIED: that `ps` shows the prompt of a real session. So when the line names a `claude` program and does not hold `<STATE>/work`, stop nothing, and give the user the id and the line. Then count the run as made and report it as not finished. A scenario written on this pattern has to do the same: start the session in the background, keep its id, and stop it when the script is stopped. Say in the report how many runs were made. Where no session can be started at all (inside a scenario, `claude` is a stand-in that refuses), do not look for another way to start one: report each run as not run.

In the SKILL.md itself:

- The `description` says when to use the skill and nothing about what it does. (The reason given in `superpowers:writing-skills` is that a session which reads a summary of the steps follows the summary and does not open the file. UNVERIFIED: no run in this repository compared a description with a summary against one without.)
- Every wait has an end: how long, and what to do when it runs out.
- Every step has a line in the report. A step with no line there gets skipped.
- The report is the last message of the turn. In this repository's four scenario runs on 2026-12-28, `claude -p --output-format json` gave only that message as its `result`. Whether every other way of running a session shows a user the earlier messages is UNVERIFIED.

## Step 4: the conventions

```bash
python3 .claude/skills/develop-skill/check-skills.py check --base origin/main
```

Fix each `FAIL` line and read each `note`. It covers the frontmatter, each bundled script (executable, a usage header, a test that names it, a `VERDICT:` line), the README and the two manifests, and whether the two version fields are equal. Whether the version moved when a skill changed is the pre-push hook's check, not this one's, and `RELEASING.md` says which part to bump. It reads the files as they are in the checkout, committed or not.

`--base` takes the commit the branch left `main` at. In a clone with no `origin/main` the command prints `VERDICT: error (git merge-base failed ...)` and exits 3: name the commit or the branch that is there. An `origin/main` that is behind the remote makes more scripts count as new than are.

In a clone where `git config core.hooksPath .githooks` has been run, the pre-push hook runs `check` on a copy of the commit each pushed ref names, whichever branch is checked out (as long as that checkout holds `.githooks/pre-push`: git finds no hook in one that does not), and refuses the push on a `FAIL`. It does not read the checkout, so a fix that is not committed does not count there, and a file left out of the commit is missing there.

Then run each new test under the system's own bash as well, since macOS ships 3.2: `/bin/bash tests/<skill>/<test>.sh`.

## Step 5: report

The last message of the turn is the report, with every line below. "None" is an answer. A missing line is not.

```text
Skill: <name>, on branch <branch> at <commit>, pushed or not pushed
Reuses: <each existing script it calls>. New: <each new script, and why no existing one served>
Claims: <the claim>: <its source, or UNVERIFIED>, stated in <files>     (one line for each claim)
Baseline: <the scenario command>. Without the skill: <what the session did>. With it: <what it did>
Checker: <the VERDICT line>. Notes: <each note, and what was done about it>
Not run: <each check that was not run, and why>
```

## Common mistakes

| Mistake | What happens |
| --- | --- |
| Marking the claim `UNVERIFIED` in the SKILL.md and writing it as fact in the README | The README is what a user reads, and it now says the platform does something nobody checked. |
| Taking the user's word for how the platform behaves | The skill is built on a variable or a file that may not exist, and says so nowhere. |
| A new script that reads from `gh` or git what a bundled script already reads | The same rule is now in two places, and the next fix reaches one of them. |
| Writing the SKILL.md first and the scenario never | Nobody knows which of its lines a session needed, or whether one follows them. |
| A report that says the tests pass and leaves out what was not run | The reader takes the skill as checked against the real system when it met a stand-in. |
