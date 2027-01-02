---
name: catch-up
description: Use when the user comes back to an existing chat or asks it to resume earlier work ("I'm back", "where were we", "let's pick this back up", "catch up", "carry on", "retry"), when a session is resumed or continued from a summary, and before running any step that was held on an approval or an event. A session cannot feel how long it was away, so use it whether or not time seems to have passed.
---

Catch this session up before it resumes anything. $ARGUMENTS

The arguments, if any, are limits or instructions in the user's own words ("only the billing work", "I was gone about three weeks"). They add to this skill and replace none of its steps.

A session cannot feel a gap. Its context reads as continuous, a compaction summary drops the times, and its plan is as old as its last message. While it was away, other people and other agents kept working: the base branch moved, a pull request was reviewed or merged, the bug was fixed by another route, a decision was reversed, or the repository's rules changed. A session that goes on as its notes say does work that is already done or that someone has overruled. So nothing is resumed from memory: every piece of work gets a verdict from what is true now, and the user hears the verdicts before anything is touched.

## What this run may do

It reads and reports. Until Step 5's report has been given:

- Make no edit, commit, rebase, stash, switch of branch, new worktree, push, comment, close, merge, or deploy. The one write is the `git fetch` that the check script runs, with the refs of its own that it fetches into and deletes again.
- Do not run a step that was held (a command that was waiting on an approval or an event). It is a piece of work like any other and gets a verdict first.
- A message that came with this run ("finish the guard and commit it") states the goal. It is carried out after the report, and only for a piece whose verdict is **resume as planned**.

## The check script

`catch-up-check.py`, beside this file, answers what a command can answer:

```bash
python3 "$CLAUDE_PLUGIN_ROOT/skills/catch-up/catch-up-check.py" <subcommand> ...
```

If `$CLAUDE_PLUGIN_ROOT` is unset, use the copy in this file's own directory. Run with no subcommand, it prints what each one reads and what it cannot see. Every subcommand ends with a `VERDICT:` line. Exit 0 means it found nothing (`gap`: away for less than the threshold), exit 1 means it found something (`gap`: away for the threshold or longer), and exit 3 means it could not tell. Exit 3 is never "nothing moved": it goes in the report as "not checked", with the reason. On any exit, read the `note` lines: they say what the command could not see, or read only in part.

## Step 1: measure the gap, and say it

```bash
python3 "$CLAUDE_PLUGIN_ROOT/skills/catch-up/catch-up-check.py" gap --repo <repo> --branch <branch> --notes <notes file>
```

Give it every repository and branch this session worked on and every notes or ledger file it kept (`--repo`, `--branch`, and `--notes` repeat). It finds this session's own transcript; pass `--transcript <file>` when you were told where it is. Tell the user its `last active`, `now`, and `away` lines before anything else: "Last active 2026-12-06 21:14 UTC, now 2026-12-28 07:05 UTC, away 21 days 9 hours 51 minutes."

- `<TIME>`, for every `--since` below, is the time on the `check from` line. That is `last active`, or, when `gap` prints `pause` lines, the start of the oldest of them: those are earlier pauses of a day or more, and nothing says anyone looked after them. If this session's notes, or an earlier report of this skill in this conversation, give the time of a catch-up made after one of them, pass that time as `--after` and the pauses that ended by then are left out.
- If it exits 3, or finds no transcript, use the other clues it printed and the dates in the conversation's own text (a tool result's date line, a CI run's time). If none gives a time, ask the user once how long it has been.
- Never go by the conversation's sense of "just now".
- **Away under 24 hours:** run Step 3's `base` for each branch, and its `pr` for each piece that has a pull request or an issue: someone can close an issue as not planned within the hour, and `base` does not see that. If every one exits 0, and `gap` printed no `note` that a branch or a notes file changed during the pause, every piece is **resume as planned**, and the report is one line that names what was not looked at: "Away 40 minutes, nothing reached origin/main, nothing happened on #12. Not looked at: related pull requests, outside systems." That line is this path's report, and Step 5's rule about the last message holds for it: if the turn then goes on with the work, its last message is that line again, followed by **Since the report:** and what was done. A held step that writes to an outside system gets Step 3 item 4's read of that system first, however short the gap. If one exits 1 or 3, or `gap` printed such a note, go on.

## Step 2: list what this session was in the middle of

From the conversation or its summary, the session's notes and ledger, and its open pull requests and branches, write one line per piece of work:

- the repository, the branch, and the base it merges into;
- the commit it stood on when the session was last active, and its pull request and issue numbers;
- the files it changes, and the paths and outside systems it relies on and does not change;
- any step that was held, with what it was waiting for.

## Step 3: read what moved, for each piece

```bash
C="$CLAUDE_PLUGIN_ROOT/skills/catch-up/catch-up-check.py"
python3 "$C" base <repo> <remote>/<base> <branch> --since <TIME, or the id of the commit the session last knew of the base>
python3 "$C" rules <repo> <remote>/<base> --since <the fork commit that base printed> <any other file or folder that holds this repository's rules>...
python3 "$C" pr <owner>/<repo> <number> --since <TIME> --head <the head commit the session last knew>
python3 "$C" related <owner>/<repo> <number> --since <TIME> <file or folder the work relies on>...
```

