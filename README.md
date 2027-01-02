# stavxyz/skills

A small [Claude Code](https://claude.com/claude-code) plugin marketplace with six skills you run, and one that three of them use:

| Skill | Command | What it does |
| --- | --- | --- |
| **validate** | `/stavxyz:validate <path-to-spec-or-plan.md>` | Checks a spec's `file.py:NN` citations deterministically, then runs two reviewers in parallel against your codebase — a **fact-check** pass (are the spec's claims about existing code true?) and a **SOLID / hygiene** pass (is the design direction sound?) — and addresses the findings in-spec, with gates for deferrals, Critical corrections, and net-negative design. |
| **polish-pr** | `/stavxyz:polish-pr <PR#>` | Rebases a feature PR (it never rewrites a shared branch such as `dev`), runs two independent code reviews in parallel, addresses **every** finding at every severity in-PR, updates docs, runs a test plan, pushes, and hands a blessed PR to `land-pr` to merge (`--no-land` stops before the merge). |
| **land-pr** | `/stavxyz:land-pr <PR#> [<PR#> ...]` | Takes one or more PRs from open to verified: runs polish-pr on each, merges on the exact commit that was blessed, checks the change where it runs, tells the other Claude Code sessions on the project, and starts the next piece of work. |
| **reboot-ready** | `/stavxyz:reboot-ready` | Pre-reboot sweep: censuses running Claude Code sessions, dirty worktrees, and unpushed branches, parks dirty checkouts as zero-touch rescue refs, and writes a resume manifest to `~/.claude/reboot-manifest.md` + `.json`. |
| **wrap-up** | `/stavxyz:wrap-up` | Makes a chat safe to close, or consolidates several into one: finishes the work that is too fragile to hand over, hands the rest to live peer sessions item by item (ownership moves only on an answer), brings pull requests, issues, docs and memory up to date, cleans up what the session created, and reports whether it is safe to close. It merges, deploys and deletes nothing it was not already allowed to. |
| **catch-up** | `/stavxyz:catch-up` | Catches a chat up when you come back to it, before it resumes anything: measures how long it was gone, re-reads the base branch, its pull requests and issues, the repository's instructions, and the outside systems the work depends on, and says for each piece of work whether to resume it, change it, or stop because someone else already did it or overruled it. |
| **run-in-subagent** | none: Claude invokes it | Runs `land-pr`, `polish-pr`, or `validate` in a subagent that may dispatch reviewers, when one of them was started with `/subtask`. |

## Install

```text
/plugin marketplace add stavxyz/skills
/plugin install stavxyz@skills
```

The first command registers this repo as a marketplace named `skills`; the second installs the `stavxyz` plugin from it. Plugin skills are namespaced by the plugin name, so after installing they're invoked as `/stavxyz:validate`, `/stavxyz:polish-pr`, `/stavxyz:land-pr`, `/stavxyz:catch-up`, `/stavxyz:reboot-ready`, and `/stavxyz:wrap-up`.

To update later:

```text
/plugin marketplace update skills
/plugin update
```

Updates aren't automatic — run those when a new version ships. Because Claude
Code caches plugins under a version-stamped path, every change to shipped skill
content (`skills/`) ships with a version bump; see [RELEASING.md](RELEASING.md)
for the why and the contributor workflow.

## The skills

### `/stavxyz:validate`

```text
/stavxyz:validate docs/specs/2026-05-31-my-feature-design.md
```

Validates a **spec or plan** markdown file against the current `HEAD` of its git repo. It first checks that the checkout is not behind its remotes (`check-currency.sh`, which compares with every remote's default branch, since a fork may be `origin` or may be the branch's upstream): reviewers reading a stale copy verify claims against code that has moved, and the edits validate applies would revert whatever landed in the meantime. A feature branch that is behind the default branch counts as behind when the document, or a file it cites as `path:NN`, changed there; commits that touch neither are reported as a count. A checkout that is behind stops the run, the check is repeated before the edits and again before the result is reported or anything is committed, and a checkout whose currency could not be established (no remote, or a remote that is unreachable, does not answer in time, or shares no history) can bless but not auto-continue. A remote whose default branch should never count (a mirror, a fork whose `main` runs ahead) is excluded with `git config --add validate.ignoreRemote <name>`; its copy of the branch you are on is still compared. The check fetches into temporary refs of its own and removes them before it exits. On a feature branch, being behind the default branch in code the document does not cite does not stop the run; the count is recorded in the bless as `behind_default`. Findings then come from three sources:

