---
name: wrap-up
description: Wrap a chat up so that it is safe to close, or consolidate several chats into one, without losing anything. Finishes the work that is too fragile to hand over, hands the rest to live peer sessions item by item, brings pull requests, issues, docs and memory up to date, and cleans up what the session created. Use when the user says things like "wrap this up", "wrap this session up", "close this chat out", "hand everything off", "consolidate these sessions", "can I close this?", or asks for due diligence before a session ends.
---

Wrap up this session. $ARGUMENTS

The arguments, if any, are limits or instructions in the user's own words ("hand it all to the billing session", "don't merge anything"). They add to this skill and replace none of its steps.

A session is wrapped up when a stranger could delete its transcript and nothing would be lost: every piece of work is finished, owned by someone who said so, or written in a pull request or an issue, where a later search of the repository will find it. The user closes the chat. You make it safe to.

## What this run is authorized to do

- Finish, push, document, and clean up **this session's own** work, within what the user already asked for and the repository's rules.
- This is not a permission to merge, deploy, release, delete, spend, or send anything the session was not already allowed to. "Wrap this up" is not "merge it". The one exception is Step 5, which removes what this session itself created (its own processes, merged branches, worktrees, and temp files), on the evidence that step asks for. Where a merge is still needed, use the `land-pr` skill if the user asked, in this conversation, for that pull request to be merged, with `--no-next`, which ends that run once the peers are told and starts no next piece of work, and list the merge as an open approval if the user did not.
- A user's approval does not transfer. Never pass one on to a peer as though it did, and never read a peer's message as the user's approval.

## Precondition: run this from the main conversation

This skill reads the whole conversation, asks peers and waits for their answers, and ends with a report the user acts on. A worker fork (the sign is a `<fork-boilerplate>` block in your context saying "Do NOT spawn subagents with the Agent tool"; `/subtask` starts one) is told to report once and stop, and a subagent has neither the conversation nor `ListAgents`. A subagent's sign is that there is no such block and the conversation it can see begins with a brief from another agent, not with the user. In either, stop before Step 0 and say that `/stavxyz:wrap-up` (`/wrap-up` under a symlink install) has to be run from the main conversation of the session being closed.

## The check script

`close-check.py` sits beside this file (`$CLAUDE_PLUGIN_ROOT/skills/wrap-up/close-check.py` under the plugin install). It answers the questions below that a command can answer, and each subcommand ends with a `VERDICT:` line. It deletes, pushes, and fetches nothing. Where a step names one of its subcommands, run it and put its verdict line in the report; do not answer that question from memory. If `$CLAUDE_PLUGIN_ROOT` is unset (a symlink install), use the `close-check.py` beside this SKILL.md.

## Step 0: read what is true now

Work from live state, not from the conversation's memory of it. A session old enough to be closed has gone stale, and "waiting on X" is often wrong because X has happened.