`base` and `rules` fetch first. Give `--since` a time or a commit's id, and never the name `<remote>/<base>`: the first command's fetch moves it, so every command after that would count from what the fetch brought and find nothing. Both refuse the name. `rules` takes the `fork` and not `<TIME>`: the session read the rules in its own checkout, and those are as old as the fork, whenever it was last active. If the branch was rebased after the session read them, the fork is newer than what it read: give the commit it read them at, or read every rule file again. Name each file or folder given to `rules` and `related` from the top of the repository, in its own case (`docs/RULES.md`, and not a full path): one that names nothing is exit 3. A `note` from `rules` that a link is not compared (it points outside the repository, leads to a place that neither commit holds, or goes on past a name that neither commit holds), or that it leads into a submodule, names rules the script could not compare: read that file where it is, and say under "Not checked" that it was not compared with the base. For a link that an `on <remote>/<base>,` note is about, item 2 below says what to read in its place. The script reads commits, and never what only a checkout has: of a link that `goes on past` a name neither commit holds (an uncommitted folder, file, or link, or a name the commit holds in another case) it cannot tell where the link leads, and the file behind it may have changed on the base. When `rules` found nothing else, it exits 3 for such a link, and its verdict counts them: the rules are then "could not tell", and never "as they were". A `note` that a link passes through another link says that the second is compared too, and needs nothing more. A `note` that counts links it does not list, one that a link's way passes through more than 40 links, a `note` from `base` that a push setting is one the script cannot read, and one that a ref named `refs/catch-up-check` is in the way, each go under "Not checked": the last names a command that deletes the ref, which is not run before the report. Run `pr` for every pull request and every issue of the piece, and `related` for each as well. Give `pr` the `--head` whenever the session knows it: without one, an open pull request whose pushes cannot be read is exit 3. A piece with no pull request and no issue gets "not checked: no pull request or issue" for those two.

Then read what no command answers:

1. **Does the failing case still fail on the base?** Run the piece's reproduction or its tests against the fetched base without touching the checkout. Make a copy of the base in a new scratch folder outside the checkout (`mktemp -d`; inside it, the copy would count as the branch's own uncommitted files), from the commit on the `base` line that `base` printed, and run them there:

   ```bash
   git init --quiet <scratch>/base &&
     git -C <scratch>/base fetch --quiet --depth 1 --update-shallow <repo> <base commit> &&
     git -C <scratch>/base checkout --quiet --detach FETCH_HEAD
   ```

   `<repo>` is the checkout's absolute path: the second command runs in the new folder, where a relative path names another place. The copy asks the checkout for that one commit by its id, and for none of its history, which also works in a shallow checkout. If the copy cannot be made (a checkout cloned with `--filter=blob:none` does not hold the contents of files it never checked out), the question goes under "Not checked", with git's message. A bug that no longer reproduces on the base is superseded, whatever the pull requests say.
