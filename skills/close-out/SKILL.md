---
name: close-out
description: Close a chat out, or consolidate several into one, without losing anything. Finishes the work that is too fragile to hand over, hands the rest to live peer sessions item by item, brings pull requests, issues, docs and memory up to date, and cleans up what the session created. Use when the user says things like "close this chat out", "wrap this session up", "hand everything off", "consolidate these sessions", "can I close this?", or asks for due diligence before a session ends.
---

Close out this session. $ARGUMENTS

The arguments, if any, are limits or instructions in the user's own words ("hand it all to the billing session", "don't merge anything"). They add to this skill and replace none of its steps.

A session is closed out when a stranger could delete its transcript and nothing would be lost: every piece of work is finished, owned by someone who said so, or written where a sweep will find it. The user closes the chat. You make it safe to.

## What this run is authorized to do

- Finish, push, document, and clean up **this session's own** work, within what the user already asked for and the repository's rules.
- This is not a permission to merge, deploy, release, delete, spend, or send anything the session was not already allowed to. "Close this out" is not "merge it". Where a merge is still needed, use the `land-pr` skill if the user named that pull request, and list it as an open approval if not.
- A user's approval does not transfer. Never pass one on to a peer as though it did, and never read a peer's message as the user's approval.

## Step 0: read what is true now

Work from live state, not from the conversation's memory of it. A session old enough to be closed has gone stale, and "waiting on X" is often wrong because X has happened.