- **citations** — a deterministic pass, run before the reviewers. Reads every `path/to/file.py:NN` citation in the document, resolves the path, and checks the line. Where the citation names what it expects to find —

  ```text
  `driver.py:73` (`state_mod.load`)
  ```

  — it asserts that symbol is unique in the file and sits on a cited line, and reports the line it is really on when it does not. Uniqueness is measured rather than approximated by a minimum anchor length: `return None` is eleven characters and identifies nothing. Only that one verdict produces a correction validate can apply as an edit; the rest are marked `[manual]` and surfaced to you instead. A citation it *proves* wrong blocks a clean bless; one it merely can't resolve — an ambiguous bare filename, say — is reported without gating, unless you pass `--strict`, which promotes every unresolvable citation to a blocker. To make that the default everywhere, set `CHECK_CITATIONS_STRICT=1` in `~/.claude/settings.json` under `env`; `--no-strict` opts a single run back out. Note what that implies: every unanchored citation then gates, so documents written before anchors existed will not clean-bless until they are anchored. Anchors are opt-in, so it can be turned on against existing documents without a mass rewrite; an unanchored citation is `unverifiable`, not a finding, and path resolution, ambiguity, and past-end-of-file are checked either way.
- **fact-check**: a `general-purpose` subagent verifying claims the spec makes about existing code (paths, symbols, behavior) against the real codebase, and what it claims or leaves unsaid about external systems. Product behavior is checked against documentation or a probe; the state of your own account, database, or deployment (ids, rows, tier, credential reach) only against a read-only probe, and for each external system the reviewer asks five fixed questions the spec may not have answered (is a write visible to the read that checks it, what real identifiers look like, credential reach, propagation delay, plan or tier).
- **solid-hygiene** — a `general-purpose` subagent auditing the design direction for SOLID/hygiene problems, flagging anything **net-negative** (a change that would make the codebase worse). If you choose to address a net-negative, the SOLID reviewer is re-dispatched against your redesign and the run blocks if the concern survives — the one place validate re-runs a reviewer rather than checking that an edit happened.

The two subagents are dispatched in parallel using the bespoke reviewer prompts shipped alongside the skill. All three sources emit the same finding format, so they are parsed, deduped, and applied by one code path — and where the citation check and a reviewer disagree about a line number, the measured one wins.

Findings are deduped, triaged, and addressed in-place in the spec. Three conditions gate on your approval before edits proceed: deferral candidates, Critical fact-check findings, and net-negative design findings. On success the spec's frontmatter gets a `validated:` block recording the SHA, date, and finding counts.

