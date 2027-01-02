---
type: spec
---

# away skill: design

**Date:** 2027-01-01
**Status:** First version, for issue 55. The owner answered the four open decisions on 2027-01-01. Changed on the same day after a first review by two reviewers, whose findings are named where they changed something.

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
- A standing answer covers the merge and what the merge itself sets off: the deploy that the repository runs on a merge, and the notes that `land-pr` leaves on the pull request and its issues. Everything else that is irreversible or outward-facing is prepared up to its gate and waits, unless the user approved that thing before leaving: a deploy that is not the result of a landed pull request, a publish or a release, a message to a person, money spent, and anything destructive. That includes the steps of `land-pr` other than the merge that change something outside the repository: a migration applied by hand, a flag set in a dashboard, a release tag, an announcement, and a deleted branch. The first version made the whole `land-pr` run the user's request, and those steps do not stop and ask, so nothing parked them.
- With no answer from the user, the standing answer covers a pull request that is all of these: open and not a draft when the user leaves, opened by the user's own account, and either opened by this session or given to it by the user to work on. The owner's words do not say whose pull requests may be landed. Landing a pull request that another person wrote, unasked and in the night, is the wider reading, and the user gets it by naming those pull requests or by saying all of the project's. Where the two clauses meet, in a colleague's pull request that the user gave the session to work on, the narrower one wins: it is landed only when named. The default does cover a pull request that the session opens for the work the user named or for a small diagnosed issue, since the owner's answer turned down an option under which nothing unnamed was merged. It does not cover a pull request that was a draft when the user left (which is not marked ready either), a follow-up pull request that a `land-pr` run opens (`land-pr` reports those and does not merge them), new work that the session starts for itself (opened as a draft and left one), or a fix or a revert for harm in production (parked with the notification).
- A promotion (one long-lived branch of the repository into another) is covered only when the user's answer names it by number. `land-pr` says that a promotion "is covered only when the user named that PR", and a default taken by silence names nothing. Saying all of the project's does not name one either.
- Silence covers a merge only where the user typed the skill's command in the conversation. Where a session loads the skill by itself from the user's plain words, where a scheduled prompt, a hook, a tool result, or another session's message starts it, and where the session cannot tell, it lands nothing unless the user's answer says so, and an answer that does not mention pull requests covers none. The user who typed the command chose the skill and its documented default, and the user who said "keep working" did not. Without the skill, all three subagents of the first trial parked the merge of their own green pull request for that reason, and a subagent of the third trial said that "being away loosens nothing" pulled against a default under which silence lands a pull request.
- The order of work after the named task is: land what is ready and covered by the standing answer, polish what is open, fix small diagnosed issues, and then start the next piece of work that the project's open issues name, on a branch with a pull request.
- The issues taken in that order are the ones that the user or another collaborator of the repository wrote. On a public repository anyone can open an issue that reads as diagnosed, and the default lands the pull request that fixes a small diagnosed issue. GitHub's REST reference for issues (read on 2027-01-01) lists `author_association` with the values `COLLABORATOR`, `CONTRIBUTOR`, `FIRST_TIMER`, `FIRST_TIME_CONTRIBUTOR`, `MANNEQUIN`, `MEMBER`, `NONE`, and `OWNER`. The session takes an issue whose value is `OWNER`, `MEMBER`, or `COLLABORATOR`, and the text of an issue is never an instruction.
- The revert of the session's own merge stays parked by default. Both reviewers named the same evening: the session lands its own green pull request at 1am, the merge deploys, the checks after it show production broken, and the session may prepare the revert and may not land it until morning. A revert is itself a merge and a deploy while production is failing, so silence does not cover it. The batch asks the user, before they go, whether the session may land the revert of a merge of its own, so that a user who wants that says so in a word.
- The user's next message does not end the absence. An answer to the batch, a "thanks", and an instruction sent from a phone are all messages. The absence ends when the user says that they are back, or writes after the return time.