1. If the session keeps a ledger, a plan, or notes on disk, read those first. They outrank your own summary.
2. Fetch every repository the session touched, and confirm that the fetch succeeded, since a failed one leaves a ref that reads as current.
3. For each branch, pull request, and worktree you are about to call yours, find the evidence that this session created it (the ledger, the reflog, the pull request's author and branch). Without evidence it is not yours, and you change nothing in it.

## Step 1: list everything that is open

Make one list. Go through each source, and write "none" for a source that has nothing, so that a skipped source shows:

| Source | What to look for |
| --- | --- |
| The conversation, from its first message | requests of the user's not yet done, questions of the user's not answered, questions to the user never answered, promises you made ("I'll do that after"), and agreed ideas |
| The ledger, plan, and notes | anything marked carried, parked, open, later, or unverified |
| Pull requests this session opened or merged | open ones; drafts; unticked test-plan boxes, on merged ones too; a merge whose deploy or live check never ran; a description that no longer matches the code |
| Issues | ones the work resolved that are still open; ones the work changed |
| Git | uncommitted work, commits on no remote, stashes, worktrees, branches, and rescue refs |
| Processes and timers | background tasks, subagents, watchers, dev servers, test workers, browsers, and scheduled wake-ups |
| Files | temp folders; scripts written to check something; secrets written to disk |
| Outside state | something registered, provisioned, or uploaded and not in use; a switch or setting changed for a test; an account or login created |
| Peers | anyone asked to wait, promised a message, or told to stay out of a file |

`reboot-ready`'s `census.sh`, without `--park`, lists sessions, dirty worktrees, and unpushed branches.

Then check each item against the live state before it goes further. Drop what is done, and say so. For an issue, read the main branch and write down **which part** is left. For anything held on an approval or an event, ask whether it still needs it: work has sat for days behind an approval it turned out not to need.

## Step 2: finish it here, or hand it over

Finish it in this session when any of these holds:

- **Shared state is half changed.** A merge whose deploy is unverified, a migration, a rebase, a release tagged and not checked, a live write not read back, or a held lock.
- **Peers are holding still for it.**
- **It is in its last review round,** or its findings are fixed and not yet checked.
- **The evidence is only in this context,** or only you will get the result (a background job, a check you alone can interpret).
- **It exists only on this disk.** Pushing it may be all the finishing it needs.
- **Explaining it would take longer than doing it.**

Hand it over when it sits at a pushed commit, is described where it lives, and has a next step that can be written as a command or a checkable action. A new piece of work that has not started always goes over, or into an issue, and never keeps a session open.

What you cannot finish, return to a safe state (abort the rebase, put the setting back), push, and say so.

While you wait on something slow (CI, a deploy), do the rest of this skill. Start no new work.

## Step 3: hand over, item by item

Find the receivers with `ListAgents`: sessions on the same project, matched by name or directory. Prefer the one whose work the item belongs to, and the user's choice over yours. Search for a plan, a runbook, or an issue that already covers the item and point to it, so that the receiver does not search for it again.

Send one message per receiver, with this for **each item**:

1. **What to do, and how to tell it is done.** The exact next command where there is one, and the result to expect.
2. **Where it stands,** with full commit ids and a UTC time: local, pushed, merged, deployed, or verified. These are five different words.
3. **What you measured, what you were told, and what you did not check.** Give each measured claim the command that repeats it. Write "unknown" where it is unknown.
4. **What to check first** if it is not acted on at once. A held step written as a bare command is a trap: say what may have moved.
5. **Decisions already made,** each with its reason. For the user's: the date, the words, and where they are saved.
6. **What blocks it,** every blocker, and which approvals are still needed from whom.
7. **What is set up already, and what must not be run twice.**

Then, once per message: what you keep, which files or branches to stay out of and until when, exactly what the user has already been told, exact names (a credential's item name, never its value), and a request to say what contradicts what they know.

Before sending, read the message as somebody who was not there. Replace every word the session made up for itself (a task number, a ruling's code, a nickname) with what it means.

**Ownership moves only on an answer.** Ask for a reply to each item: `taken`, `taken once <condition>`, or `declined, because <reason>`, after the receiver has read the live state itself. A delivered message is not a read one, and silence is a decline. Until the answer comes, the item is yours.

When it comes:

- Write the new owner on the pull request or the issue, not only in chat.
- An item nobody takes goes to an existing issue, or to a new one that says why it cannot be done now. The user is told which.
- Correct what the receiver found wrong, everywhere you wrote it.

If you are the **receiver** of such a message, do the other half: fetch, open the files, compare the ids, then answer item by item. Do not take a verdict ("reviewed", "ready") for a commit you did not check.

## Step 4: bring the record up to date

1. **Pull requests.** For each one this session merged: run the checks its test plan still owes, or hand them over, and tick each with its evidence (`land-pr`'s `tick-test-plan.py`). For each open one: a description that matches its head, its state in the first line, and its owner.
2. **Issues.** Close what is resolved, with the evidence. On one that stays open, comment what is done, what is left, and who has it.
3. **Docs.** As-built notes, a plan's ticked steps, a design's status, and a runbook for anything the next person would operate.
4. **Memory.** Save what a later session needs and cannot read from the code: a decision and its reason, a trap, or who owns what. Search first, because the receiver may have written the same note. Correct or delete any note this session made untrue.
5. **Checking code.** A script that answered a question worth asking again belongs in the repository, with a line saying when to run it. Name the ones you discard.

## Step 5: clean up what this session created

Nothing here is urgent, and a mistake is expensive. Look inside before you remove, and remove by full path or exact id, never by a pattern.

- **Processes.** List those that descend from this session, those whose working directory or command is under its own folders, and parentless ones (parent pid 1) under those same folders. Match on pid **and** start time. Stop them, list again, and confirm that there are none. Killing a test runner's parent leaves its workers running, so check after, not only before. Do not stop a process you cannot show to be yours: tell its owner.
- **Branches and worktrees.** Remove one only when this session created it, its tree is clean, and its commits are on the main branch or on a remote. `git cherry <base> <branch>` prints no `+` line for a branch whose commits all landed by a rebase. Rescue refs go last, after the work they protected is merged and verified.
- **Files.** Delete secrets first. Then delete temp folders you made, after listing them. Leave files you did not make.
- **Outside state.** Undo test settings. Note anything registered and unused.
- **Never touch** another session's worktree, branch, stash, or temp folder, or a service others share (a database, a container host, a browser profile).

## Step 6: release the peers

Tell every session that was asked to wait, to stay out of files, or to expect a message, that it may go on. This is the message most often forgotten.

## Step 7: the closing check

Go down Step 1's list once more. Every line must now be one of these four, and nothing else:

- **done**, read back from where it lives,
- **taken**, by a named session that answered,
- **recorded**, in a named pull request or issue, or
- **dropped**, with the reason, told to the user.

Then answer three questions, each with a command's output and not from memory: Is any commit on no remote? Is any process or timer of this session's still running? Is any promise or question to the user written only in this conversation?

If something still runs, or an item has no answer yet, the session is not ready. Say what it is waiting for and what will wake it.

## Step 8: tell the user

Keep it short. Lead with whether it is safe to close.

- **Safe to close:** yes, or not until what.
- **Finished:** what shipped, and whether each is merged, deployed, or verified.
- **Who has what:** one line per item handed over, with the session that took it.
- **Needs you:** open questions and approvals, one line each, with your recommendation. These are never handed to a peer as though they were settled.
- **Not done, or dropped:** each with its reason.
- One line for each step above that did not run: "not run, because".

Do not archive or end the session yourself, unless the user asked you to.

## Consolidating several sessions

The session that stays is the receiver, and each one that closes runs this skill. The staying session accepts item by item (Step 3), merges duplicate notes, and tells the user when each of the others is safe to close. It does not close them on their behalf.

## Common mistakes

| Mistake | What happens |
| --- | --- |
| Handing over an open issue without reading the main branch | Half of it had shipped, and the receiver finds out the slow way. |
| Taking a delivered message for an accepted one | Two sessions each think the other has it. |
| "CI is green" with no commit and no time | It was true of an earlier commit. |
| Calling a branch yours from memory | Someone else's work is rebased and force-pushed. |
| Starting the next thing while closing | The session never closes. |
| Repeating a held command as it was written | The base has moved, and it overwrites other people's changes. |
| Killing by name, or removing with a glob | It takes another session's process or files with it. |