2. **What do the changed rules say?** Read each file `rules` printed as `reread`, from the base (`git -C <repo> show <remote>/<base>:<path>`), and follow it from here on. A file it printed as `removed` is no longer on the base: stop following it, and say so in the report. A `reread` path that is a link prints the place it points to there, and not the rules behind it: where the link leads on the base is in the notes of `rules`. A `note` that begins `on <remote>/<base>,` says it of a link that leads elsewhere there than at the starting point (`on origin/main, CLAUDE.md leads to v2/rules.md; at the starting point it leads to v1/rules.md`): read the file at the first place with the same command, and stop following the file at the second, unless it is still among the instructions on the base: it is an instruction file by its own name (`CLAUDE.md`, `AGENTS.md`, or `CONTRIBUTING.md`, or a file under `.github` or `.claude`), it was given to `rules` as a path, or another link leads to it there (by that link's own `on <remote>/<base>,` note, or by its `is a link to` note when it has none). Such a note can be all that `rules` found: it exits 1 for a link that leads elsewhere also when no file it compared differs, and its verdict then counts those links. A link with no such note leads where it led: each link that leads elsewhere on the base has one, however many there are. The place is the one its `is a link to` note names, when that note is among those listed. When an `on <remote>/<base>,` note says that on the base the link `leads outside the repository`, leads to a place `which the commit does not hold`, or leads `through more than 40 links`, the rules behind it are not on the base to read: say so in the report, under "Not checked", and do not follow the file the link led to before, unless it is still among the instructions on the base as above. When it says that on the base the link `goes on past` a name `which is not in the commit`, where it leads there cannot be told from the commits: say so under "Not checked", and go on following the file it led to before, read from the base, when the base holds it: the link may lead there still. When it says the link `is no link` there, the path is either printed as `removed`, and is gone from the base as said above, or holds a file of its own on the base, and what `show` printed for it is the rules. When it says the link `leads into the submodule <path>, to <file> there`, the rules are that file of the submodule, named from the submodule's top as the way to it is written, and are read as a submodule's file is. A `reread` path that is a submodule fails there with `fatal: bad object`: `git -C <repo> ls-tree <remote>/<base> <path>` prints the commit the base holds it at, and its files are read in the submodule's own repository at that commit (`git -C <repo>/<path> show <commit>:<file>`), once two commands have shown that the repository is there and holds the commit: `git -C <repo>/<path> rev-parse --show-prefix` prints an empty line (where the submodule is not checked out it prints `<path>/`, and git answers there from the repository around it), and `git -C <repo>/<path> cat-file -e '<commit>^{commit}'` exits 0. Without them, `show` says only that the file `does not exist in` the commit, or `exists on disk, but not in` it, which reads as a file the submodule dropped. When either fails, the question goes under "Not checked". When both pass and `show` still fails for the file a note names, the way to it holds a `..` or passes a link inside the submodule, and is written as the link has it, which is no path `show` can read: the question goes under "Not checked" then too, and the file is not reported as one the submodule dropped.
3. **Was a decision reversed?** Read the comments and reviews `pr` listed, and anything added to the notes, the ledger, or memory since the gap began.
4. **The world outside git.** For each outside system the piece relies on or changes (a deployed service, a database, a setting or flag, a registration, a credential, a third party's API, a tracker, a chat thread, a shared document), read its present state through whatever this session can reach. One line each: read and unchanged, read and changed (how), or not checked (why).
5. **Time itself.** With the exact length of the gap, check what the passing of time alone changes: a deadline or an event the work was for; "tomorrow" and "next week" in the notes, turned into dates; a token, a certificate, a trial, or a preview that expires; a held approval that lapsed; a scheduled job that has since run; and any fact looked up before the gap (a price, a limit, a document's content), which is stale until read again.
6. **Open pull requests on the same files.** `related` reads the merged ones only. `gh pr list --repo <owner>/<repo> --state open --limit 200 --json number,title,author,files` lists the open ones with their files: look for the piece's files among them. A list of 200 rows, or a row with 100 files, was read only in part (gh asks for the first 100 files of each), and goes under "Not checked".
7. **Peers.** With `ListAgents`, if this session has it: is another session now working on the same branch or files?

## Step 4: give each piece a verdict

| Verdict | When | Say |
| --- | --- | --- |
| **superseded** | The work is already on the base, the failing case no longer fails there, or someone decided against it. | By what, with the commit or the link. |
| **resume with changes** | It is still wanted and something around it moved. | Which: a rebase is needed, a review to answer, a file someone else changed, a rule that changed, something it relies on that changed, an outside system that changed, or a date that passed. |
| **resume as planned** | Every check for it came back unchanged. | What was checked. |
| **ask** | Only the user can settle it. | The question, with a recommendation. |

A check that could not be made never counts as unchanged. A piece with one is "resume as planned" only if what was not checked cannot bear on it, and the report says what that was.

## Step 5: report, then wait

The report has these parts, in this order, and leaves out a part that is empty:

1. **Gap:** the line from Step 1.
2. **Superseded:** each piece, and by what.
3. **Changed:** each piece to resume with changes, and what changed.
4. **Rules:** each instruction file that changed, and what it now asks.
5. **Unchanged:** each piece to resume as planned.
6. **Not checked:** each source that was not read, and why.
7. **Next:** one question or one recommendation.

Then:

- Go on, without asking, with a piece whose verdict is **resume as planned**.
- For every other piece, stop and wait for the user. "Superseded" is a finding: do not delete the branch, close the pull request, or rebase.
- The session's own notes may now record the verdicts, in a new section at their end with today's date. Every line already in the notes stays as it was written: the new section names each piece of the old plan and gives its verdict.

The user may be shown only the last message of a turn. If this turn does anything after the report (it records the verdicts in the notes, or goes on with a piece), its last message is the report again, every part of it, followed by one more part, **Since the report:**, with what was done.

## Common mistakes

| Mistake | What happens |
| --- | --- |
| Going on as the notes say because the user said "finish it" | The second half of a fix is committed for a bug someone else closed last week. |
| Reading `git status` and `git log` and calling the checkout current | Neither sees the remote. Only a fetch does, and `base` makes one. |
| Switching the checkout to the base to run the tests | Uncommitted work is in the way, or gets carried along. Copy the base into a scratch folder outside the checkout. |
| Taking `last active` as the time when `pause` lines are listed | Two days are checked, and the eight weeks before them are skipped. `check from` is the time. |
| Reporting a source that could not be read as unchanged | The one thing that moved is the one nobody looked at. |
| Running the command that was waiting for approval, now that the user is back | It overwrites what changed in the meantime. A held step gets a verdict first. |
| Ending the turn on a short note that says the report is above | The one message the user is shown has no verdict in it. The last message is the report. |