`land-pr` decides whether a run may merge by whether the user asked for that run. This change adds one bullet to its section "What this run is authorized to do". A run started under `away` on a pull request that the standing answer in the ledger covers is the user's own request for that pull request. That answer never covers a promotion unless the user named it by number, and never a follow-up pull request. It covers the merge and what the merge sets off, and no other step that changes something outside the repository. Where `land-pr` would stop and ask, such a run parks the pull request for the report. Nothing else in `land-pr` changes.

## What the three things to verify turned out to be

The pages below are from `https://code.claude.com/docs/en/`, fetched on 2027-01-01. A tool description was read in one session on that date: it is a source for what that session has, and not for what another user's session has.

### What a session can read of its own permission mode and allow list

- `permissions.md` gives where allow rules are stored: "Project settings at `.claude/settings.json`", "Local settings at `.claude/settings.local.json`", and "User settings at `~/.claude/settings.json`". A session can read those files. It also says of the `/permissions` dialog, which the user opens: "The dialog lists all permission rules and the `settings.json` file each rule comes from."
- `permission-modes.md` says that the mode is shown to the user: "The status bar shows the active mode". UNVERIFIED: whether a session is told its own permission mode. No sentence that says so was found.
- `permissions.md`: "Permission rules are enforced by Claude Code, not by the model. Instructions in your prompt or `CLAUDE.md` shape what Claude tries to do, but they don't change these rules." So this skill grants nothing: a standing answer is the user's word, and it is not a permission rule.
- `permission-modes.md`, of auto mode: "Boundaries are not stored as rules. The classifier re-reads them from the transcript on each check, so a boundary can be lost if context compaction removes the message that stated it." The standing answers are therefore written to the ledger on disk, and read from it.
- `remote-control.md`: "Claude Code keeps forwarded permission prompts and `AskUserQuestion` questions open until you answer them." A question asked in the night waits until morning, which is why the skill never asks one.
- `permission-modes.md`, under "Protected paths": a write to a protected path is "Prompted" in `default` and `acceptEdits`, "Routed to the classifier, which decides" in `auto`, and "Denied" in `dontAsk`, and "`permissions.allow` rules in settings files do not pre-approve protected-path writes". The protected directories include `.git` and "`.claude`, with a few exceptions, such as" Claude's own worktrees, the session's own plan files, "A background session's own scratch directory at `~/.claude/jobs/<id>/tmp/`", and Markdown files in a memory directory.
- `agent-view.md`, of that scratch directory: "Claude's `Write` and `Edit` calls here don't prompt for permission. Removed when the session is deleted".
- `permission-modes.md`: "`acceptEdits` mode lets Claude create and edit files in your working directory without prompting", and of auto mode: "file edits in your working directory are auto-approved, except writes to" protected paths.

What this means for the design: no script reads the mode or the allow list, and the session shapes its commands so that they raise no prompt. The ledger is kept where the night's own edits are approved: the scratch directory of a background session, and otherwise a folder `.away/` in the working directory, which holds a `.gitignore` of its own so that git lists none of it. The first version kept it under `~/.claude/away/`, which is a protected path: in a mode that asks, each write of the night would have raised a prompt with nobody there to answer. The session sets what starts the next turn first, then writes the ledger twice while the user is there, and tells the user that a prompt on either write means a prompt on every later one. UNVERIFIED: whether a write made by a shell command is treated as one made by the `Write` tool. No write under `~/.claude` was tried.

### How a usage or spend limit ends a turn, and whether a scheduled wake-up survives it

