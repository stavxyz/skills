---
type: spec
---

# catch-up: re-read the outside world before a chat resumes

Status: draft for the owner's review, 2026-12-28. Tracks issue #52. Nothing here is built.

## The problem

A chat that was left for days or weeks still holds a plan. While it was away, other people and other agents kept working: the base branch moved, a pull request got reviewed or merged, a bug was fixed by another route, a decision was reversed, or the repository's own rules changed. A session that picks its plan back up without looking does work that is already done, or work that someone has overruled.

The owner's case: "i come back to a chat after weeks and we start hammering on the implementation of the PR only to find that someone else working on the project already fixed the bug we were working on in the meantime".

`wrap-up` (pull request #53) is the counterpart: it writes down what a session leaves behind. `catch-up` reads what changed before a session touches anything again.

## What it does

`/stavxyz:catch-up` runs in the main conversation of the session that is resuming. It reads and reports. It changes nothing: no rebase, no push, no close, no comment.

1. **Measure the gap, first, and say it.** Before anything else, work out exactly how long the session was away and print it: "Last active 2026-12-06 21:14 UTC; now 2026-12-28 07:05 UTC; gap 21 days 9 hours 51 minutes." `catch-up-check.py gap` (below) does the arithmetic from clues, in this order of trust:
   - **The session's own transcript.** Every user and assistant entry in the session's transcript file carries a UTC timestamp. The gap is the longest pause between two consecutive entries at or near the end, which is the pause the returning message just ended. This also finds a gap that is no longer at the very end, because the user has already typed a message or two.
   - **The session's own writes.** The newest commit by this session on its branches, the newest push, and the newest comment it left on a pull request or issue.
   - **Its notes.** The modification time of its ledger, plan, and memory files, and dates written inside them.
   - **The conversation.** Dates and times that appear in the conversation's own text: a tool result's date line, a CI run's time, a "today is" line.
   - **The user.** If none of these gives a time, ask once.

   The clues are printed with the answer, and where they disagree the report says so and uses the latest time the session provably acted. A session cannot feel a gap: its context reads as continuous, and a summary made by compaction drops the times. So this step never trusts the conversation's sense of "just now".

   A gap under the threshold (decision 3), with no movement on the base, ends the run in one line: "Gap 40 minutes, nothing moved."
2. **List what this session was in the middle of.** From the conversation, the session's notes and ledger, and its open pull requests and branches: each piece of work, with the commit, pull request, and issue it stands on. The end of the gap's start (the "last active" time from step 1) is the `--since` for every check below.
3. **Read what moved, per piece of work.** Run `catch-up-check.py` (below) for the parts a command can answer, and read the rest through whatever the session can reach.
4. **Give each piece a verdict**, one of four:
   - **resume as planned**: nothing that touches it moved.
   - **resume with changes**: say which (rebase needed, a review to answer, a file someone else changed, a rule that changed).
   - **superseded**: stop, and say by what, with the link or commit.
   - **ask**: say what only the user can settle, with a recommendation.
5. **Report**, shortest first: what is superseded, what changed, what is unchanged, and what was not checked. Then stop and wait for the user before resuming any piece whose verdict is not "resume as planned".

A held step (a command that was waiting on an approval or an event) is never run from memory after a gap. It gets its own verdict like any other piece.

## What a command can answer: `catch-up-check.py`

One script beside `SKILL.md`, read-only apart from `git fetch --prune`, each subcommand ending in a `VERDICT:` line, with tests under `tests/catch-up/`.

| Subcommand | Question | How |
| --- | --- | --- |
| `gap [--transcript FILE] [--repo REPO --branch BRANCH]... [--notes FILE]...` | How long was this session away, exactly? | Reads entry timestamps from the transcript, commit and reflog times from each branch, and file modification times from the notes. Prints each clue with its time, the last-active time it settles on, the current time, and the gap in days, hours, and minutes. With `--transcript` omitted it finds the session's own file from `CLAUDE_CODE_SESSION_ID`. |
| `base REPO BRANCH [--since SHA-or-date]` | How far has the base moved, and did it touch this branch's files? | Fetch, then `git rev-list --count`, and the intersection of `git diff --name-only` on each side of the merge base. Prints the commits on the base that touch a shared file, with author and date. |
| `landed REPO BRANCH` | Is this branch's change already on the base by another route? | Patch comparison, as `close-check.py branches` does, plus an empty result from `git merge-tree` meaning the merge would change nothing. |
| `pr OWNER/REPO NUMBER --since DATE` | What happened on this pull request or issue? | `gh`: state, head commit and who pushed it, reviews, comments, labels, and review requests after DATE, by anyone other than the session's own account. |
| `related OWNER/REPO NUMBER --since DATE` | Did someone else fix the same thing? | `gh`: pull requests merged after DATE that close the same issue, or that touch the files this pull request touches. |
| `rules REPO --since SHA-or-date` | Did the repository's own instructions change? | `git log` on `CLAUDE.md`, `AGENTS.md`, `CONTRIBUTING.md`, and `.github/`. |

Exit 0 means nothing moved, 1 means something did, 3 means it could not tell. "Could not tell" is never reported as "no change".

`validate`'s `check-currency.sh` already answers "is this checkout behind its remote" for one document. `base` is the same question for a branch, and should share its fetch and remote-resolution code and not copy it.

## What only the session can answer

- **Does the failing case still fail?** Re-run the reproduction the session was working from. A bug that no longer reproduces on the fetched base is superseded, whatever the pull requests say.
- **Was a decision overruled?** Read the new comments and reviews `pr` lists, and the ledger and memory notes written since the gap.
- **Sources outside git and GitHub** (a tracker, a chat, a shared document): read through the connectors the session has. For one it cannot read, the report says "not checked: <source>", never "no change".
- **Peers.** `ListAgents`: is another session now working on the same branch or files?

## What it is not

- It is not `reboot-ready`, which is about the machine restarting and writes a manifest of sessions to resume.
- It does not resume the work. The user, or the session after the user answers, does that.
- It does not rebase or resolve conflicts. "Resume with changes: rebase needed" is a finding.

## Decisions for the owner

1. **Name.** `catch-up` is the working name. The owner called it a skill that "'reboots' a chat"; `reboot-ready` already uses that word for the machine. Recommendation: `catch-up`.
2. **Should it also run by itself?** A `SessionStart` hook could notice a resumed session whose last message is older than a threshold and tell the session to run the skill. That makes it automatic and puts a hook in every session. Recommendation: ship the skill first, and add the hook as a second pull request once the skill has been used.
3. **How long is a gap?** For the hook, and for the skill's own "nothing to do" exit. Recommendation: 24 hours, or any gap in which the base branch moved.
4. **Scope of `related`.** Finding "someone else fixed it" by files touched will list unrelated pull requests in a busy repository. Recommendation: list them, ranked by overlap, capped at five, and let the session read them.

## Assumptions to verify before building

- Checked on 2026-12-28 on one machine (Claude Code on macOS): a session's transcript is a JSON-lines file under `~/.claude/projects/<project>/<session id>.jsonl`, its `user` and `assistant` entries each carry an ISO 8601 UTC `timestamp`, and `CLAUDE_CODE_SESSION_ID` is set in the session's shell. UNVERIFIED: that this layout is documented or stable across versions, and that it holds in cloud sessions. `gap` therefore treats the transcript as one clue among several, and says which clues it found.
- UNVERIFIED: whether a resumed session keeps writing to the same transcript file or starts a new one that points at the old. If it starts a new one, `gap` has to follow that pointer.
- UNVERIFIED: that a `SessionStart` hook can tell a resumed session from a new one, and can read the age of its last message.
- UNVERIFIED: that `gh` returns pull-request timeline events (pushes, review requests) with timestamps in one call. The REST timeline endpoint is the candidate.

## Testing

- `catch-up-check.py`: scratch repositories and a stub `gh`, in the style of `tests/wrap-up/test-close-check.sh`, with a mutation run.
- The skill: a kept probe that builds a scratch repository, starts a piece of work in it, moves the base underneath (a commit that lands the same fix by another route), and checks that a real `/stavxyz:catch-up` run says "superseded" before touching anything. `tests/validate/probe-validate-opaque.sh` is the pattern.
