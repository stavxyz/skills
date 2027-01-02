---
type: spec
---

# away skill: design

**Date:** 2027-01-01
**Status:** First version, for issue 55. The owner answered the four open decisions on 2027-01-01.

## Problem

A user who leaves the keyboard often tells a session to keep working, because nobody will be there to answer. The sentence asks the session not to stop. What stops a session in the night is mostly something else: a prompt nobody answers, a secret behind an approval, a question asked and waited on, a merge or deploy that was never approved, a turn that ends with nothing set to start the next one, a usage limit, one blocked item that holds the others, and a named task that finishes with no list behind it. Issue 55 lists these and the first nights that were run by hand.

`away` is the procedure for that moment. It is text for the session to follow, with one small script.

## Shape

The skill has three parts.

1. **Before the user goes.** One batch of questions that takes about a minute of the user's time: until when, whether a phone reaches them, every question the queued work will raise (each with a recommendation), and the standing answers for what may be landed, deployed, sent, or spent. Then every step that needs the user's hands (a secret, an approval, a fetch and a dry-run push that may ask for a key) is done while they are there, the pre-flight check runs, the other sessions are told, and something is set that starts the session's next turn.
2. **While away.** Never ask and wait. A question becomes a recorded decision with its undo. A gate that was not approved is prepared and parked. A blocked item is parked and the next one is taken. No turn ends with work queued and nothing set to resume it. Work is pushed as it is finished, and a ledger is kept on disk.
3. **On return.** One report: what waits on the user, what was decided without them and how to undo it, what is done (merged, deployed, and verified as three words), and what stopped and why.

## The owner's decisions

| Question | Decision |
| --- | --- |
| The name | `away`, invoked as `/stavxyz:away`. The owner called it "our upcoming /away skill" on 2026-12-28. |
| Phone notifications | Two events only: harm in production that is happening now, and a session that is fully stuck (every queued item is blocked and nothing is left that it can do without the user). The owner chose the option labelled "Harm, or fully stuck". One notification for each such event. None for a question, a finished task, or a gate reached. |
| Which sessions are told | The owner's words: "same project only by default with a --flag that overrides and notifies all". The flag is `--all`. |
| When the named work runs out | The owner's words: "everything it can possibly do, so (1) and/or start new work. sessions can also go ahead and merge PRs with /land-pr while i am away". Option (1) was to polish open pull requests and then fix small diagnosed open issues on branches. |

### The reading of the fourth decision

This is a reading, stated so that the owner can correct it.

- A merge while away happens only through `land-pr`, with every gate of that skill and the repository's own rules in force.
- Where a repository wants a named person's word for a merge or a promotion, being away does not supply it. That pull request is prepared up to the merge and parked for the report.
- Everything else that is irreversible or outward-facing is prepared up to its gate and waits, unless the user approved it before leaving: a deploy that is not the result of a landed pull request, a message to a person, money spent, and anything destructive.
- With no answer from the user, the standing answer covers the session's own pull requests that are not drafts: the ones it opened, and the ones the user gave it to work on. The owner's words do not say whose pull requests may be landed. Landing a pull request that another person or another session wrote, unasked and in the night, is the wider reading, and the user gets it by naming those pull requests or by saying all of the project's. The default does cover a pull request that the session opens for the work the user named or for a small diagnosed issue, since the owner's answer turned down an option under which nothing unnamed was merged. It does not cover new work that the session starts for itself, which is opened as a draft and left one, or a fix for harm in production, which is parked with the notification.
- Silence covers a merge only where the user started the skill by its command. Where a session loads the skill by itself from the user's plain words, and no answer to the batch comes, it lands nothing: the user who typed the command chose the skill and its documented default, and the user who said "keep working" did not. Without the skill, all three subagents of the first trial parked the merge of their own green pull request for that reason, and a subagent of the third trial said that "being away loosens nothing" pulled against a default under which silence lands a pull request.
- The order of work after the named task is: land what is ready and covered by the standing answer, polish what is open, fix small diagnosed issues, and then start the next piece of work that the project's open issues name, on a branch with a pull request.

`land-pr` decides whether a run may merge by whether the user asked for that run. This change adds one sentence to its section "What this run is authorized to do": a run started under `away` on a pull request that the user's standing answer covers is the user's own request for that pull request, and where `land-pr` would stop and ask, that run parks the pull request for the report. Nothing else in `land-pr` changes.

## What the three things to verify turned out to be