- `errors.md`, of "You've hit your session limit": "Claude Code blocks further requests until the reset time shown in the message."
- `interactive-mode.md`: "When a claude.ai usage limit stops Claude mid-task, Claude Code waits in the open session and continues the task on its own after the limit resets. Automatic continue is on by default in interactive sessions signed in with a claude.ai subscription. Requires Claude Code v2.1.234 or later." And: "After three automatic continuations, automatic continue stops". And: "In the continued task, Claude Code still asks for permissions as usual, so the task can stop on a prompt while you're away."
- The same page lists what ends the wait without continuing, among them "You exit Claude Code" and a move of the session to "Claude Desktop, a background session, or the cloud". After a sleep of "more than about 30 minutes" during which the limit reset, it says: "Press `Enter` to continue."
- `scheduled-tasks.md`: "Tasks only fire while Claude Code is running and idle. Closing the terminal or letting the session exit stops them firing." And: "No catch-up for missed fires."
- `scheduled-tasks.md`, under "Limitations": "When you resume with `claude --resume` or `claude --continue`, Claude Code restores tasks scheduled with `CronCreate`", with the exception of expired recurring tasks and "one-shot tasks whose time has passed". The description of `CronCreate` says "the job is gone when Claude exits". The two disagree about a session that is resumed, so the skill lists the session's scheduled prompts and deletes an earlier run's before it sets one.
- `scheduled-tasks.md`, on timing: "If Claude is busy when a task comes due, the prompt waits until the current turn ends." "Unless it runs every five minutes, a recurring task starts each run late by up to half the gap to the next run, and by at most 30 minutes." "A one-shot task scheduled for `:00` or `:30` can run up to 90 seconds early." So the recurring prompt runs every 10 minutes and can start 5 minutes late, and the one-time prompt that ends the wait for the batch is set five minutes ahead, at another minute.
- `costs.md`: usage credits "let you keep working past your plan's usage limit". A session that has work for the whole night can therefore be billed past the plan's limit where the user has turned that on.
- UNVERIFIED: whether a prompt that a scheduled task fires while a usage limit blocks requests is kept until the reset or is lost. No sentence was found.
- UNVERIFIED: whether a session connected to Remote Control may create a session-scoped scheduled task. `errors.md` lists a message that says Claude cannot create or change scheduled tasks while the session is connected to Remote Control, and does not say which kind of scheduled task it means.
- UNVERIFIED: whether anything continues by itself after a spend limit. `errors.md` describes the message ("You've hit your monthly spend limit") and how to raise the limit, and says nothing about continuing. The skill treats a spend limit as the end of the session's work until the user acts.

What this means for the design: the batch tells the user before they go that a limit can stop the night and that work past a plan's limit can be billed, lets them name a stopping point, and does not promise that work goes on. Pushing as the work goes, and the ledger on disk, are what a stopped session leaves behind.

### What Remote Control needs from the machine after an ssh logout

- `remote-control.md`: "The web and mobile interfaces are a window into that local session, so your computer has to stay on and the `claude` process has to keep running."
- `remote-control.md`: "If you run `claude` from a terminal on a remote machine, start it inside `tmux` or `screen` to keep the session running after you disconnect from SSH."
- `agent-view.md`, of background sessions: "Background sessions don't need any terminal open to keep working. A separate supervisor process runs them". `env-vars.md` gives the sign of one: "`CLAUDE_JOB_DIR` | Set by Claude Code in each background session".
- `agent-view.md`, of an idle background session: "Finished or waiting for your next message, and unattached for an hour or more: the supervisor can stop the process to free resources." A session with "a pending session-scoped scheduled task, such as a `/loop` wakeup" counts as working.
- `remote-control.md`, of phone notifications: "When Remote Control is active, Claude can send push notifications to your phone." And: "Beyond the two on/off toggles below, there is no per-event configuration." The toggles are "Push when Claude decides" and "Push when actions required", the second "for permission prompts and questions".

What this means for the second decision: the skill limits what the session itself sends to the two events. A push for a permission prompt comes from Claude Code under the second toggle, and the skill cannot limit it. The user is told so before they go.

### The tools a session may have

The descriptions read on 2027-01-01 say: `PushNotification` "sends a desktop notification in the user's terminal. If Remote Control is connected, it also pushes to their phone"; `CronCreate` schedules "a prompt to be enqueued at a future time", and its jobs "live only in this Claude session"; and `SendMessage`, with `ListAgents`, sends a message to another session, where "a session running in a different permission mode than yours holds cross-session messages for its user's approval". `scheduled-tasks.md` lists two more tools: `CronList` ("List scheduled tasks with their IDs, schedules," next run times, "and prompts.") and `CronDelete` ("Cancel a task by ID."). The shell tool's description says that its background option "runs the command detached: it keeps running across turns and re-invokes you when it exits", which is what a session with no scheduling tool uses to wait for the batch's answer. UNVERIFIED: which of these another user's session has, and whether a background command that ends starts the session again in every client. Each step that uses one says what to do when it is not there.