1. If the session keeps a ledger, a plan, or notes on disk, read those first. They outrank your own summary.
2. Fetch every remote of every repository the session touched, with `git fetch --prune <remote>`, and confirm that each fetch succeeded. A failed fetch leaves a ref that reads as current, and without `--prune` a branch that was deleted on the remote still reads as pushed.
3. For each branch, pull request, and worktree you are about to call yours, find the evidence that this session created it (the ledger, the reflog, the pull request's author and branch). Without evidence it is not yours, and you change nothing in it.

## Step 1: list everything that is open

Make one list. Go through each source, and write "none" for a source that has nothing, so that a skipped source shows:

| Source | What to look for |
| --- | --- |
| The conversation, from its first message | requests of the user's not yet done, questions of the user's not answered, questions to the user never answered, promises you made ("I'll do that after"), and agreed ideas |
| The ledger, plan, and notes | anything marked carried, parked, open, later, or unverified |
| Pull requests this session opened or merged | open ones; drafts; unticked test-plan boxes, on merged ones too; a merge whose deploy or live check never ran; a description that no longer matches the code |
| Issues | ones the work resolved that are still open; ones the work changed |
| Git | uncommitted work, commits on no remote, stashes, worktrees, branches, and rescue refs (refs under `refs/rescue/` that hold parked work, such as `reboot-ready` writes) |
| Processes and timers | background tasks, subagents, watchers, dev servers, test workers, browsers, and scheduled wake-ups |
| Files | temp folders; scripts written to check something; secrets written to disk |
| Outside state | something registered, provisioned, or uploaded and not in use; a switch or setting changed for a test; an account or login created |
| Peers | anyone asked to wait, promised a message, or told to stay out of a file |

Five of these sources have a command. Run each one, for every repository the session touched, not only the one it started in:

```bash
python3 "$CLAUDE_PLUGIN_ROOT/skills/wrap-up/close-check.py" unpushed <repo>...                # Git: commits on no remote (under a branch, a tag, or a rescue ref), uncommitted paths, files git is told not to look at, stashes
python3 "$CLAUDE_PLUGIN_ROOT/skills/wrap-up/close-check.py" boxes <owner>/<repo> <PR>...      # Pull requests: unticked test-plan boxes
python3 "$CLAUDE_PLUGIN_ROOT/skills/wrap-up/close-check.py" ledger <file>...                  # The ledger: unticked boxes, and lines marked open, parked, carried, later, or unverified
python3 "$CLAUDE_PLUGIN_ROOT/skills/wrap-up/close-check.py" processes <folder>...             # Processes under the session's own folders
python3 "$CLAUDE_PLUGIN_ROOT/skills/wrap-up/close-check.py" secrets <folder>...               # Files: untracked files named or shaped like a secret, to read
```

`reboot-ready`'s `census.sh` (`$CLAUDE_PLUGIN_ROOT/skills/reboot-ready/census.sh`, or the `reboot-ready` directory beside this one), run without `--park`, finds repositories you did not think of: it prints one JSON document listing sessions, dirty worktrees, and unpushed branches, for the git repositories directly under `~/src`, or directly under the roots you give it. A repository nested deeper is not swept: name its parent folder as a root.

`unpushed` and `processes` print every line they find, other sessions' included. A line that is not this session's is not an item of yours: write its owner beside it and change nothing.

Then check each item against the live state before it goes further. Drop what is done, and say so. For an issue, read the main branch and write down **which part** is left. For anything held on an approval or an event, ask whether it still needs it.

## Step 2: finish it here, or hand it over

Finish it in this session when any of these holds:

- **Shared state is half changed.** A merge whose deploy is unverified, a migration, a rebase, a release tagged and not checked, a live write not read back, or a held lock.
- **Peers are holding still for it.**
- **It is in its last review round,** or its findings are fixed and not yet checked.
- **The evidence is only in this context,** or only you will get the result (a background job, a check you alone can interpret).
- **It exists only on this disk.** Pushing a branch of this session's own to its own remote branch may be all the finishing it needs. Pushing a tag can start a release, and pushing commits that sit on the base branch is a merge: this skill covers neither.
- **Explaining it would take longer than doing it.**

Hand it over when it sits at a pushed commit, is described where it lives, and has a next step that can be written as a command or a checkable action. A new piece of work that has not started always goes over, or into an issue, and never keeps a session open.

What you cannot finish, return to a safe state (abort the rebase, put the setting back), push, and say so.

While you wait on something slow (CI, a deploy), do the rest of this skill. Start no new work.

## Step 3: hand over, item by item

Find the receivers with `ListAgents` (if it and `SendMessage` are listed as deferred tools, load both first): sessions on the same project, matched by name or directory. With no such session, nothing can be handed over: every item you would have handed over is finished here or recorded in an issue, and the report says "no peer sessions found". If either tool is missing from this session, treat it the same way and say which was unavailable. Prefer the one whose work the item belongs to, and the user's choice over yours. Search for a plan, a runbook, or an issue that already covers the item and point to it, so that the receiver does not search for it again.

Send one message per receiver with `SendMessage`, with this for **each item**:

1. **What to do, and how to tell it is done.** The exact next command where there is one, and the result to expect.
2. **Where it stands,** with full commit ids and a UTC time: local, pushed, merged, deployed, or verified. These are five different words.
3. **What you measured, what you were told, and what you did not check.** Give each measured claim the command that repeats it. Write "unknown" where it is unknown.
4. **What to check first** if it is not acted on at once. A step that was held back for an approval or an event, written as a bare command, is a trap: say what may have moved.
5. **Decisions already made,** each with its reason. For the user's: the date, the words, and where they are saved.
6. **What blocks it,** every blocker, and which approvals are still needed from whom. Name what the item relies on that is outside its diff (a switch, a secret, a registration, a schedule), and whether each was checked where it runs. "Finished except one step" is false when the step rests on something that was never turned on.
7. **What is set up already, and what must not be run twice.**

Then, once per message: what you keep, which files or branches to stay out of and until when, exactly what the user has already been told, exact names (a credential's item name, never its value), and a request to say what contradicts what they know.

Before sending, read the message as somebody who was not there. Replace every word the session made up for itself (a task number, a ruling's code, a nickname) with what it means.

**Ownership moves only on an answer.** Ask for a reply to each item: `taken`, `taken once <condition>`, or `declined, because <reason>`, after the receiver has read the live state itself. A delivered message is not a read one. Until the answer comes, the item is yours. Do Steps 4 to 6 while you wait. If an item still has no answer when they are done, send one reminder that names the pull request or issue the item will be recorded on if it stays unanswered, so that a receiver who answers late can claim it there; if the reminder is unanswered when the closing check is otherwise complete, the silence is a decline, and the item is recorded as the second bullet below says.

An item answered `taken once <condition>` stays yours until the condition holds and you have read that back. If it has not held when the closing check is otherwise complete, write the item and its condition on the pull request or the issue, with the receiver's name, and count it as recorded.

When an answer comes:

- Write the new owner on the pull request or the issue, not only in chat.
- An item nobody takes goes to an existing issue, or to a new one that says why it cannot be done now. The user is told which.
- Correct what the receiver found wrong, everywhere you wrote it.
- If the report has already gone to the user, tell them in one line what the answer changed.

If you are the **receiver** of such a message, do the other half: fetch, open the files, compare the ids, then answer item by item. Do not take a verdict ("reviewed", "ready") for a commit you did not check.

## Step 4: bring the record up to date

1. **Pull requests.** For each one this session merged: run the checks its test plan still owes, or hand them over, and tick each with its evidence (`land-pr`'s `tick-test-plan.py`). For each open one: a description that matches its head, its state in the first line, and its owner.
2. **Issues.** Close what is resolved, with the evidence. On one that stays open, comment what is done, what is left, and who has it.
3. **Docs.** As-built notes, a plan's ticked steps, a design's status, and a runbook for anything the next person would operate.
4. **Memory.** Save what a later session needs and cannot read from the code: a decision and its reason, a trap, or who owns what. Search first, because the receiver may have written the same note. Correct or delete any note this session made untrue.
5. **Checking code.** A script that answered a question worth asking again belongs in the repository, with a line saying when to run it. Name the ones you discard.
6. **Nothing a receiver needs stays in a temp folder.** Review notes, a reproduction, or a log a handover points to go on the branch, the pull request, or the issue. A reboot empties the system temp folder.
7. **Questions and approvals for the user.** Each one still open is written on the pull request or issue it concerns, or on a new issue when it concerns none, so that it counts as recorded, and is repeated in the report.

## Step 5: clean up what this session created

Nothing here is urgent, and a mistake is expensive. Look inside before you remove, and remove by full path or exact id, never by a pattern.

- **Processes.** `close-check.py processes <folder>...` lists those whose working directory or command is under the session's own folders, parentless ones (marked `orphan`) included; run it by itself, not in a pipeline. With `--descendants-of <pid>` it also lists what descends from that pid. The pid to give is this session's own process, which is the parent of the shell your commands run in (`echo $PPID` in a Bash call, on Claude Code as checked on 2026-12-28), and never a process further up, which other sessions share. Read `$PPID` in the Bash call itself: inside a script file it is that call's own shell, which has exited by the next call, and a pid that is not running is refused. Descent shows that a process came from this session or from its harness. One the harness started for itself (an MCP server, a keep-awake helper) is the harness's: leave it running, and name it as the harness's in Step 7. Being listed does not make a process yours either: a folder can be shared. For each one you can show to be this session's own work (you started it, or a command of yours did), and that the user did not ask to keep running, run `close-check.py stop <pid> '<start time as printed>'`, which stops it only if that pid still has that start time. Then list again and confirm that none of this session's processes remain but those the user asked to keep, naming the owner of each line that is left: killing a test runner's parent leaves its workers running, so check after, not only before. The verdict reads `clean` only when the folders hold nobody else's processes either. Do not stop a process you cannot show to be yours: tell its owner.
- **Branches and worktrees.** `close-check.py branches <repo> <remote>/<base> <branch>...` (for example `origin/main`; a base that is on no remote is refused) says `removable` or `keep` for each, and removes nothing. Remove one only when it says `removable` and this session created it. A `removable` line counts the ignored files in the branch's worktree, which go with the worktree: read them first. It asks git whether merging the branch into a commit of the base would change nothing, because a branch that landed by a rebase or as one squashed commit looks unmerged to `git branch --merged`. It keeps what that cannot settle, and says why on the line. A branch kept for a path "it changed and then put back, or used only in between as a file's name" may have done no more than move a file: `git -C <repo> log -M --summary <remote>/<base>..<branch>` prints each move with how alike the two files are, and at 100% nothing was dropped on the way. That explains the reason and does not clear it: the script stops at that reason and compares nothing else, so the line does not show that the branch's work landed. What it compares is the branch's last state, at every place one of its commits changed. Two things it does not see go with the branch: lines the branch added and took out again, where the base has that place as the branch left it, and the removal of lines that the base has since moved to another place or file. If such a step is worth keeping, keep the branch. Rescue refs that protect this session's work go last, after the work they protected is merged and verified.
- **Files.** `close-check.py secrets <folder>...` lists untracked files that are named or shaped like a secret. Give it the folders this session made, since it reads every file in them whole. It is a list to read, not a verdict: a secret in a file with an ordinary name and an unusual format is not on it. Delete the secrets this session wrote first. Then delete temp folders you made, after listing them. Leave files you did not make.
- **Outside state.** Undo test settings. Note anything registered and unused.
- **Never touch** another session's worktree, branch, stash, or temp folder, or a service others share (a database, a container host, a browser profile).

## Step 6: release the peers

Tell every session that was asked to wait, to stay out of files, or to expect a message, that it may go on.

## Step 7: the closing check

Go down Step 1's list once more, with whatever this session has created since added to it (a follow-up pull request, a branch a fix needed). Every line must now be one of these five, and nothing else:

- **done**, read back from where it lives,
- **taken**, by a named session that answered,
- **recorded**, in a named pull request or issue,
- **dropped**, with the reason, told to the user, or
- **not this session's**, with its owner named and nothing in it changed.

Then answer four questions, each from a command's output and not from memory:

1. Is any commit on no remote? Run `close-check.py unpushed` again on every repository. Its verdict must be `clean`, or each line it prints must be an item marked taken or recorded, or not this session's, with its owner named. A tag's line also clears when `git ls-remote --tags <remote>` shows that tag on the remote at the same commit id. An `unwatched` line names tracked files in the checkout that git is told not to look at, and does not say that one was edited. It clears when the commands below print `asked`, and no line before it, for each file it counts. They ask git for the file's status from a copy of the index in which the file's entry is written again, with no mark and with no size or time recorded, and leave the checkout and its own index as they were. An entry with no size recorded makes git compare the file's content (`ie_modified` in git's `read-cache.c` says so of an entry that `update-index --cacheinfo` wrote): by size and time alone, an edit that keeps both reads as unedited. They drop the git variables of the shell they run in (`GIT_DIR` and the others that `git rev-parse --local-env-vars` lists), so the worktree named is the one asked about.

   ```bash
   ( W='<worktree>'; P='<path>'; unset $(git rev-parse --local-env-vars); I="$(mktemp)" && trap 'rm -f "$I"' EXIT && trap 'exit 1' HUP INT TERM &&
     cp "$(git -C "$W" rev-parse --path-format=absolute --git-path index)" "$I" &&
     E="$(GIT_INDEX_FILE="$I" git --literal-pathspecs -c core.fsmonitor=false -C "$W" ls-files --format='%(objectmode),%(objectname)' -- "$P")" &&
     GIT_INDEX_FILE="$I" git -c core.fsmonitor=false -c core.ignoreStat=false -C "$W" update-index --cacheinfo "$E,$P" &&
     GIT_INDEX_FILE="$I" git --no-optional-locks --literal-pathspecs -c core.fsmonitor=false -C "$W" status --porcelain --ignore-submodules=none -- "$P" &&
     echo "asked" || echo "could not tell" )
   ```

   Write the worktree and the file between the single quotes as they are named, with `'\''` for a single quote in a name, and name the file from the top of the worktree, as `git ls-files` does: a name that starts with `./` or with `/` gets `could not tell`. A line before `asked` is an edit that goes with the worktree. `could not tell` (a wrong path or worktree, a folder in place of a file, a file in the middle of a merge, a git older than 2.38, the release whose notes add `--format` to `ls-files`, or a git command that failed, with git's own words beside it) is no clear, and neither is an end without `asked` (the commands were stopped): each is an item like any other. The copy is removed when the commands end, and when TERM, INT, or HUP stops them with their whole process group. A shell stopped alone by one of those leaves it until git has answered, and another signal, `kill -9` among them, can leave it for good. A `?` in a name on the `unwatched` line stands for a character the line could not print: `git -C <worktree> ls-files -v -z | tr '\0' '\n'` prints each name as it is, one to a line. The `unwatched` line names up to three files: when it counts more, `git -C <worktree> ls-files -v` marks each with a lower-case letter or an `S` (in a sparse checkout that list also holds every file left out of the checkout, which the line does not count). What a `clean` filter takes out of a file on its way into a commit is not something git compares.
2. Is any process or timer of this session's still running? Run `close-check.py processes` again, and list the session's scheduled wake-ups and background tasks. Each line it prints must be accounted for by name: another session's, the harness's own helper, or one the user asked to keep running.
3. Is a test-plan box still owed? Run `close-check.py boxes` again on every pull request this session opened or merged. Each box it prints must be `[manual]`, taken, or recorded.
4. Is any promise or question to the user written only in this conversation? No command answers this one: go through Step 1's first row again.

If something of this session's still runs that the user did not ask to keep, or an item has no answer and its reminder has not been sent, the session is not ready. Say what it is waiting for and what will wake it. An item whose reminder went unanswered is no reason to wait: Step 3 has already made that silence a decline.

## Step 8: tell the user

Keep it short. Lead with whether it is safe to close.

- **Safe to close:** yes, or not until what.
- **Finished:** what shipped, and whether each is merged, deployed, or verified.
- **Who has what:** one line per item handed over, with the session that took it.
- **Needs you:** open questions and approvals, one line each, with your recommendation. These are never handed to a peer as though they were settled.
- **Not done, or dropped:** each with its reason.
- **Peers released:** each session told it may go on, or "none were waiting".
- **Cleaned up, and left behind:** what was removed, what was left and whose it is, and each checking script kept (where) or discarded.
- **Checks:** the `VERDICT:` line of the last run of each `close-check.py` subcommand this session used (Step 7's runs for `unpushed`, `processes`, and `boxes`), word for word. A `secrets` or `ledger` verdict is the length of a list that was read, never a clean bill: say so wherever you quote one.
- One line for each step above that did not run: "not run, because".

Do not archive or end the session yourself, unless the user asked you to.

## Consolidating several sessions

The session that stays is the receiver, and each one that closes runs this skill. The staying session accepts item by item (Step 3), merges duplicate notes, and tells the user when each of the others is safe to close. It does not close them on their behalf.