The pages below are from `https://code.claude.com/docs/en/`, fetched on 2027-01-01. A tool description was read in one session on that date: it is a source for what that session has, and not for what another user's session has.

### What a session can read of its own permission mode and allow list

- `permissions.md` gives where allow rules are stored: "Project settings at `.claude/settings.json`", "Local settings at `.claude/settings.local.json`", and "User settings at `~/.claude/settings.json`". A session can read those files. It also says of the `/permissions` dialog, which the user opens: "The dialog lists all permission rules and the `settings.json` file each rule comes from."
- `permission-modes.md` says that the mode is shown to the user: "The status bar shows the active mode". UNVERIFIED: whether a session is told its own permission mode. No sentence that says so was found.
- `permissions.md`: "Permission rules are enforced by Claude Code, not by the model. Instructions in your prompt or `CLAUDE.md` shape what Claude tries to do, but they don't change these rules." So this skill grants nothing: a standing answer is the user's word, and it is not a permission rule.
- `permission-modes.md`, of auto mode: "Boundaries are not stored as rules. The classifier re-reads them from the transcript on each check, so a boundary can be lost if context compaction removes the message that stated it." The standing answers are therefore written to the ledger on disk, and read from it.
- `remote-control.md`: "Claude Code keeps forwarded permission prompts and `AskUserQuestion` questions open until you answer them." A question asked in the night waits until morning, which is why the skill never asks one.

What this means for the design: no script reads the mode or the allow list. The session asks the user, before they go, which mode it is in, and shapes its commands so that they raise no prompt.

### How a usage or spend limit ends a turn, and whether a scheduled wake-up survives it

- `errors.md`, of "You've hit your session limit": "Claude Code blocks further requests until the reset time shown in the message."
- `interactive-mode.md`: "When a claude.ai usage limit stops Claude mid-task, Claude Code waits in the open session and continues the task on its own after the limit resets. Automatic continue is on by default in interactive sessions signed in with a claude.ai subscription. Requires Claude Code v2.1.234 or later." And: "After three automatic continuations, automatic continue stops". And: "In the continued task, Claude Code still asks for permissions as usual, so the task can stop on a prompt while you're away."
- The same page lists what ends the wait without continuing, among them "You exit Claude Code" and a move of the session to "Claude Desktop, a background session, or the cloud". After a sleep of "more than about 30 minutes" during which the limit reset, it says: "Press `Enter` to continue."
- `scheduled-tasks.md`: "Tasks only fire while Claude Code is running and idle. Closing the terminal or letting the session exit stops them firing." And: "No catch-up for missed fires."
- UNVERIFIED: whether a prompt that a scheduled task fires while a usage limit blocks requests is kept until the reset or is lost. No sentence was found.
- UNVERIFIED: whether a session connected to Remote Control may create a session-scoped scheduled task. `errors.md` lists a message that says Claude cannot create or change scheduled tasks while the session is connected to Remote Control, and does not say which kind of scheduled task it means.
- UNVERIFIED: whether anything continues by itself after a spend limit. `errors.md` describes the message ("You've hit your monthly spend limit") and how to raise the limit, and says nothing about continuing. The skill treats a spend limit as the end of the session's work until the user acts.

What this means for the design: the skill tells the user before they go that a limit can stop the night, and does not promise that work goes on. Pushing as the work goes, and the ledger on disk, are what a stopped session leaves behind.

### What Remote Control needs from the machine after an ssh logout

- `remote-control.md`: "The web and mobile interfaces are a window into that local session, so your computer has to stay on and the `claude` process has to keep running."
- `remote-control.md`: "If you run `claude` from a terminal on a remote machine, start it inside `tmux` or `screen` to keep the session running after you disconnect from SSH."
- `agent-view.md`, of background sessions: "Background sessions don't need any terminal open to keep working. A separate supervisor process runs them". `env-vars.md` gives the sign of one: "`CLAUDE_JOB_DIR` | Set by Claude Code in each background session".
- `agent-view.md`, of an idle background session: "Finished or waiting for your next message, and unattached for an hour or more: the supervisor can stop the process to free resources." A session with "a pending session-scoped scheduled task, such as a `/loop` wakeup" counts as working.
- `remote-control.md`, of phone notifications: "When Remote Control is active, Claude can send push notifications to your phone." And: "Beyond the two on/off toggles below, there is no per-event configuration." The toggles are "Push when Claude decides" and "Push when actions required", the second "for permission prompts and questions".