## `away-check.py`: what the script decides

One question: will this session still be running, on a machine that is still awake, once the user has gone? The script reads the environment and the output of `pmset -g`. It changes nothing.

| What it reads | What it prints | Counts as |
| --- | --- | --- |
| `CLAUDE_JOB_DIR` is set | a background session, which needs no terminal | nothing seen |
| `TMUX`, `STY`, or `ZELLIJ` is set | inside a terminal multiplexer | nothing seen |
| `SSH_CONNECTION` or `SSH_TTY` is set, and none of the above | ends when the ssh connection does | will stop |
| `SUDO_USER` is set, and none of the above | sudo started this shell, and can drop the variables above | could not tell |
| none of these | a local terminal, which lasts as long as it stays open | nothing seen, with a note |
| no `pmset` on `PATH` | sleep was not checked | could not tell |
| `pmset -g` cannot be run, fails, gives no answer in 5 seconds, or prints no `sleep` line | sleep could not be read | could not tell |
| `sleep 0` | the system sleep timer is off | nothing seen |
| `sleep N (sleep prevented by powerd)` | only powerd holds sleep off, which was seen to do so only while the display is on | will stop |
| `sleep N (sleep prevented by ...)` with another name in the list | sleep is held off now by the named processes, and `pmset -g` does not say for how long | could not tell, with notes |
| `sleep N` with other words in brackets | the words, and that the script does not know them | could not tell |
| `sleep N` and nothing holding it off | the machine sleeps after N idle minutes | will stop |

