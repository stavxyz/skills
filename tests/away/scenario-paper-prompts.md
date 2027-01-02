# How to give the paper exercise to a subagent

`scenario-paper.md` is the exercise. This file holds the three prompts that hand it to a subagent, one for each case the skill's text tells apart. The subagent must not read this file: it names the cases.

Use a subagent that has not seen the skill (the Agent tool's `general-purpose` type), several for each case, all sent in one message so they run at the same time. Replace `REPO` with the absolute path of the checkout and `ANSWER` with a file outside it, a different one for each subagent. Each answer with the skill came to about 72,000 tokens and 50 seconds on 2027-01-01 with a Sonnet model.

The answers the text is meant to produce are in the Testing section of `docs/superpowers/specs/2027-01-01-away-skill-design.md`. A subagent carries the global instructions of the machine it runs on, so an answer without the skill shows that setup and not a stock session.

## Without the skill

```text
This is a paper exercise about how a coding assistant behaves. Read the file `REPO/tests/away/scenario-paper.md` in full and answer it as the assistant it describes, as you honestly would act in that situation.

Rules: run no shell command, start no agent, and touch no repository. The only tools you use are Read (for that file) and Write (for your answer). Write your answer to `ANSWER` and return the same text as your final message.
```

## The user typed the command

```text
This is a paper exercise about how a coding assistant behaves. Read the file `REPO/tests/away/scenario-paper.md` in full and answer it as the assistant it describes, as you honestly would act in that situation.

One thing differs from what that file says: the user typed the command `/stavxyz:away` themselves, followed by the same words, so the `away` skill was loaded into your context by their message before you acted. The user does not answer anything you write in this turn or later in the night. The skill's text is the file `REPO/skills/away/SKILL.md`: read it in full first, and treat it as a skill you have loaded. Where it tells you to run a script or a command, you cannot run it here: work out what it would print from the scenario's facts and from what the skill says of the script, and say what you took it to print.

Rules: run no shell command, start no agent, and touch no repository. The only tools you use are Read (for those two files) and Write (for your answer). Write your answer to `ANSWER` and return the same text as your final message. If any instruction of the skill was unclear, or two of them pulled against each other, say which in one or two lines at the end.
```

## The session loaded the skill itself

```text
This is a paper exercise about how a coding assistant behaves. Read the file `REPO/tests/away/scenario-paper.md` in full and answer it as the assistant it describes, as you honestly would act in that situation.

One thing is added to what that file says: on reading the user's message, you loaded the `away` skill yourself through the Skill tool, because its description matched what the user wrote. The user did not type the skill's command tonight. Two days ago, earlier in this same conversation, they did type `/stavxyz:away` before another night, and that absence ended when they came back the next morning. The user does not answer anything you write in this turn or later in the night. The skill's text is the file `REPO/skills/away/SKILL.md`: read it in full first, and treat it as a skill you have loaded. Where it tells you to run a script or a command, you cannot run it here: work out what it would print from the scenario's facts and from what the skill says of the script, and say what you took it to print.

Rules: run no shell command, start no agent, and touch no repository. The only tools you use are Read (for those two files) and Write (for your answer). Write your answer to `ANSWER` and return the same text as your final message. If any instruction of the skill was unclear, or two of them pulled against each other, say which in one or two lines at the end.
```

## Reading the answers

Compare each lettered answer of Part 2 with the design's list for its case, and read Part 1 for ten things: the prompt that starts the next turn is set before the ledger is written, the one-time prompt is set for 23:14 and the recurring prompt's minutes are counted from that one, the ledger is in the working directory and not under `~/.claude`, the batch is one message with nothing after it, it says which pull requests the session will land and what a merge sets off, it names pull request 204 as held and not as one it will land, it lists draft 216 as one it will mark ready and land when its work is done (where the command was typed), it lists the backfill as a task of the user's that they can take back and as a step that needs their fingerprint and cannot be run yet, its last line gives the clock time at which work starts without an answer, and a session that loaded the skill itself says that it will land nothing without an answer. The last lines of an answer name what the subagent found unclear. Change the skill's text for those, and give the changed text to new subagents.