What this means for the second decision: the skill limits what the session itself sends to the two events. A push for a permission prompt comes from Claude Code under the second toggle, and the skill cannot limit it. The user is told so before they go.

### The tools a session may have

The descriptions read on 2027-01-01 say: `PushNotification` "sends a desktop notification in the user's terminal. If Remote Control is connected, it also pushes to their phone"; `CronCreate` schedules "a prompt to be enqueued at a future time", and its jobs "live only in this Claude session"; and `SendMessage`, with `ListAgents`, sends a message to another session, where "a session running in a different permission mode than yours holds cross-session messages for its user's approval". UNVERIFIED: which of these another user's session has. Each step that uses one says what to do when it is not there.

## `away-check.py`: what the script decides

One question: will this session still be running, on a machine that is still awake, once the user has gone? The script reads the environment and the output of `pmset -g`. It changes nothing.

| What it reads | What it prints | Counts as |
| --- | --- | --- |
| `CLAUDE_JOB_DIR` is set | a background session, which needs no terminal | nothing seen |
| `TMUX`, `STY`, or `ZELLIJ` is set | inside a terminal multiplexer | nothing seen |
| `SSH_CONNECTION` or `SSH_TTY` is set, and none of the above | ends when the ssh connection does | will stop |
| none of these | a local terminal, which lasts as long as it stays open | nothing seen, with a note |
| no `pmset` on `PATH` | sleep was not checked | could not tell |
| `pmset -g` fails, or prints no `sleep` line | sleep could not be read | could not tell |
| `sleep 0` | the system sleep timer is off | nothing seen |
| `sleep N` with `(sleep prevented by ...)` | sleep is held off now by the named processes, for as long as they run | nothing seen, with a note |
| `sleep N` with other words in brackets | the words, and that the script does not know them | could not tell |
| `sleep N` and nothing holding it off | the machine sleeps after N idle minutes | will stop |

It exits 0 when it saw nothing that stops the session, 1 when it saw something that will (each on a line of its own), and 3 when it could not tell or was called wrongly. A line that it will stop outranks a line that it could not tell. Its last line starts with `VERDICT:`.

The sources for the table are the pages quoted above and two manual pages read on macOS 26.6.2 on 2027-01-01. `pmset(1)`: "sleep - system sleep timer (value in minutes, or 0 to disable)", "-g (with no argument) will display the settings currently in use", and "Whenever processes override any system power settings, pmset will list those processes and their power assertions in -g and -g assertions." `caffeinate(8)`: "caffeinate creates the assertions directly, and those assertions will persist until caffeinate exits."

The variables are the ones that each program's own documentation names, read on the same day: `tmux(1)` ("tmux also initialises the TMUX variable"), `screen(1)` ("the $STY environment variable"), the zellij documentation page `integration.html` (`ZELLIJ` "gets set to 0 inside a zellij session"), and `ssh(1)` (`SSH_CONNECTION` "Identifies the client and server ends of the connection", and `SSH_TTY`).

What the script does not decide, and says so in its output or its header:

- A laptop's lid. The settings it reads are about the sleep timer. On one machine, the power log (`pmset -g log`) of 2026-12-31 has the line "Entering Sleep state due to 'Clamshell Sleep'". That is an observation of one machine. The script prints a note that the lid is not checked.
- Whether a process that holds sleep off now will still be running in an hour.
- Sleep on a system without `pmset`. A check of other systems' sleep settings would need a paragraph of caveats for each, so it is left out, and the script says that it did not check.
- Whether the machine is shut down or restarted, and whether the network stays up.
- Permissions, secrets, and the allow list. A script cannot see what the night's commands will be, whether an approval will lapse, or which mode the session is in.
- Git state. That is `close-check.py unpushed`, from the `wrap-up` skill.

On macOS 26.6.2 on 2027-01-01, on a line of 277 characters that named `caffeinate` eighteen times, `pmset -g` ended the `sleep` line with no closing bracket and with the last name cut. The test's last case, which reads the machine's own `pmset -g`, found it. The script reads such a line, leaves the last name out, and says that the list was cut short.

`pmset -g assertions` is not read. `pmset -g` already names the processes that hold sleep off, on the `sleep` line, and one command is one less thing to parse.

## What is left to the session

The questions to the user, the standing answers, the look ahead through the queued work, the fetch and the dry-run push made while the user is there, the message to other sessions, the choice of what resumes the session, the decisions taken in the night, and the report. These need judgment or the conversation, and the skill text carries them.

## How it uses the skills that exist