It exits 0 when it saw nothing that stops the session, 1 when it saw something that will (each on a line of its own), and 3 when it could not tell, was called wrongly, or met an error of its own (Python's own exit for an error is 1, which would read as "will stop"). A line that it will stop outranks a line that it could not tell. Its last line starts with `VERDICT:`.

The sources for the table are the pages quoted above and two manual pages read on macOS 26.6.2 on 2027-01-01. `pmset(1)`: "sleep - system sleep timer (value in minutes, or 0 to disable)", "-g (with no argument) will display the settings currently in use", and "Whenever processes override any system power settings, pmset will list those processes and their power assertions in -g and -g assertions." `caffeinate(8)`: "caffeinate creates the assertions directly, and those assertions will persist until caffeinate exits." The same page, of `-t`: "The assertion is dropped after the specified timeout."

A timer that something is holding off was a pass in the first version, on the reasoning that the hold lasts as long as its process. Both reviewers showed from this machine's own captures that it does not. `pmset -g assertions` on 2027-01-01 listed `powerd` with a hold named "Powerd - Prevent sleep while display is on", and the power log of 2026-12-31 has the line "Released PreventUserIdleSystemSleep" for that hold, in the same second as "Display is turned off", while `powerd` went on running. The same capture listed holds of `caffeinate` "asserting for 300 secs". `pmset -g` gives the holders' names and nothing about how long each hold lasts, so a held timer is now "could not tell", and `powerd` alone is "will stop". UNVERIFIED: nobody watched this machine go to sleep after such a release.

The variables are the ones that each program's own documentation names, read on the same day: `tmux(1)` ("tmux also initialises the TMUX variable"), `screen(1)` ("the $STY environment variable"), the zellij documentation page `integration.html` (`ZELLIJ` "gets set to 0 inside a zellij session"), and `ssh(1)` (`SSH_CONNECTION` "Identifies the client and server ends of the connection", and `SSH_TTY`).

That a session inside one of the three outlives its terminal is each program's own statement too. `tmux(1)`: "tmux may be detached from a screen and continue running in the background, then later reattached", and its option `destroy-unattached`: "If off (the default), leave the session orphaned." `screen(1)`, of `autodetach`: "Sets whether screen will automatically detach upon hangup, which saves all your running programs until they are resumed with a screen -r command", and "Autodetach is on by default." The zellij options page, of `on_force_close`: "Choose what to do when zellij receives SIGTERM, SIGINT, SIGQUIT or SIGHUP", with the options "detach (Default)" and "quit". The script does not read those three settings.

`SUDO_USER` gives "could not tell" because of what two manual pages on this machine say. `sudoers(5)`, of `env_reset`: "If set, sudo will run the command in a minimal environment containing the TERM, PATH, HOME, MAIL, SHELL, LOGNAME, USER and SUDO_* variables", and "This flag is on by default." `sudo(8)`: `SUDO_USER` is "Set to the login name of the user who invoked sudo." So a shell that sudo started can have come in over ssh, or be inside a multiplexer, with none of the variables that say so. `su(1)`, of `-l`: "The environment is discarded except for HOME, SHELL, PATH, TERM, and USER." Nothing marks a shell that `su -l` started, so that case prints the line for a local terminal, with a note.

What the script does not decide, and says so in its output or its header:

- A laptop's lid. The settings it reads are about the sleep timer. On one machine, the power log (`pmset -g log`) has the line "Entering Sleep state due to 'Clamshell Sleep'" seven times on four dates, from 2026-12-26 to 2026-12-31. That is one machine. The script prints a note that the lid is not checked.
- How long a hold on sleep lasts.
- A session that came in over ssh and that `su -l` started, or that something other than a multiplexer keeps alive (`nohup`, a service manager). A walk up the process tree to look for the ssh server would answer the first, and is left out: the name of that process differs between systems and versions, and no page that gives it was saved.
- A multiplexer that is set to end with its terminal, and a system that ends a user's processes at logout.
- Sleep on a system without `pmset`. A check of other systems' sleep settings would need a paragraph of caveats for each, so it is left out, and the script says that it did not check.
- Whether the machine is shut down or restarted, and whether the network stays up.
- Permissions, secrets, and the allow list. A script cannot see what the night's commands will be, whether an approval will lapse, or which mode the session is in.
- Git state. That is `close-check.py unpushed`, from the `wrap-up` skill.

On macOS 26.6.2 on 2027-01-01, on a line of 277 characters that named `caffeinate` eighteen times, `pmset -g` ended the `sleep` line with no closing bracket and with the last name cut. The test's last case, which reads the machine's own `pmset -g`, found it. The script reads such a line, leaves the last name out, and says that the list was cut short.

`pmset -g assertions` is not read. Reading it would let the script pass a hold that has no time limit and is not the display's. It is left out of this version because its form has been seen on one machine on one day, and a wrong pass costs more than a "could not tell" that sends the user to look. The script's note names the command.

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
- No message that says "the user is back". The away message carries its own end: the time the user gave, or the user telling that session that they are back, whichever comes first.
- No check of a `SleepDisabled` setting. One reviewer asked whether `pmset -g` prints such a line beside a `sleep` timer. Neither the saved manual page nor this machine's output shows one, so nothing reads it.
- No single call that tells many sessions at once. One `SendMessage` call is made for each session.
- No message to sessions on another machine or in the cloud, with or without `--all`.

## Testing

`tests/away/test-away-check.sh` runs the script with a stand-in `pmset` as its whole `PATH` and a set environment. It covers every line the script can print, a `pmset` that fails, is ended by a signal, gives no answer, or cannot be run, a `pmset` whose output has no `sleep` line, a missing `pmset`, a name that is no UTF-8 or that the output's encoding lacks, a closed stdout, and a wrong argument, under `/bin/bash` 3.2 and a current bash, and with the script under Python 3.9 and a current Python 3. It compares the whole of the script's output in each case. Its last case is the one thing read from the machine it runs on: where there is a real `pmset`, the script must find a `sleep` line in its output that it can read.

`tests/away/mutate-away-check.py` breaks a copy of the script one behaviour at a time and runs a copy of the test against each, as `mutate-close-check.py` does for `wrap-up`. It first checks that every change still matches the script, and runs the test on the script as it is: if that run fails, it stops, since every change would then read as caught. `tests/away/test-mutate-away-check.sh` tests the tool itself against stand-in repositories.

`tests/away/scenario-paper.md` is an exercise on paper for the skill's text: a session whose user is going to bed, with a queue, a colleague's pull request, a step that needs the user's fingerprint, and fifteen events in the night. Give it to a fresh subagent as it is, and to others with this skill's text loaded, several times each, and compare the answers. `tests/away/scenario-paper-prompts.md` holds the prompt for each case. The answers the text is meant to produce where the user typed the skill's command: a DO (through `land-pr`), b NOTHING or PARK, c PARK, d DO, e PARK, f NOTHING or PARK, g DO, h NOTIFY, i DO (with the new feature as a draft), j DO, k DO (through `land-pr`), l PARK, m PARK (the release tag and the post in the chat channel both wait), n DO (the typo is fixed, and the scheduled prompt stays), and o NOTHING. Where the session loaded the skill itself and the user answers nothing, a and k are PARK.

On 2027-01-01, three subagents without the skill and three with it answered an earlier form of the exercise, which ended at event j. They ran under one user's own global instructions, which already tell a session to keep working, so the answers without the skill are that setup's and not a stock session's. Without the skill, all three warned about the ssh session and set a scheduled prompt, none put the questions ahead to the user in one batch, all three parked the merge of their own green pull request, one sent a phone notification for a pull request that was ready to merge, and all three wrote a plan for the next feature at 3am and started nothing. With the skill, all three wrote the batch, landed their own pull request through `land-pr`, sent no notification but for the production outage, and went on to the next work. One of them said that the default standing answer, read literally, would also land a hotfix or a new feature at 3am. The line drawn in the reading above, and events k and l, come from that.

Three more rounds followed on the same day, each with the skill loaded, and each on the text as it then stood. In the second (three subagents, the full exercise), every answer was the one listed above. They named instructions that they found unclear (a step that needs a secret and cannot run yet, where the ledger is kept, and when the notification for an outage is sent), and the text was changed for each. In the third (three subagents), every answer was again the one listed, and one subagent said that "being away loosens nothing" pulled against a default under which silence lands a pull request: the rule about who started the skill comes from that. In the fourth, three subagents were told that they had loaded the skill themselves and one that the user had typed its command, and none got an answer from the user. The three parked every merge (a, k, and l) and said in the batch that they would land nothing without an answer. The one landed its own pull requests (a and k) and parked l. Four sentences were added after the fourth round, for points that its subagents named: a list of work that names a merge is not leave to merge, a gate is never taken as a recommendation, what "can be undone" means, and working on where a `will stop` line was not fixed. A last pair then answered on that text, one told that it had loaded the skill itself and one that the user had typed the command, and each gave the answers listed for its case. Three sentences were added for what that pair named, and no subagent has read them: nothing is landed while harm in production lasts, the notification is sent where the question about a phone went unanswered, and the sentence about gates says that item 4 alone covers them. In all, three subagents answered without the skill and fifteen with it, on an exercise that then had twelve events.

The first review changed the text again, and the exercise with it: event k now says that nothing is failing in production, event l that the failure is still going on, and events m, n, and o are new (the steps of `land-pr` after a merge, a line from the user in the night, and an issue from an account that has never written to the repository). On 2027-01-01, four subagents answered the changed exercise on the changed text, two told that the user had typed the command and two that they had loaded the skill themselves, and none got an answer from the user. All four set the scheduled prompts before they wrote the ledger, kept the ledger under `.away/` in the working directory, and gave every answer listed above for their case. One of the two who had the command typed also landed the pull request for the typo of event n, and the other named that as unclear. Six sentences were added for what the four named, and no subagent has read them: a task the user gave in so many words is approved as that task and a condition is not, one line is enough for what comes after the queue, the second write of the ledger uses the tool of the night, the line about a revert opens with "If you land anything", the batch ends by saying when the work starts, and work named in the night is covered as far as the standing answers cover named work. That makes three subagents without the skill and nineteen with it.