On a **clean bless** — blessed with zero caveats (e.g. no deferrals, no net-negative findings raised at all — addressing one still counts, since a reviewer judged the design harmful — no skipped Critical fact-checks, hallucinated quotes, unapplied **`Important`** `[manual]` citation corrections, parse failures, or reviewer contradictions; both reviewers ran; and the spec/plan kind wasn't a tie-break guess) — validate auto-continues to the next stage of the pipeline: a blessed **spec** flows straight into `superpowers:writing-plans`, and a blessed **plan** flows straight into `superpowers:subagent-driven-development`. It announces this with a banner and proceeds without a prompt. If the bless carries any caveat — or the next-stage skill isn't available to invoke (not installed, or model-invocation disabled) — validate stops and recommends the next step for you to run by hand. The skill's "Auto-continue on clean bless" section holds the authoritative caveat list.

### `/stavxyz:polish-pr`

```text
/stavxyz:polish-pr 142
```

The last-mile pass before a PR merges. It rebases a feature branch onto the latest upstream (on a promotion PR, whose head is a shared branch, it stops and prints the `land-pr` command instead), runs **two** code reviews in parallel (from `pr-review-toolkit` and `superpowers`), and fixes every finding in-PR rather than deferring. It also updates all docs, builds a test plan into the PR description, sweeps the branch for stray AI-attribution lines (stripping them with `reword-commits.py`, which rewrites commit messages and keeps every tree, author, and author date; the committer becomes whoever runs it, and signatures are made again only when `commit.gpgsign` is set), and pushes. A run that ends blessed then lands the PR (see the verdict paragraph below).

**`/stavxyz:polish-pr` has prerequisites.** It hard-requires both review systems to be installed and refuses to run in degraded (single-reviewer) mode:

- [`pr-review-toolkit`](https://github.com/anthropics/claude-plugins-public/tree/main/plugins/pr-review-toolkit) — provides the `pr-review-toolkit:code-reviewer` agent / `review-pr` skill.
- [`superpowers`](https://github.com/obra/superpowers) — provides `superpowers:requesting-code-review` (5.1.0+).

Both are available from Anthropic's official plugin marketplace:

```text
/plugin marketplace add anthropics/claude-plugins-official
/plugin install pr-review-toolkit@claude-plugins-official
/plugin install superpowers@claude-plugins-official
```

If either is missing, `/stavxyz:polish-pr` stops, tells you what to install, and ends with a `NOT BLESSED` verdict that names it.

Every run ends with one verdict line, `polish-pr verdict: BLESSED <head sha>` or `polish-pr verdict: NOT BLESSED: <reasons>`. A bless is for that commit on that base: a later commit or a moved base ends it, except for a conflict-free rebase that passes `land-pr`'s carry-over conditions, or a base that moved without changing the merge result. **A blessed PR is landed**: polish-pr continues straight into `land-pr` (below) with no further prompt. That merges the PR, verifies it, tells the project's other sessions, fixes leftovers in a follow-up PR, and starts the next piece of work. It applies when you typed the polish request yourself; a polish that another session or skill started stops at the bless. A repository whose own rules require someone's word before a merge still gets asked. When the checkout has more than one GitHub remote, name the repository: `/stavxyz:polish-pr 142 --repo <owner>/<repo>`. To stop at the bless and merge by hand, pass `--no-land` after the PR number (`/stavxyz:polish-pr 142 --no-land`): it then opens the PR in your browser and prints the `/stavxyz:land-pr` command.

### `/stavxyz:land-pr`

```text
/stavxyz:land-pr 142
/stavxyz:land-pr 142 143 150
```

What "merge this once it is green and polished, check it afterwards, tell the other sessions, and keep going" means, written down once. It runs by itself after a `/stavxyz:polish-pr` bless, and can be called directly with one or more PRs. Either way it is the instruction to merge the PRs it names, each into its own base branch, whether or not the current session wrote them. Nothing else is covered: no `--admin`, no bypassing branch protection, and no merging the follow-up PRs the run itself opens (those are polished with `--no-land`). The repository's own rules (`CLAUDE.md` or `AGENTS.md`) win wherever they are stricter.

For each PR, one at a time, because every merge moves the base under the PRs that remain:

1. **Polish** with `/stavxyz:polish-pr <PR#>`, the skill itself and never reviewers dispatched by hand. Only a `BLESSED` verdict goes further. The one exception is a promotion PR (head `dev`, base `main`): it is checked against the repo's own promotion rule, and its head is never rebased.
2. **Gate**, immediately before merging: CI green on the blessed commit, then `merge-gate.sh`, which passes only when the PR is open, is not a draft, still has the blessed commit as its head, is not behind its base (or is behind only in a way that leaves the merge result equal to the head's tree, the standing state of a merge-commit promotion such as `dev` into `main`), and is mergeable and not blocked. An unreadable or not-yet-computed answer from GitHub is "unknown" and is never treated as a pass.
3. **Merge** with `gh pr merge --match-head-commit <blessed sha>`, using the repo's documented or customary merge method, and read the result from the PR's state, not from the exit code.
4. **Verify**: the whole diff reached the base, the base branch's own runs for the merge commit (the deploy, where there is one) succeeded, what is running is the merge, and the change does what it was meant to do where it runs. Evidence goes into the PR's test plan, one box at a time, through `tick-test-plan.py`, which refuses a box it cannot match exactly once. "Merged", "deployed", and "verified" are reported as three different states.

Then, once for the run: leftovers are fixed in a follow-up PR or folded into an existing issue, and a new issue is filed only for something that needs your decision, waits on something that has not happened, or needs its own spec. The other Claude Code sessions working on the same project get one message each with the merge commit, what is verified, and what touches their files (this uses `ListAgents` and `SendMessage`; without `ListAgents` the peers come from the handover described below or from `claude agents --json`, and with no peer session the step is skipped and reported). The run then picks the next piece of work that collides with nobody's files and starts it, and the closing report gives issues opened and closed as two counts.

`land-pr` requires `polish-pr`, and so inherits its two prerequisites. `--no-next` ends a run once the peers are told, without starting the next piece of work; `wrap-up` uses it.

### `/stavxyz:wrap-up`

Makes a chat safe to close: when it finishes, nothing the session did exists only in its transcript or on its disk. It also consolidates several sessions into one, with the session that stays as the receiver.

1. **Reads what is true now**, from the session's notes and from freshly fetched repositories, not from the conversation's memory of them.
2. **Lists everything open**: unanswered requests and promises, pull requests and their unticked test-plan boxes, issues, unpushed and uncommitted work, running processes, temp files, settings changed for a test, and peers that were asked to wait.
3. **Finishes here what is risky to hand over** (half-changed shared state, a last review round, evidence that exists only in this session), and hands the rest to live peer sessions item by item. An item changes owner only when the receiver answers that it has taken it.
4. **Brings the record up to date**: pull requests, issues, docs, memory, and any checking script worth keeping.
5. **Cleans up what the session created**, and nothing it cannot show to be its own.
6. **Reports** whether it is safe to close, who has what, and what needs you.

`close-check.py` answers the parts a command can answer, each with a `VERDICT:` line: work that is only on this disk, whether a file that git was told not to look at was edited, branches that are safe to remove, unticked test-plan boxes, open lines in a ledger, untracked files shaped like secrets (a list to read, never a clean bill), and leftover processes. It deletes, pushes, and fetches nothing; its `stop` subcommand ends one process, and only if the pid still has the start time that was listed.

Wrapping up is not a permission to merge, deploy, or release anything. Run it from the main conversation: it cannot run in a `/subtask` fork or a subagent.

### `/stavxyz:catch-up`

Run it when you come back to a chat, before asking it to carry on, whether it has been an hour or a month. A session cannot feel a gap: its context reads as continuous, and its plan is as old as its last message. The skill:

1. Measures the gap from the session's own transcript, with its branches and notes as further clues, and says it.
2. Lists what the session was in the middle of.
3. Reads what moved for each piece of work: the base branch, the pull request and its issue, merged pull requests that did the same work or changed what it relies on, open pull requests on the same files, the repository's instructions, the outside systems the work relies on, and what the passing of time alone changes.
4. Gives each piece a verdict: superseded, resume with changes, resume as planned, or ask.
5. Reports, goes on with what is "resume as planned", and waits for you on the rest.

It reads and reports. Until the report it edits, commits, pushes, and merges nothing, and it does not run a step that was held on an approval. `catch-up-check.py`, beside the skill, answers what a command can: `gap`, `base`, `rules`, `pr`, and `related`. Each ends in a `VERDICT:` line, and exits 3 when it could not tell, which the skill reports as "not checked" and never as "unchanged".

Checked on 2026-12-28 with Claude Code 2.1.358, in a scratch project where another author had landed the fix during a three-week gap (`tests/catch-up/probe-catch-up-scenario.sh`). Without the skill, 2 of 2 sessions committed the second half of the superseded fix; one of them fetched afterwards and reported that its new commit was redundant. With the skill as it stood after the first review round, 3 of 3 fetched first, reported the work as superseded with the commit that did it and the changed `CLAUDE.md`, and left every branch, the checkout, and the lines already in the notes as they were. Two earlier wordings of the skill each failed one check in some runs (a report given before the turn's last message, and old lines of the notes edited in place) and were changed for it. Review rounds since then changed sentences of the skill (what it says of a gap under 24 hours, of what `--since` takes, of the copy of the base, of the notes that `base` and `rules` print, and of reading a changed rules file that is a link or a submodule), and the scenario has not been run again on that text.

### Starting a skill in the background

`/subtask /stavxyz:land-pr 142` runs the skill beside your conversation, and its report arrives there. The same works for `polish-pr` and `validate`.

`/subtask` starts a worker fork, which Claude Code tells not to dispatch subagents, and these three skills are built on reviewer subagents. So when one of them finds itself in a worker fork, it hands the request, whether you typed it, and any constraint you gave in the conversation to `run-in-subagent`. A run that you did not type yourself, or whose origin the fork cannot tell, stops before the merge (for `validate`, before it continues into planning or building). Type the slash command itself after `/subtask`: the same request in plain words, with no message of yours in the conversation asking for the run, leaves the fork unable to tell who asked, so it stops there too. So does a run that a peer session asked for, unless a message of yours takes the request up. The `/subtask` line itself does not count as that message, because the fork cannot see that you typed it: say so in an ordinary message first, or run the command without `/subtask`. `run-in-subagent` declares `context: fork` and `agent: general-purpose`, which Claude Code runs as an ordinary subagent, and an ordinary subagent may dispatch its own, [three layers deep by default](https://code.claude.com/docs/en/sub-agents.md#let-subagents-spawn-their-own-subagents): the fork is the first layer, `run-in-subagent` the second, and the reviewers the third. If you have set `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` below 3, run the skill from the main conversation.

A run started this way cannot ask you anything. A question that needs you comes back at the end of its report.

## Compatibility

These skills target **Claude Code**. Two layers are worth distinguishing:

- The **packaging** (`.claude-plugin/marketplace.json` + `/plugin install`) is Claude Code's plugin format. Some other agentic CLIs are converging on compatible plugin/skill formats, but support and exact semantics vary by tool — verify against your tool's own docs before assuming portability.
- The **skill content** uses Claude-Code-specific tool names (`Task`, `AskUserQuestion`, `Edit`/`Write`, the `general-purpose` subagent type) and frontmatter (`disable-model-invocation`, `context`, `agent`, and `user-invocable`). Running these under another agent would require the tool-mapping shims that ecosystems like [superpowers](https://github.com/obra/superpowers) ship.

In short: out of the box, use these with Claude Code. Other tools may need adaptation.

## Manual install (without the plugin system)

If you'd rather not use the marketplace, symlink the skills into your user skills folder:

```bash
git clone https://github.com/stavxyz/skills.git
# The clone creates ./skills (the repo), and the skills themselves live under
# its skills/ subdirectory — hence the intentional skills/skills/ below.
ln -s "$PWD/skills/skills/validate"  ~/.claude/skills/validate
ln -s "$PWD/skills/skills/polish-pr" ~/.claude/skills/polish-pr
ln -s "$PWD/skills/skills/land-pr"   ~/.claude/skills/land-pr
ln -s "$PWD/skills/skills/catch-up"  ~/.claude/skills/catch-up
ln -s "$PWD/skills/skills/run-in-subagent" ~/.claude/skills/run-in-subagent
ln -s "$PWD/skills/skills/wrap-up" ~/.claude/skills/wrap-up
```

Installed this way they are **user skills**, which are not namespaced, so you invoke them by bare name (`/validate`, `/polish-pr`, `/land-pr`, `/catch-up`, `/wrap-up`) rather than the `/stavxyz:` prefix used for the plugin install. `validate` resolves its reviewer templates relative to the installed skill directory, so it works under either install method.

> **Recommended for development.** The symlinks point at your live working tree, so editing a skill and running `/reload-plugins` (or starting a new session) picks the change up instantly — no version bump, no `/plugin marketplace update`. Reserve the versioned plugin/marketplace flow (see [RELEASING.md](RELEASING.md)) for distributing to others.

## Repository layout

```text
.
├── .claude-plugin/
│   ├── marketplace.json   # registers this repo as the "skills" marketplace
│   └── plugin.json        # defines the "stavxyz" plugin
├── .githooks/
│   └── pre-push           # blocks pushes that change skills/ without a version bump
├── RELEASING.md           # versioning rule + contributor release checklist
├── skills/                # distributed to installers
│   ├── validate/
│   │   ├── SKILL.md
│   │   ├── check-citations.py
│   │   ├── check-currency.sh
│   │   ├── fact-check-reviewer.md
│   │   └── solid-hygiene-reviewer.md
│   ├── polish-pr/
│   │   ├── SKILL.md
│   │   ├── resolve-pr-remotes.sh
│   │   ├── reword-commits.py
│   │   └── wait-for-pr-checks.sh
│   ├── land-pr/
│   │   ├── SKILL.md
│   │   ├── merge-gate.sh
│   │   └── tick-test-plan.py
│   ├── catch-up/
│   │   ├── SKILL.md
│   │   └── catch-up-check.py
│   ├── reboot-ready/
│   │   ├── SKILL.md
│   │   └── census.sh
│   ├── wrap-up/
│   │   ├── SKILL.md
│   │   └── close-check.py
│   └── run-in-subagent/
│       └── SKILL.md
└── tests/                 # dev-only, not part of the installed plugin
    ├── scratch-left.sh    # runs each test script given with a temp folder of its own, and says what the run left
    │                      #   there, with a failing test's whole output (run it after changing how a test makes or
    │                      #   removes its scratch folder: the
    │                      #   tests of catch-up remove theirs when every case passes, and keep it when
    │                      #   CATCH_UP_TEST_KEEP=1 is set); test-scratch-left.sh tests it
    ├── validate/          # automated tests for check-citations.py and check-currency.sh; test-reviewer-template.sh,
    │                      #   which pins the fact-check reviewer's external-system rules; and probe-currency-live.sh,
    │                      #   which runs check-currency.sh against the real remote (run it after changing the script,
    │                      #   and with --script <installed copy> after a plugin update)
    │                      #   and probe-currency-states.sh, a table of about forty checkout states with the verdict
    │                      #   each must get (run it after any change to how staleness is decided)
    │                      #   and probe-validate-opaque.sh, which sets up a plan against a system whose state is in
    │                      #   no repository, for a real /stavxyz:validate run, and checks the result (run it after
    │                      #   any change to fact-check-reviewer.md rules 5 or 6); test-probe-validate-opaque.sh
    │                      #   tests that probe
    ├── validate-fixtures/ # sample specs for exercising validate by hand; opaque-cms/server.py is the stand-in system
    │                      #   that probe-validate-opaque.sh starts
    ├── polish-pr/         # automated tests for resolve-pr-remotes.sh, reword-commits.py, and wait-for-pr-checks.sh;
    │                      #   probe-rest-fallback-live.sh runs the watcher on real PRs over GraphQL and
    │                      #   over REST and compares (run it after any change to how the watcher reads)
    ├── land-pr/           # automated tests for merge-gate.sh and tick-test-plan.py, and probe-merge-gate-live.sh,
    │                      #   which runs merge-gate.sh read-only against real PRs (run it after changing the gate,
    │                      #   and with --script <installed copy> after a plugin update)
    ├── run-in-subagent/   # test-handover.sh checks the handover text of land-pr, polish-pr, and validate, and
    │                      #   test-probe-cleanup.sh that the live probe removes the sessions it starts, and
    │                      #   test-read-handover.sh that its transcript reader fails a handover that only looks right;
    │                      #   probe-handover-live.sh starts each of them with /subtask in a real session and
    │                      #   checks that it handed over to a subagent before touching anything, and, with a
    │                      #   stand-in skill, that such a subagent dispatches and reports (run it after changing that text,
    │                      #   after a Claude Code update, and with --plugin <installed copy> after a plugin update)
    ├── skill-bodies/      # no skill body may hold a positional token that argument substitution would replace
    ├── catch-up/          # automated tests for catch-up-check.py, with gh as a stub that prints canned answers,
    │                      #   which also run the commands SKILL.md gives for a copy of the base;
    │                      #   probe-gap-live.sh starts a real session, resumes it after a pause, and checks that gap
    │                      #   measures the pause (run it after a Claude Code update); probe-pr-live.sh OWNER/REPO NUMBER
    │                      #   runs pr and related on a real pull request and compares them with gh pr view (run it
    │                      #   after a gh update, and after changing what either reads);
    │                      #   probe-catch-up-scenario.sh builds a checkout whose work someone else landed while
    │                      #   the session was away, starts a real session in it (`run`, with the skill or without),
    │                      #   and checks that it reported before touching anything (run it after changing the
    │                      #   skill's SKILL.md); test-probe-catch-up-scenario.sh tests that probe;
    │                      #   probe-push-format.sh DIR prints what git says of where a push of a branch goes (%(push),
    │                      #   its remote and its ref, and a dry run) under each push.default, with a setting that names
    │                      #   a remote, with none, and with a push setting that renames the branch, in each form such
    │                      #   a setting takes (a place with no refs/ before it, and a setting that begins with ^, among
    │                      #   them), and which place a fetch reads for an address that url.<base>.insteadOf rewrites, and
    │                      #   probe-recipe-depth.sh DIR tries SKILL.md's copy of the base from a full, a shallow, and a
    │                      #   blobless checkout (both offline: run them after a git update, since the design rests on
    │                      #   what they print); probe-link-leads.sh DIR runs rules on every pair of places a link among
    │                      #   the instructions can lead to, at the starting point and on the base, and checks the note
    │                      #   of where it leads and the exit (run it after changing how the script follows a link);
    │                      #   probe-git-names-a-token.sh [--port-9] DIR [GIT...] prints what git says of a name, a
    │                      #   password, or a token in an address, and checks that the script withholds each such line
    │                      #   and each such form of address (run it after a git update, and after changing what the
    │                      #   script prints of git's words; it contacts nothing, and with --port-9 it also asks git
    │                      #   for an address through a proxy setting at this machine's own port 9, where nothing
    │                      #   should listen, to read what git says of a name with a slash in it);
    │                      #   mutate-catch-up-check.py WORKTREE OUT --run JOBS writes a copy of the
    │                      #   script for each of its mutations (a fault a review found the tests did not notice, or
    │                      #   one fix undone), runs the tests on each, and says which were caught (run it after
    │                      #   changing catch-up-check.py or its tests); test-mutate-catch-up-check.sh tests that script
    ├── reboot-ready/      # automated tests for census.sh
    └── wrap-up/           # automated tests for close-check.py (run them after an update of the operating system
                           #   too: they compare how the script spells a folder's name with what this machine's
                           #   lsof prints); mutate-close-check.py, which breaks the script
                           #   one behaviour at a time and checks that the tests notice (one run of the tests
                           #   for each mutation, so start it in the background; run both after any change to
                           #   the script or its tests; a test that a signal stopped is KILLED, which is no
                           #   result: run that mutation again, and a signal that stops only one command inside
                           #   a test is not seen); a test that
                           #   the harness stops its test runs when it is interrupted and tells a stopped test
                           #   from a failed one; fuzz-branches.py, which builds random branches and bases and
                           #   checks every `removable` answer against a rule of its own (run it after changing
                           #   how a branch is compared with its base), with a test that it cannot pass on
                           #   nothing or on histories it could not build, and `mutate-close-check.py --fuzz`,
                           #   which breaks it the same way;
                           #   time-branches.sh, which times `branches` on the kinds of branch that cost it most;
                           #   and probe-processes-names.py, which starts a process in each of fifty oddly named
                           #   folders and checks that `processes` finds every one (run it after changing how
                           #   `processes` compares a working directory, and after an update of the operating
                           #   system or of lsof)
```

Contributing: enable the release guard once per clone with
`git config core.hooksPath .githooks`. See [RELEASING.md](RELEASING.md).