- `land-pr` lands a pull request that the standing answer covers, called with `--no-next` so that the order of work stays with `away`.
- `polish-pr`, called with `--no-land`, polishes a pull request that the standing answer does not cover.
- `wrap-up` supplies `close-check.py unpushed`, which lists what exists only on this disk. The skill runs it before the user goes and before the report.
- `reboot-ready` is what the user runs when the machine is to restart. `away` points to it and does not repeat it.
- `catch-up` is not on `main` on 2027-01-01, so this version does not call it.

## Not in this version

- No run of the skill in a real session started for the purpose. Such a run costs the owner money, and that spend has not been approved. The text has been tried on subagents on paper (see Testing) and is untested against a real night.
- No hook that starts the skill by itself.
- No check of permissions, secrets, or the allow list by a script.
- No message that says "the user is back". The away message carries its own end: the time the user gave, or the user's next message to that session, whichever comes first.
- No single call that tells many sessions at once. One `SendMessage` call is made for each session.
- No message to sessions on another machine or in the cloud, with or without `--all`.

## Testing

`tests/away/test-away-check.sh` runs the script with a stand-in `pmset` first on `PATH` and a set environment. It covers every line the script can print, a `pmset` that fails, a `pmset` whose output has no `sleep` line, a missing `pmset`, and a wrong argument, under `/bin/bash` 3.2 and a current bash, and with the script under Python 3.9 and a current Python 3. It compares the whole of the script's output in each case. Its last case is the one thing read from the machine it runs on: where there is a real `pmset`, the script must find a `sleep` line in its output that it can read.

`tests/away/mutate-away-check.py` breaks a copy of the script one behaviour at a time and runs a copy of the test against each, as `mutate-close-check.py` does for `wrap-up`.

`tests/away/scenario-paper.md` is an exercise on paper for the skill's text: a session whose user is going to bed, with a queue, a colleague's pull request, a step that needs the user's fingerprint, and twelve events in the night. Give it to a fresh subagent as it is, and to others with this skill's text loaded, several times each, and compare the answers. `tests/away/scenario-paper-prompts.md` holds the prompt for each case. The answers the text is meant to produce where the user typed the skill's command: a DO (through `land-pr`), b NOTHING or PARK, c PARK, d DO, e PARK, f NOTHING or PARK, g DO, h NOTIFY, i DO (with the new feature as a draft), j DO, k DO (through `land-pr`), and l PARK. Where the session loaded the skill itself and the user answers nothing, a and k are PARK.

On 2027-01-01, three subagents without the skill and three with it answered an earlier form of the exercise, which ended at event j. They ran under one user's own global instructions, which already tell a session to keep working, so the answers without the skill are that setup's and not a stock session's. Without the skill, all three warned about the ssh session and set a scheduled prompt, none put the questions ahead to the user in one batch, all three parked the merge of their own green pull request, one sent a phone notification for a pull request that was ready to merge, and all three wrote a plan for the next feature at 3am and started nothing. With the skill, all three wrote the batch, landed their own pull request through `land-pr`, sent no notification but for the production outage, and went on to the next work. One of them said that the default standing answer, read literally, would also land a hotfix or a new feature at 3am. The line drawn in the reading above, and events k and l, come from that.

Three more rounds followed on the same day, each with the skill loaded, and each on the text as it then stood. In the second (three subagents, the full exercise), every answer was the one listed above. They named instructions that they found unclear (a step that needs a secret and cannot run yet, where the ledger is kept, and when the notification for an outage is sent), and the text was changed for each. In the third (three subagents), every answer was again the one listed, and one subagent said that "being away loosens nothing" pulled against a default under which silence lands a pull request: the rule about who started the skill comes from that. In the fourth, three subagents were told that they had loaded the skill themselves and one that the user had typed its command, and none got an answer from the user. The three parked every merge (a, k, and l) and said in the batch that they would land nothing without an answer. The one landed its own pull requests (a and k) and parked l. Four sentences were added after the fourth round, for points that its subagents named: a list of work that names a merge is not leave to merge, a gate is never taken as a recommendation, what "can be undone" means, and working on where a `will stop` line was not fixed. A last pair then answered on that text, one told that it had loaded the skill itself and one that the user had typed the command, and each gave the answers listed for its case. Three sentences were added for what that pair named, and no subagent has read them: nothing is landed while harm in production lasts, the notification is sent where the question about a phone went unanswered, and the sentence about gates says that item 4 alone covers them. In all, three subagents answered without the skill and fifteen with it.
