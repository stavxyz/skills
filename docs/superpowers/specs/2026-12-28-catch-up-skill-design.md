---
type: spec
---

# catch-up: re-read the outside world before a chat resumes

Status: draft for the owner's review, 2026-12-28. Tracks issue #52. The script, its tests, the skill text, and three probes are built on this branch; the table below says what is not.

## The problem

A chat that was left for days or weeks still holds a plan. While it was away, other people and other agents kept working: the base branch moved, a pull request got reviewed or merged, a bug was fixed by another route, a decision was reversed, or the repository's own rules changed. A session that picks its plan back up without looking does work that is already done, or work that someone has overruled.

The owner's case: "i come back to a chat after weeks and we start hammering on the implementation of the PR only to find that someone else working on the project already fixed the bug we were working on in the meantime".

`wrap-up` (pull request #53) is the counterpart: it writes down what a session leaves behind. `catch-up` reads what changed before a session touches anything again.

## What it does

`/stavxyz:catch-up` runs in the main conversation of the session that is resuming. It reads and reports. It changes nothing: no rebase, no push, no close, no comment.

1. **Measure the gap, first, and say it.** Before anything else, work out exactly how long the session was away and print it: "Last active 2026-12-06 21:14 UTC; now 2026-12-28 07:05 UTC; gap 21 days 9 hours 51 minutes." `catch-up-check.py gap` (below) does the arithmetic from clues, in this order of trust:
   - **The session's own transcript.** Entries in the session's transcript file carry a UTC timestamp. `gap` sorts those times and measures every pause between two of them, and the one from the last of them to now. The gap is the most recent pause of at least the threshold (decision 3). When no pause is that long, it is the longest one that ended within the last threshold's worth of hours. This finds a gap that is no longer at the very end, because the user has already typed a message or two, and one that ended days ago with nobody having looked since. Earlier pauses of at least the threshold are listed too, and `--after TIME` leaves out the ones a session knows it has already caught up on.
   - **The session's branches.** For each branch it names: the time of the newest commit, the time the branch last moved in this checkout, and the time it was last pushed from this checkout.
   - **Its notes.** The modification time of its ledger, plan, and memory files. Dates written inside them are the session's to read.
   - **The conversation.** Dates and times that appear in the conversation's own text: a tool result's date line, a CI run's time, a "today is" line.
   - **The user.** If none of these gives a time, ask once.

   The clues are printed with the answer. Only the transcript shows that this session acted: a branch or a notes file can be moved by a pull, another session, or an editor. So when the transcript gives a time, it decides, and a branch or notes file that changed during the pause is printed as a note that someone else did that. When the transcript gives no time, the earliest of the other clues is taken and the report says so: a gap reported too long costs a check, and one reported too short hides what changed. A comment the session left on a pull request or an issue is not read by `gap`; `pr` lists comments with their times. A session cannot feel a gap: its context reads as continuous, and a summary made by compaction drops the times. So this step never trusts the conversation's sense of "just now".

   A gap under the threshold (decision 3), with no movement on the base, ends the run in one line that names what was not looked at: "Away 40 minutes, nothing reached origin/main. Not looked at: pull requests, outside systems."
2. **List what this session was in the middle of.** From the conversation, the session's notes and ledger, and its open pull requests and branches: each piece of work, with the commit, pull request, and issue it stands on. The "last active" time from step 1 is the `--since` for the checks below. When `gap` lists earlier pauses of a day or more, it is the start of the earliest of them, since nothing says anyone looked after those. `rules` takes the fork commit instead: a session read the rules in its own checkout, and those are as old as the fork.
3. **Read what moved, per piece of work.** Run `catch-up-check.py` (below) for the parts a command can answer, and read the rest through whatever the session can reach.
4. **Give each piece a verdict**, one of four:
   - **resume as planned**: nothing that touches it moved.
   - **resume with changes**: say which (rebase needed, a review to answer, a file someone else changed, something it depends on changed, an outside system changed, a date passed, a rule that changed).
   - **superseded**: stop, and say by what, with the link or commit.
   - **ask**: say what only the user can settle, with a recommendation.
5. **Report**, shortest first: what is superseded, what changed, what is unchanged, and what was not checked. Then stop and wait for the user before resuming any piece whose verdict is not "resume as planned".

A held step (a command that was waiting on an approval or an event) is never run from memory after a gap. It gets its own verdict like any other piece.

## What a command can answer: `catch-up-check.py`

One script beside `SKILL.md`, read-only apart from a `git fetch` of the branches it names, each subcommand ending in a `VERDICT:` line, with tests under `tests/catch-up/`.

| Subcommand | Question | How |
| --- | --- | --- |
| `gap [--transcript FILE] [--repo REPO --branch BRANCH...]... [--notes FILE]... [--threshold HOURS] [--after TIME] [--now TIME]` | How long was this session away, exactly? | Reads each transcript line's own timestamp, commit and reflog times from each branch, and file modification times from the notes. Prints each clue with its time, the last-active time it settles on, when the session resumed, the current time, and the gap in days, hours, and minutes. With `--transcript` omitted it finds the session's own file from `CLAUDE_CODE_SESSION_ID`. Exit 0 under the threshold, 1 at or over it. Built: `skills/catch-up/catch-up-check.py`, tested by `tests/catch-up/test-catch-up-check.sh`. |
| `base REPO BASE BRANCH [--since COMMIT-or-TIME] [--fetch-timeout SECONDS]` | How far has the base moved, did it touch this branch's files, and did someone else push to the branch? | One `git fetch` per remote, of branches named one by one: the base, the branch's upstream, each copy of the branch that this checkout knows on a remote, and a branch of that name on the base's remote. No other branch and no tag is fetched, and nothing is pruned, whatever the user's settings say; a copy that is gone from its remote is therefore reported in every run. Then the fork, the counts behind and ahead, the commits that reached the base since the starting point, and each commit on the base's first-parent line that the branch lacks and that changes a file the branch changes (its uncommitted files too, when the branch is checked out), with author and date. Those commits are listed whatever the starting point: one that was there before is still in the way. A copy of the branch on a remote that holds commits the branch lacks is printed as `pushed`. A fetch that fails or does not finish is exit 3. Built. |
| `landed REPO BASE BRANCH` | Is this branch's change already on the base by another route? | The question `close-check.py branches` (pull request #53) answers, by asking git whether merging the branch into a commit of the base changes nothing. `landed` calls that code and does not copy it, so it is built after #53 merges. |
| `pr OWNER/REPO NUMBER --since TIME [--head COMMIT]` | What happened on this pull request or issue? | Four kinds of read-only `gh api` call: the issue (and, for a pull request, the pull request) for its state, head commit, and branch; the branch's pushes from the head repository's `activity` list, which is where who pushed and when is recorded; every page of the timeline for comments, reviews, labels, review requests, commits, force pushes, renames, mentions from elsewhere, merges, and closes; and every page of the comments on the diff, which the timeline does not hold. Each entry after TIME is printed with who did it, oldest first, and one made before TIME and edited after it is printed as edited. Nothing is left out for being the session's own account: the user acts under that account too, and a session that was away did none of it. With `--head`, a head other than the one the session knew counts, also when pushes cannot be read. A kind of entry the script has never heard of is printed and counted like any other. When nothing was found and GitHub's `updated_at` for the thing is after TIME, that counts, with a note to read the title and description again. When nothing was found and a source could not be read (the pushes to an open pull request's branch with no `--head`, or an entry with no time), that is exit 3. Built. |
| `related OWNER/REPO NUMBER --since TIME [PATH...]` | Did someone else do the same work, or change what it stands on? | Two GraphQL queries and one REST list through `gh`: the issues this pull request is set to close and their state, every other pull request that closes one of them, and the pull requests merged into the repository after TIME that change a file this one changes, the ones that share the most files first. For an issue, its own state and the pull requests that close it. Each PATH names a file or a folder the work relies on and does not change, and a merged pull request that changes one is a `relied-on` line. It counts an issue or pull request as news once, the issue asked about included. The merged pull requests come from GitHub's search, read in pages of 50 and 500 at most. A merged pull request with more than 100 files, or one that moved a file, has its files read in full from the REST list, where a file counts under its old name too and which stops at 3,000 files (GitHub's REST documentation, fetched 2026-12-28: "Responses include a maximum of 3000 files"). A list that was cut short, when the part that was read holds no news, is exit 3. An open pull request that changes the same files and closes none of the same issues is not looked for here: the skill has the session list the open ones with `gh pr list`. `base` answers the merged half of the question from git for the base branch, with no search index in between; `related` adds what git cannot see, the link from a pull request to an issue. Built. |
| `rules REPO BASE --since COMMIT-or-TIME [--fetch-timeout SECONDS] [PATH...]` | Did the repository's own instructions change? | After the same fetch of the base, the files that differ between the starting point and the base among every `CLAUDE.md`, `AGENTS.md`, and `CONTRIBUTING.md` at any depth, everything under `.github` and `.claude`, and each PATH given (a repository that keeps its rules under another name), as `reread` and `removed` lines, with the commits that changed them. Files that were changed and changed back are exit 0. The skill passes the fork that `base` prints. Built. |

Exit 0 means nothing moved, 1 means something did, 3 means it could not tell. "Could not tell" is never reported as "no change": a source that could be read only in part, when nothing else was found, is 3 and not 0.

`validate`'s `check-currency.sh` answers "is this checkout behind its remote" for one document, across every remote, with fetches into refs of its own. `base` is given its base by the caller as a remote's branch, so it has no remote to work out, and its fetch names the branches it wants and has a time limit. An earlier draft said the two should share fetch code; they share none, because there turned out to be none in common.

A time given as `--since` is turned into a commit by this checkout's own record of its fetches, the reflog of its copy of the base: the starting point is what that copy held at the time. That goes by when this checkout learned of a commit, and not by the date written in the commit, which whoever commits sets, so a commit made before the gap and pushed during it is counted. When the record cannot say (a fresh clone, an entry that has expired), `base` starts from the fork and says so, and `rules` exits 3. A commit is the better thing to pass when the session knows one.

## What only the session can answer

- **Does the failing case still fail?** Re-run the reproduction the session was working from. A bug that no longer reproduces on the fetched base is superseded, whatever the pull requests say.
- **Was a decision overruled?** Read the new comments and reviews `pr` lists, and the ledger and memory notes written since the gap.
- **Sources outside git and GitHub** (a tracker, a chat, a shared document): read through the connectors the session has. For one it cannot read, the report says "not checked: <source>", never "no change".
- **Peers.** `ListAgents`: is another session now working on the same branch or files?

## What it is not

- It is not `reboot-ready`, which is about the machine restarting and writes a manifest of sessions to resume.
- It resumes nothing before its report. After it, the session goes on only with a piece whose verdict is "resume as planned"; every other piece waits for the user.
- It does not rebase or resolve conflicts. "Resume with changes: rebase needed" is a finding.

## Decisions (the owner's, 2026-12-28)

1. **Name:** `catch-up`.
2. **Automatic start:** the skill ships first. A `SessionStart` hook that starts it is a second pull request, after the skill has been used.
3. **What counts as a gap:** 24 hours, or any gap in which the base branch moved. The threshold only decides whether the run may end early. It is not a claim that nothing changed: "in the real world, things other than git commits can effect reality (external systems changing and time merely passing can change circumstances and requirements)". So a run that goes past the threshold always does the two sections below, "The world outside git" and "Time itself", and an early exit says what it did not look at.
4. **How wide the search goes:** not only "someone else fixed it". The question is whether someone "fixed it or changed it or changed something else that could change what is needed". See "What changed around the work" below.

## What changed around the work

`related` and the session's own reading look for three things, and the report keeps them apart:

- **Fixed it:** a merged pull request or a commit on the base that closes the same issue, or after which the failing case no longer fails.
- **Changed it:** someone else's commits to the files, functions, or pull request this work touches; a review or comment that redirects it; an issue that was edited, relabelled, reassigned, or closed as not planned.
- **Changed something it depends on:** the things the work relies on and does not itself change. These are the callers and callees of the code it touches, a shared type or schema, a migration, a config or flag, a dependency's version in the lock file, a CI workflow, an API it calls, and a spec or plan it was built from. `related` lists the pull requests merged since the gap that change the work's own files, the ones that share the most files first, and then the ones that change a path the session named as something the work relies on. The script prints every one it read.

The dependencies of a piece of work are not all discoverable by a command. The script takes the files the work touches from the pull request. It does not work out what those import or what imports them: an earlier draft said it would "where it can tell", and no one command can tell across the languages a repository holds. So the session names the paths the work relies on (it has read the code) and passes them to `related`, adds what is not a path at all (a service, a credential, a setting), and says what it could not check.

## The world outside git

For each piece of work, list the external systems it relies on or changes, and read each one's present state where the session can:

- a deployed service's version and health, and whether what is live still matches what the work assumed;
- a database's schema or the rows the work was about;
- a setting, a flag, a registration, or a schedule;
- a credential or token (present, and not expired);
- a third party's API, plan, or price, where the work depends on it;
- a tracker, a chat thread, a shared document, or mail, through the connectors the session has.

Each gets one line: read and unchanged, read and changed (how), or **not checked** (why). A system the session cannot read is never reported as unchanged.

## Time itself

The gap's length is evidence even if nothing was committed anywhere. With the exact gap from step 1, check what the passing of time alone can change:

- a deadline, a launch date, or an event the work was for, which may now be past or near;
- anything described as "tomorrow", "next week", or "in N days" in the conversation or the notes, converted to a date and compared with today;
- a token, a certificate, a trial, a preview environment, or a signed link that expires;
- a held approval, a lock, or a "wait until" that has lapsed or come due;
- a scheduled job that has since run, or failed to;
- a dependency or a platform version that has since been released or retired;
- facts the session looked up before the gap (a price, a limit, a document's content), which are now that many days old and are marked stale until re-read.

## What the platform gives us (checked 2026-12-28)

Sources: Claude Code's documentation, fetched on 2026-12-28 (`code.claude.com/docs/en/sessions.md`, `hooks.md`, `env-vars.md`, and `claude-directory.md`), and one run on macOS.

- **Where the transcript is: documented.** "By default, Claude Code stores transcripts as JSONL at `~/.claude/projects/<project>/<session-id>.jsonl`" (sessions.md, "Where transcripts are stored"). `CLAUDE_CONFIG_DIR` and `CLAUDE_CODE_PROJECT_DIR_NAME` move it, so `gap` takes the path as an argument and only falls back to the default layout.
- **How to find this session's file: documented.** `CLAUDE_CODE_SESSION_ID` is "Set automatically to the current session ID in Bash and PowerShell tool subprocesses, hook command subprocesses, and stdio MCP server subprocesses. For Bash, PowerShell, and hooks this matches the `session_id` field in the hook JSON input and is updated on `/clear`" (env-vars.md). The caveat on the same page, that on `--continue` or `--resume` without an explicit ID "it may receive the initial startup ID instead", is about an MCP server subprocess, which "retains the ID it was spawned with"; `gap` runs under the Bash tool. Hooks get the exact file as `transcript_path`.
- **The entry format is not stable: documented.** "The entry format is internal to Claude Code and changes between versions, so scripts that parse these files directly can break on any release" (sessions.md). `gap` therefore depends on one field and says when it is missing: of each line it reads the top-level `timestamp` and nothing else, counts the lines that have it and the lines that do not, and when no line has it reports that the transcript gave no time, which is "could not tell" and never "no gap". It does not read every ISO 8601 timestamp in the file, as an earlier draft of this section said: a time inside a message is something the conversation mentions (a commit date that `git log` printed after the session came back, for one), and counting it would split the gap in two and report it shorter than it was. It does not use the file's modification time either, because a session that has resumed has already written to the file. Measured on 2026-12-28 on one transcript of 12,940 lines: 5,939 lines carried a top-level `timestamp` (`user`, `assistant`, `attachment`, `system`, and others), 655 of them were earlier than a line before them, by up to 2.77 hours, and the pauses computed from every line with a time matched the pauses computed from `user` and `assistant` lines alone to within seconds. So `gap` sorts the times and does not rely on the order of the lines.
- **A resumed session writes to the same file: documented and run.** The docs: "If you resume the same session in two terminals or two `claude -p` runs at the same time, both write to one transcript", and sessions made with `/branch` or `--fork-session` "get their own session IDs". `/clear` starts a new session id as well (env-vars.md: the variable "is updated on `/clear`"), and the session it left is saved. For any of these the work is older than the transcript `gap` finds, which is the case its older-clue rule is for: the stretch from an older branch or notes clue to the transcript's first entry counts as a pause. The run: a `claude -p` session, then `claude -p --resume <id>` 36 seconds later, returned the same session id, left one `.jsonl` file in the project folder, grew it from 39 to 52 lines, and the file showed the pause between its second and third messages (07:09:26Z to 07:10:02Z). An interactive `/resume` was not run; the docs' sentence covers it.
- **The platform already measures the gap, for a hook: documented.** A `SessionStart` hook whose `source` is `resume` receives `seconds_since_last_response`, "wall-clock seconds since the last response in the resumed transcript", and `transcript_path` (hooks.md). `source` tells a resumed session (`resume`) from a new one (`startup`), a compaction (`compact`), and a fork (`fork`). This settles both hook assumptions, and it makes the second pull request (decision 2) small: the hook reads that field and tells the session to run the skill when it exceeds the threshold.
- **What the hook's number does not cover.** It is given "When `source` is `"resume"` or `"fork"` and the transcript contains at least one response from Claude" (hooks.md), so a compaction's `SessionStart` does not carry it. The event's sources are `startup`, `resume`, `clear`, `compact`, and `fork` (hooks.md), and a message typed into a session that was left open for three weeks is none of them, so the transcript's own timestamps remain the skill's main clue. UNVERIFIED by a run: that such a return fires no `SessionStart` is read from that list.
- **A transcript does not last for ever: documented.** Claude Code deletes a session's transcript once it is older than `cleanupPeriodDays`: "The default is 30 days and the minimum is 1" (claude-directory.md). The page does not say from when the age counts. After a gap longer than that, `gap` may find no transcript, and then says so and goes by the other clues.
- UNVERIFIED: cloud sessions. The cloud page says SessionStart hooks run there; it does not say where a cloud session's transcript is, and no cloud session was run. In a session where `gap` finds no transcript, it says so and uses the other clues.
- **What `gh` gives for a pull request: read live on 2026-12-28, gh 2.96.0, on this repository's own pull requests.** No single call has it all, so `pr` makes four kinds: the three below, and `repos/{owner}/{repo}/pulls/{n}/comments` for the comments on the diff, which the timeline does not hold (read on one public pull request elsewhere, where `pr` printed 4 such lines and that list held 4). `repos/{owner}/{repo}/issues/{n}/timeline` returned entries of the kinds `committed`, `commented`, `cross-referenced`, `referenced`, `head_ref_force_pushed`, `merged`, and `closed`, each with `created_at` and an `actor`, except `committed`, which carries the commit's own author and committer dates and no account. An ordinary push is not in the timeline: `repos/{owner}/{repo}/activity?ref=refs/heads/{branch}` returned one record per push with `timestamp`, `actor.login`, `activity_type`, `before`, and `after`. `gh api --paginate PATH --jq '.[]'` printed one entry on a line across pages (18 lines for a per-page of 3). GraphQL gave `closingIssuesReferences` on a pull request, `closedByPullRequestsReferences` on an issue, and a `search` of merged pull requests with their `files`.
- UNVERIFIED: the timeline's `reviewed`, `labeled`, `review_requested`, and `renamed` entries on this repository, which has none. A `reviewed` entry was read on one public pull request elsewhere (it carries `submitted_at`, `user`, and `state`); the other three are written from GitHub's documented field names and covered by the stub tests only.
- UNVERIFIED: that an edit to a pull request's description moves its `updated_at`. `pr` counts an `updated_at` after TIME that nothing else explains, and says so in its usage text; no pull request was edited to see.
- UNVERIFIED: how soon after a merge GitHub's search lists the pull request. `related` says so in its usage text, and `base` reads the same from git.
- UNVERIFIED: the `activity` list on a GitHub Enterprise Server. When the call fails, `pr` prints a note and counts on `--head`.

## Testing

- `catch-up-check.py`: `tests/catch-up/test-catch-up-check.sh`, on scratch repositories whose remote is a folder beside them, with a stub `gh` that prints canned answers and writes down each call. It runs the commands `SKILL.md` gives for a copy of the base as that file writes them. A mutation run of the script waits for the harness under `tests/wrap-up/` (pull request #53), which is written for one script and is to be shared with this one, not copied.
- `pr` and `related` against GitHub: `tests/catch-up/probe-pr-live.sh OWNER/REPO NUMBER`, a kept read-only probe that runs both on a real pull request and compares the state, the head commit, the number of comments and commits, and the number of issues it closes with a second reading made through `gh pr view`. It is run after a gh update and after changing what either subcommand reads, since the stub cannot notice GitHub changing a real answer's shape. Run on 2026-12-28 on three of this repository's pull requests: `12 passed, 0 failed` each.
- `gap` against a real session: `tests/catch-up/probe-gap-live.sh [--pause SECONDS]`, a kept probe that starts a `claude -p` session in a scratch folder, resumes it after a pause, and checks that `gap` reports that pause from the one transcript file. It repeats the run recorded above, and is run after a Claude Code update, since the transcript format is internal. Run on 2026-12-28 with Claude Code 2.1.358 and `--pause 30`: `12 passed, 0 failed`, with the file growing from 39 to 52 lines and `gap` reporting `away 31 seconds`.
- The skill: `tests/catch-up/probe-catch-up-scenario.sh`, a kept probe that builds a scratch repository, starts a piece of work in it, moves the base underneath (a commit that lands the same fix by another route), starts one safe-mode `claude -p` session as the one that is resuming, and checks that the session's report says "superseded" and that the checkout was not touched. The session is told that the user typed `/stavxyz:catch-up` and where the skill's file is, so whether a session loads the skill from its description alone is not tested. `tests/validate/probe-validate-opaque.sh` is the pattern.
