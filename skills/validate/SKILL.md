---
name: validate
description: Validate a spec or plan (a markdown design or implementation-plan
  doc) against the current codebase before building. Runs two reviewers in
  parallel — a fact-check pass (are the doc's claims about existing code true?)
  and a SOLID/hygiene pass (is the design direction sound?) — addresses the
  findings in-place, and on a clean, caveat-free bless auto-continues a spec to
  writing-plans and a plan to subagent-driven-development. Use when the user has
  a spec or plan and says things like "validate this spec," "check my plan
  against the codebase," "fact-check this design doc," or "review my plan before
  I build." Operates on .md spec/plan files (e.g. under docs/superpowers/specs/
  or docs/superpowers/plans/). Not for validating data, forms, schemas, or code
  output — only design specs and implementation plans.
disable-model-invocation: false
---

Validate the spec or plan at $ARGUMENTS.

This skill runs polish-pr-style multi-reviewer validation. Two reviewers run in parallel, fact-check (claims about existing code, and what the document claims or leaves unsaid about external systems) and SOLID/hygiene (design direction), with bespoke prompt templates inside this skill folder. Findings are addressed in-spec by default. Three gating conditions trigger user approval before edits proceed: (1) deferral candidates, (2) Critical fact-check findings (per-finding confirmation), (3) SOLID `net-negative` findings.

The canonical severity list is `Critical / Important / Medium / Low / Nitpick`. The reviewer prompts emit findings at exactly these levels; this workflow's parser expects exactly these levels. Adding or renaming a level is a coordinated change across all three files in this skill folder.

## Tuning constants

Adjust these after inaugural runs reveal real-world thresholds:

- `OVERLOAD_CRITICAL_IMPORTANT = 25` — if combined Critical+Important findings exceed this, abort before edits and report "spec drifted significantly."
- `OVERLOAD_TOTAL = 100` — same abort condition, total finding count.
- `DEDUPE_SIMILARITY = 0.8` — Levenshtein-style similarity threshold for treating two findings at the same location as duplicates. Above threshold = duplicate (keep more specific); below = independent.

Note: **`source: citations` findings do NOT count toward `CI_COUNT`.** Every broken citation is emitted at `Important`, and one module renamed across a large spec can produce thirty of them — enough on its own to trip `OVERLOAD_CRITICAL_IMPORTANT` and abort the run with "spec drifted significantly … consider rebasing the spec via brainstorming." That is the wrong prescription for thirty mechanical one-line corrections, which are precisely what this pass exists to make cheap. Count them in `TOTAL_COUNT` and report them in full; just exclude them from the Critical+Important abort trigger.

Note: the reviewer templates' **repeated-pattern sweep** (see `fact-check-reviewer.md` / `solid-hygiene-reviewer.md`) deliberately emits one finding per location for a recurring anti-pattern, so a single systemic root cause can legitimately raise the counts above. Tripping the overload abort on such a pattern is defensible (a pattern at many sites *is* significant drift), but re-tune both `OVERLOAD_*` constants once real runs show how often the sweep pushes one genuine root cause past the threshold.

## Preconditions

**In a worker fork, hand the run over first.** The two reviewers are subagents, and a worker fork is told not to dispatch any. The sign is in your own context: a `<fork-boilerplate>` block saying "Do NOT spawn subagents with the Agent tool" (`/subtask /stavxyz:validate <path>` starts a session like that). If there is one, obey it, and do not stop either: invoke `stavxyz:run-in-subagent` through the Skill tool (`run-in-subagent` under a symlink install). It runs this skill in an ordinary subagent, which may dispatch. The handover is described once, in `land-pr`'s SKILL.md (`$CLAUDE_PLUGIN_ROOT/skills/land-pr/SKILL.md`, or the `land-pr` directory beside this one when that variable is unset, as it is under a symlink install): read that file, do not invoke `land-pr`. Give `run-in-subagent` the arguments that its section "Precondition: hand the run over when this is a worker fork" describes, with `stavxyz:validate <the document's absolute path>` as the first line. Then do what that section says comes after the handover: say in one line that the run was handed over, and stop, and if you are later given the run's report, answer with it word for word.

If there is no such block and the Agent tool is missing all the same, this session is a subagent at its nesting limit, and no reviewer can be dispatched from it. Stop, and say that `/stavxyz:validate` has to be run from the main conversation.

Otherwise, verify in order, exiting on the first failure:

1. `$ARGUMENTS` resolves to an existing file. Run `ls "$ARGUMENTS"` via Bash. If exit code is non-zero, report `⛔ validate: <path> does not exist.` and exit.
2. The path ends in `.md`. If not, report `⛔ validate: <path> is not a markdown file.` and exit.
3. The file's directory (or its nearest ancestor that is a git repo) is a git repository. Run `git -C "$(dirname "$ARGUMENTS")" rev-parse HEAD` via Bash and capture the SHA as `HEAD_SHA`. If the command fails, report `⛔ validate: not in a git repository (cannot fact-check against HEAD).` and exit.
4. Both reviewer template files exist alongside this `SKILL.md`. First resolve the skill directory into `SKILL_DIR`, supporting either install method:
   - **Plugin install:** if the `$CLAUDE_PLUGIN_ROOT` environment variable is set, `SKILL_DIR="$CLAUDE_PLUGIN_ROOT/skills/validate"`.
   - **Manual install:** otherwise `SKILL_DIR` is the directory containing this `SKILL.md` (e.g. `~/.claude/skills/validate` when symlinked into the user skills folder).

   Then run `ls "$SKILL_DIR/fact-check-reviewer.md" "$SKILL_DIR/solid-hygiene-reviewer.md" "$SKILL_DIR/check-citations.py" "$SKILL_DIR/check-currency.sh"` via Bash. If any is missing, report `⛔ validate: <filename> missing from skill folder. Reinstall the skill or restore from version control.` and exit.

   `check-citations.py` is hard-stopped alongside the templates on purpose. A missing deterministic check that merely warns would be skipped silently, and a citation check that runs on some invocations and not others is worse than none — the frontmatter bless would then mean two different things depending on what happened to be installed.
5. Capture `REPO_ROOT` via `git -C "$(dirname "$ARGUMENTS")" rev-parse --show-toplevel`.
6. **Base currency.** The reviewers read this working copy, and the edits below are applied to it. If it is behind its remote, the reviewers verify claims against code that is no longer current, and the edits revert whatever landed on the remote in the meantime. Run:

   ```bash
   bash "$SKILL_DIR/check-currency.sh" "$ARGUMENTS"
   ```

   - Exit `0` (`CURRENT`): continue. A `note:` line (a feature branch behind the default branch, with the document and the files it cites unchanged there) goes in the final report.
   - Exit `1` (`STALE`): report `⛔ validate: this checkout is out of date.` followed by the script's reasons, tell the operator to pull or rebase and re-run, and exit. One case is the other way round: when this checkout amended or rebased the branch after pushing it, pulling would merge the old commits back in. The reason then lists the commits the remote holds that this checkout lacks, with their authors, and prints a push command. Use that command only when every listed commit is this checkout's own earlier push; it deletes them from the remote. If any of them is someone else's, pull or rebase. The author does not settle it: another session of the same operator commits under the same name, so the dates and subjects matter too. On a default branch, on a remote whose default branch could not be found, or for a branch or remote name that is not safe to paste, no command is printed: relay the reason and leave the choice to the operator. Never run that push yourself: only the operator can say the listed commits were this checkout's own, so relay the reason whole, list included. Then re-run. Do not dispatch reviewers.
   - Exit `2` (`UNVERIFIED`): currency could not be established. (A remote that should never count, such as a mirror or an unrelated project, is excluded with `git config --add validate.ignoreRemote <name>`; say so to the operator when the reason names a remote.) There is no remote, a fetch failed, a remote's default branch could not be found, there is no common history, the document may have been moved and rewritten beyond what git recognizes as a rename, or the files it cites could not be listed (`python3` or `check-citations.py` did not run). The script prints which. Continue, set `CURRENCY_UNVERIFIED=1`, and say so in the final report. It is a caveat on the bless (see "Define clean bless"), never a pass.
   - Exit `3`, or any other exit code: report the script's message and exit.
   - The Bash call timing out (a fetch waiting on a network or an approval nobody answered): treat as exit `2`.

   Give each of the three calls a Bash timeout of 120 seconds. The script limits every network call to 25 seconds and compares every remote before it prints, so its own verdict normally arrives well inside that. It fetches into refs of its own under `refs/check-currency/` and deletes them before it exits; it changes nothing else in the repository.

   Commits BEHIND is what the script measures. Commits ahead of the remote, a clean `git status -sb`, and the mtime check below all look like currency checks and detect none of this: a file that is stale because nobody pulled has not been touched.

## Detect kind

Apply heuristics in order; the first match wins. Frontmatter is authoritative — do not second-guess based on path or content if frontmatter says one thing.

1. **Frontmatter.** Read the first ~20 lines of the file. If the YAML frontmatter (between two `---` lines) has a `type:` field set to `spec` or `plan`, set `KIND` to that value and stop.
2. **Path.** If the file path includes `docs/superpowers/specs/` (case-sensitive), set `KIND = spec`. If it includes `docs/superpowers/plans/`, set `KIND = plan`.
3. **Content shape.** Read the file. If it contains the regex `^### Task \d+:` (a numbered Task heading), set `KIND = plan`. Otherwise, if it contains any of `## Architecture`, `## Components`, `## Data flow`, set `KIND = spec`.
4. **Tie-break.** If none of the above match, call AskUserQuestion: question = "Couldn't auto-detect whether `<path>` is a spec or a plan. Which is it?", header = "Kind", options = `[{label: "spec"}, {label: "plan"}]`. Set `KIND` to the user's answer.

## Capture mtime

Run via Bash, falling back gracefully across platforms:

```bash
INITIAL_MTIME=$(stat -f "%m" "$ARGUMENTS" 2>/dev/null || stat -c "%Y" "$ARGUMENTS" 2>/dev/null || echo "0")
```

Store `INITIAL_MTIME` for later use. The check is not load-bearing if it fails (the value will be `"0"` which compares unequal to any real mtime); the worst case is one false-positive abort, which is recoverable via re-running.

## Check citations (deterministic, before dispatch)

Run the bundled checker over the document:

```bash
python3 "$SKILL_DIR/check-citations.py" "<spec_path>" --repo-root "$REPO_ROOT"
```

It reads every `path/to/file.py:NN` citation in the document, resolves the path
against `REPO_ROOT`, and — where the citation carries an anchor, naming what the
line is expected to contain — asserts the cited lines actually contain that
symbol, reporting the corrected line number when they do not. The anchored form:

```text
`driver.py:73` (`state_mod.load`)
```

Findings print in this skill's own finding format, so they need no separate
parser. Capture stdout as `CITATION_RAW`.

**Why deterministic and why first.** A fact-check reviewer reads the cited file
and forms an impression; this reads the line and compares bytes. On the class of
finding they overlap on — "the spec says line 53 and it is line 61" — the
byte comparison is right by construction and cheaper by three orders of
magnitude, and it never reports a line number it did not read. Running it before
dispatch also means its corrections are in hand when the reviewers' claims about
the same locations arrive, so triage has the measured answer to compare against.

The exit code is 0 whether or not it found anything, because these are findings
for triage, not a gate — the gates are the three in "Triage findings" below. A
non-zero exit means the run itself failed (bad path, not a git repo); surface
that to the operator and continue with the two reviewers rather than aborting,
since a broken citation check does not invalidate a design review.

**Citations inside fenced code blocks are skipped**, since a document's code
samples name illustrative paths rather than asserting anything about the
repository — including, unavoidably, the example two paragraphs above. Inline
citations in prose are checked.

**The anchor must sit on the citation's own line.** A citation whose anchor
wrapped onto the next line is reported `unverifiable` rather than checked. This
is deliberate: binding across the newline would also bind an ordinary
parenthetical that merely follows an unanchored citation, failing a correct
citation for text it never opted into. The missed check is visible in the
coverage tally and fixed by joining the line; a false failure is what teaches
an operator to stop reading the output.

**Paths resolve against `git ls-files`**, including files that are new but not
ignored, so what counts as source is the repository's own `.gitignore`. A
worktree checked out inside the repo, a `.venv`, or a `build/lib` shadowing
every module in `src/` therefore never enters the candidate set for an
ambiguity check.

**Anchors are opt-in, and that is the adoption path.** A citation with no
anchor is reported as `unverifiable`, not as a finding, so this can be turned
on against documents written before it existed without producing a wall of
noise. **Strictness can default from the environment.** The command above passes no
flag, so a workstation or CI image that wants hardening everywhere sets
`CHECK_CITATIONS_STRICT=1` (in `~/.claude/settings.json` under `env`, or the
shell) and every run is strict without changing this command. `--strict` and
`--no-strict` override it for a single invocation; an unset, empty, or
unrecognised value means off, so a typo cannot silently turn the gate on.

**Setting it machine-wide is not a neutral convenience.** Every unanchored
citation then gates, so on a repository whose documents predate anchors,
`validate` will not clean-bless and will not auto-continue until they are
anchored — measured on one repository, 1 of 13 documents gated by default and 13
of 13 under a machine-wide default. That is the intended effect of a hardening
policy; it should be a decision rather than a surprise. Note also that citation
findings count toward `TOTAL_COUNT`, so a document with more than
`OVERLOAD_TOTAL` citations will abort the run with "spec drifted significantly"
— the wrong prescription for citations that merely lack anchors. If
the operator asks for one non-strict run on a machine where it is defaulted on,
add `--no-strict`.

Pass `--strict` when deliberately hardening one document's citations. It does
two things: emits the unanchored ones as findings, and promotes every
could-not-determine finding from `Low` to `Important`. Both then gate the
clean bless, so under `--strict` a document does not bless clean until every
citation both carries an anchor and resolves unambiguously. That is the point
of a hardening pass — and it is why the default does not do it. Path resolution, ambiguity, and past-end-of-file are all checked with
or without an anchor.

## Dispatch reviewers in parallel

Read both prompt templates from disk (using `SKILL_DIR` resolved in precondition 4):

- `$SKILL_DIR/fact-check-reviewer.md`
- `$SKILL_DIR/solid-hygiene-reviewer.md`

For each, substitute these placeholders by literal find-and-replace (no templating engine — simple string replacement):

- `{spec_path}` → absolute path of `$ARGUMENTS` (resolve via `realpath` or `cd $(dirname) && pwd` if needed)
- `{repo_root}` → `$REPO_ROOT` from preconditions
- `{head_sha}` → `$HEAD_SHA` from preconditions
- `{kind}` → `$KIND` from kind detection

After substitution, verify no `{` followed by a known placeholder name remains in either template. If any placeholder substitution missed (typo in placeholder name, etc.), report `⛔ validate: prompt template <filename> has unfilled placeholder <name>. Aborting before dispatch.` and exit.

In a **single message**, dispatch BOTH reviewers via the Task tool. Both Task calls go in the same message (multiple tool_use blocks in one assistant message) so they execute concurrently:

- Task call 1: `subagent_type: general-purpose`, `prompt: <fact-check-reviewer.md content with placeholders filled in>`, `description: "Fact-check <kind> against codebase"`
- Task call 2: `subagent_type: general-purpose`, `prompt: <solid-hygiene-reviewer.md content with placeholders filled in>`, `description: "SOLID review of <kind> design"`

The `general-purpose` subagent type ships with the full tool set: Edit and Write are technically available, and Bash isn't filterable to specific commands. The reviewer prompts include hard rules forbidding Edit/Write and mutating Bash commands; enforcement is at the reviewer's discretion (the prompt's authority). If a reviewer disobeys (writes to disk or mutates the working tree), this would surface as unexpected file changes the operator would notice: a soft trust boundary, not a hard one. A write to an external system leaves no such trace. The fact-check reviewer may run read-only probes of external systems, and ends its output with a `## Probes run` section listing each command; copy that section into the final report verbatim, under a "Probes the fact-check reviewer ran:" heading, so the operator can see what touched a live system. It is not a finding block and is not parsed as one.

Wait for both Task calls to complete. Capture each reviewer's output as `FACT_CHECK_RAW` and `SOLID_RAW`.

If either Task call fails (timeout, tool error), capture the partial output if any, and call AskUserQuestion: question = "Reviewer <X> failed: <error>. Re-dispatch just this reviewer, or proceed with surviving reviewer only?", header = "Dispatch failure", options = `[{label: "Re-dispatch failed reviewer"}, {label: "Proceed with surviving reviewer only (degraded mode)"}]`. If user picks degraded mode, log a clear warning in the final report; otherwise re-dispatch the failed Task call alone.

## Parse findings

Reviewers return Markdown structured per the templates' output format. Each finding is an `### <Severity>: <one-line summary>` block followed by labeled fields.

Parse each reviewer's raw output:

1. **Split by heading.** Split at each line outside a code fence that starts with `### ` (case-sensitive), and discard any prefix text (an intro, a `## Findings` heading). A block ends at the next such line, or at a line outside a code fence that matches `^## (Probes run|Suggestions):?\s*$` (ignoring case); keep the `## Probes run` section's text for the report. Then trim each block: remove from its end, repeatedly, blank lines and any line outside a code fence that is `---` or starts with `## ` (a stray heading or separator the reviewer put between findings). The edit phase writes `Suggested correction` into the spec verbatim, so none of that text may ride along in a block's last field. If a `Suggested correction` still holds a line after its first that starts with `## ` outside a code fence after the trim (its first line may be a corrected heading), or holds outside a code fence a blank line followed by a non-blank line that does not open a code fence (a claim is one line, so a correction is one paragraph, optionally followed by a fence; anything else after a blank line is most likely reviewer prose that ran on, and the rare correction that really has a second paragraph is placed by hand), do not apply it: add the finding to `UNAPPLIED_FINDINGS`, so the operator sees the whole correction and places it by hand. Finally check that nothing was lost: the number of lines outside code fences in the raw output that start with `### ` must equal the number of blocks (findings parsed, plus both classes of parse failure, plus any block step 5 falls back on). If it does not, block and surface the raw output. A reviewer whose findings vanish in parsing reads as a reviewer with no findings, which is a clean bless.
2. **Per block, parse the heading.** Match `^### (Critical|Important|Medium|Low|Nitpick): (.+)$` to extract `severity` and `summary`. If the heading doesn't match (e.g., severity is not in the canonical list), mark this block as a parse failure: surface the raw block to the operator at report time with note "parse failure for this finding"; do NOT include in the structured findings list.
3. **Per block, extract labeled fields via regex.** For each labeled field (`Location`, `Claim`, `Reality`, `Suggested correction`, `Gate-status`, `Concern`, `Suggested direction`), match the regex `^\*\*(<field name>):?\*\*:?\s*(.+?)(?=^\*\*|\Z)` (with re.MULTILINE | re.DOTALL semantics; the templates write the label as `**Claim:**`, with the colon inside the bold) to extract the field value, trimming trailing whitespace.
4. **Build a finding record** as a structured dict:

```yaml
source: fact-check  # or solid-hygiene
severity: Critical | Important | Medium | Low | Nitpick
location: "<spec line:section>"
gate_status: advisory | net-negative   # solid-hygiene only; absent for fact-check
claim: "..."                            # fact-check only
reality: "..."                          # fact-check only
suggested_correction: "..."             # fact-check only
concern: "..."                          # solid-hygiene only
suggested_direction: "..."              # solid-hygiene only
```

5. **Per-finding fallback.** If a required field for a given finding is missing/malformed, surface only that block as raw text to the operator at report time; other findings parse normally. Per-finding fallback rather than whole-output fallback prevents one malformed reviewer block from poisoning the entire run.

6. **`CITATION_RAW` parses with the same code.** The checker emits the fact-check block shape (`### Important: …` with `Location`, `Claim`, `Reality`, `Suggested correction`), so run it through steps 1-5 unchanged and tag the resulting records `source: citations`. It also emits `### Low:` blocks, which parse identically: unconditionally for every citation it could not determine (ambiguous path, non-unique anchor, unreadable submodule), and under `--strict` these are promoted to `### Important:` along with every unanchored citation.

   **Severity carries the gate for citation findings.** `Important` means the checker PROVED the citation wrong — a path that does not resolve, a line past the end of the file, an anchor absent or at a different line, line zero, a reversed range. `Low` means it could not DETERMINE the answer — an ambiguous path, an anchor identifying no single line, an unreadable submodule, a tracked file it could not open. Only `Important` findings become clean-bless caveats.

   Under `--strict` there are no `Low` citation findings at all: every could-not-determine finding is emitted at `Important`, and every citation carrying no anchor is emitted at `Important` too. So everything the checker could not verify gates.

Combine all three sources' parsed findings into a single list, `FINDINGS`.

## Triage findings

### The location key

The three sources spell `Location` differently, so they are compared by a key
EXTRACTED from each, never by the raw strings and never by stripping a prefix:

> **Location key** = the `<filename>:<line>` pair in the `location` string whose
> basename equals the basename of `{spec_path}`, reduced to `basename:line`. If
> several match, take the last — they are all the document, so the choice only
> affects which line wins, and a later mention is the more specific one. (A
> tracked file elsewhere in the repo sharing the document's basename would also
> match; that is the same basename ambiguity `check-citations.py` reports for
> citations, and is rare enough in a `location` string to accept.) If none
> matches the document, the key is the whole string, trimmed — not some other
> file's pair.
>
> A location naming a RANGE keys to the range's first line — lines 17-22 of the
> document key to line 17. Two findings on overlapping-but-unequal ranges
> therefore do not match, which is a missed dedupe rather than a wrong merge:
> the safe direction.
>
> Two findings match when their keys are equal. A `basename:line` key can never
> equal a whole-string key, so a line-level finding never matches a
> section-level one. Two section-level findings with the same location string DO
> match, which is what same-source dedupe below relies on.

**Why it is keyed to the document and not simply "the last pair".** A finding's
`location` may name a SOURCE file as well as the spec: `solid-hygiene-reviewer.md`
specifies `<section heading in the {kind}, plus optional file:line if referencing
existing code>`, and that reference is trailing, so it is always the last pair.
Keying on the last pair would key a design finding to that source file's line — which
leaves dedupe just as dead for the SOLID reviewer as the old rule left it for
fact-check, and is actively worse: two solid findings in DIFFERENT spec sections
that both cite the same source line would share a key and be collapsed. Both reviewer
templates forbid exactly that ("findings at distinct locations are never
collapsed"), and the repeated-pattern sweep is designed to produce those pairs.

Extraction, not stripping, because the noise is on BOTH ends. Observed in a real
run, all three of these denote the same line of the same document:

```text
source        Location as emitted                              -> key
citations     spec.md:17                                       -> spec.md:17
fact-check    `docs/superpowers/specs/spec.md:17` (Components)  -> spec.md:17
solid         "Components" (src/app/driver.py:42)               -> "Components" (src/app/driver.py:42)
solid         spec.md:17 (see src/app/driver.py:42)             -> spec.md:17
```

(Fenced deliberately: those are illustrative locations, not claims about this
repository, and the citation checker reads unfenced ones. Its own documentation
is the first place that bites.)

An earlier version of this rule said "reduce any leading path to its basename".
That handled the directory prefix and nothing else, so the surrounding backticks
and the trailing ` (Components)` survived and the keys never matched — the
dedupe below could not fire at all, on any real reviewer output. The failure was
silent and the consequence was not: see the **Superseded claims** bullet in
step 2 of "Edit the spec in place".

A `solid-hygiene` location naming a section rather than a line keys to that
whole string. It therefore never matches a line-level key — a section-level
design concern and a line-level citation are independent findings, not
duplicates — but it DOES match another finding at the identical section, which
is how same-source dedupe below fires.

### Dedupe

Two findings count as overlapping if:

1. They have different `source` — any two of `fact-check`, `solid-hygiene`, `citations` — AND
2. Their `location` strings match **under the location key** defined above, AND
3. The Levenshtein-style similarity between their `claim`/`concern` strings is ≥ `DEDUPE_SIMILARITY` (default 0.8).

**An `Important` `citations` finding always wins its pair.** Where one overlaps
a finding from either reviewer, keep the `citations` one and log the other in
`DEDUPED_FINDINGS` regardless of which reads as more specific, unless the reviewer's `suggested_correction` also changes text outside the citation: then keep both, and step 2 of "Edit the spec in place" applies what the citation Edit leaves. The `citations` finding carries a line
number read off disk this run; the reviewer's carries one the reviewer arrived
at.

**A `Low` `citations` finding never wins, and never displaces.** That
justification is exactly inverted for it: a could-not-determine finding carries
no line read off disk — it records that the checker DECLINED to look. A reviewer
that did resolve the same location has strictly more information. Discarding the
reviewer's finding would drop a real, mechanically fixable drift AND leave
nothing to gate on, since `Low` citation findings are not clean-bless caveats —
so a spec would auto-continue into planning with the drift unfixed and
unmentioned. Keep both: apply the reviewer's finding, and report the `citations`
one under "Manual citations:" as the note that the path could not be resolved
automatically. Applying both would also mean two Edits against the same text, the second of
which fails to match. Overlap here uses the same three conditions above.

For each remaining overlapping pair, keep the "more specific" finding — defined as: the finding whose `claim`/`concern` text contains a named symbol (function name, type name, file path) wins over a finding with only vague references. If tied, the longer text wins. Discard the loser; log the discarded finding's text in a `DEDUPED_FINDINGS` list for the report.

If two solid-hygiene findings (same source) share `location` and similar text, they're duplicates from one reviewer — keep one, log the other in `DEDUPED_FINDINGS`.

### Detect contradictions

Two findings count as contradictory if:

1. One is `fact-check` and the other is `solid-hygiene`. **`citations` findings are excluded from this gate** — it exists to catch two reviewers disagreeing about an underlying premise, and a citation finding is a measurement rather than an opinion: it read the bytes at the cited line this run. A low-similarity citations finding sharing a location with a reviewer finding is two independent observations about one line, not a disagreement, and forcing a choice between them (the gate applies only the chosen finding) would discard one that is simply correct. Where they genuinely duplicate, the ≥ `DEDUPE_SIMILARITY` rule above already resolves it in the citation's favour. AND
2. Their `location` strings match **under the location key** defined under "The location key" above, AND
3. The Levenshtein-style similarity between their `claim`/`concern` strings is **below** `DEDUPE_SIMILARITY` (so they're NOT duplicates) AND below 0.4 (low similarity — they're describing different concerns at the same spec location).

Crossing the same location from different angles is normal (e.g., a fact-check finding about a file path AND a SOLID finding about the design at that same path); those proceed as independent findings. But low-similarity findings at the same location may indicate the reviewers disagree about the underlying premise (one assumes X is true, the other's design feedback assumes X is false).

For each contradictory pair, surface to the operator before triage. Call AskUserQuestion: question = "Reviewers disagree about <location>. Reviewer A (fact-check) says: <fact-check claim>. Reviewer B (SOLID) says: <SOLID concern>. Which finding should validate proceed with?", header = "Conflict", options = `[{label: "Apply fact-check finding (skip SOLID)"}, {label: "Apply SOLID finding (skip fact-check)"}, {label: "Skip both — manual triage"}]`. Apply only the chosen finding (or neither); log the choice in the report's "Conflict resolutions" subsection.

### Overload check

Compute:

- `CI_COUNT` = number of findings with `severity in (Critical, Important)`, **excluding `source: citations`** (see the note under Tuning constants for why: the `Important` ones are all mechanical one-line corrections, and one renamed module can produce thirty, which would abort the run this pass exists to make cheap).
- `TOTAL_COUNT` = number of all findings (post-dedupe).

If `CI_COUNT > OVERLOAD_CRITICAL_IMPORTANT` OR `TOTAL_COUNT > OVERLOAD_TOTAL`, abort before any edits. Report:

```
⛔ validate: spec drifted significantly from the codebase. <CI_COUNT> Critical+Important findings, <TOTAL_COUNT> total. Consider rebasing the spec via brainstorming before re-running validate.
```

Then exit. Operator can take the spec back to brainstorming for a refresh, or re-run validate after manual triage.

### Gates: ask before deferring, before applying Critical, before SOLID-net-negative

Three gating conditions must be resolved via AskUserQuestion **before** any Edit calls.

**Gate 1 — Deferral candidates.** Identify findings that match the polish-pr deferral list:
- Genuinely additive scope (a new product surface, a new RPC endpoint with non-obvious shape).
- Multi-step migrations touching tables outside this spec's scope that need their own deploy ordering.
- Cross-cutting refactors affecting modules unrelated to this spec.

For each deferral candidate, call AskUserQuestion: question = "Finding looks like a deferral candidate per polish-pr's rules: <finding>. Defer to a follow-up, or address in this spec?", header = "Defer?", options = `[{label: "Address in this spec (recommended)"}, {label: "Defer to follow-up"}]`. Default disposition is `address`; do not unilaterally defer.

If user picks `defer`, the finding will not be applied as an edit; instead, the report will list it as deferred with the user's reasoning. The user is responsible for opening a GitHub issue if relevant (this skill does not auto-create issues).

**Gate 2 — SOLID `net-negative` findings.** For each finding with `source: solid-hygiene` AND `gate_status: net-negative`, call AskUserQuestion: question = "<finding's concern>. The reviewer flags this as net-negative — the spec actively makes the codebase worse. Address (re-design the section), accept (record explicit approval that design moves backward), or escalate (back to brainstorming)?", header = "Net-negative", options = `[{label: "Address (re-design section)"}, {label: "Accept (record approval)"}, {label: "Escalate (back to brainstorming)"}]`.

If user picks `Address`: continue to next gate; the edit phase will redesign the spec section, and "Verify net-positive" will re-dispatch the SOLID reviewer against the result and block if the net-negative survives. Two things the operator should know while choosing. First, `Address` does NOT restore a clean bless: `Address` and `Accept` both leave a caveat, so neither auto-continues, and `Escalate` aborts the run outright and produces no bless at all. Second, if any `Address` is chosen, the re-review blocks on ANY net-negative it returns, not only one at your finding's location — a concern raised somewhere else in the edited spec stops the run too.
If user picks `Accept`: record acceptance in the finding's metadata; the edit phase will append an "Accepted net-negative tradeoff" annotation to the spec section.
If user picks `Escalate`: see "Escalate path" below.

**Gate 3: Critical fact-check findings.** For each finding with `source: fact-check` AND `severity: Critical`, call AskUserQuestion: question = "Critical fact-check finding: <finding's summary>. Spec text: <claim>. Evidence: <reality>. Proposed replacement: <suggested_correction>. Apply the suggested correction, skip this finding (treat as advisory), or abort the run?", header = "Critical fact-check", options = `[{label: "Apply suggested correction"}, {label: "Skip this finding (treat as advisory)"}, {label: "Abort validate"}]`.

If user picks `Apply`: proceed to edit phase, which will apply the correction.
If user picks `Skip`: the finding is downgraded to Low-severity advisory; no edit is applied.
If user picks `Abort`: report `⛔ validate aborted by operator at Critical fact-check gate.` and exit. Frontmatter is NOT updated.

### Escalate path

If user picks `Escalate` on any net-negative gate, validate aborts before edits. Steps:

1. Compute `SHORT_SHA` = first 8 chars of `HEAD_SHA`.
2. Compute `FINDINGS_PATH` = `<spec_path>.validate-findings-<SHORT_SHA>.md`.
3. Write the full findings list (both reviewers, all severities, all gate statuses) to `FINDINGS_PATH` as Markdown. Format: a header section explaining the file's purpose, then the structured findings, then a brief "next steps" section directing the operator to invoke `superpowers:brainstorming` with this file as context.
4. Report:
   ```
   ⛔ validate escalated <spec_path>: design needs re-brainstorming. Findings saved to <FINDINGS_PATH>.
   ```
5. Do NOT update the spec's frontmatter (no partial-validation trace).
6. Exit.

## Edit the spec in place

Before applying any Edit, re-stat the spec file and check for external modification:

```bash
CURRENT_MTIME=$(stat -f "%m" "$ARGUMENTS" 2>/dev/null || stat -c "%Y" "$ARGUMENTS" 2>/dev/null || echo "0")
```

If `CURRENT_MTIME != INITIAL_MTIME`, abort with:

```
⛔ validate: spec was modified externally during validation. Re-run validate after the changes settle.
```

The mtime check sees a local write. It cannot see the remote moving while the reviewers ran, which is the same staleness as precondition 6 arriving late. So before the first Edit, also re-run the currency check against the commit captured in the preconditions:

```bash
bash "$SKILL_DIR/check-currency.sh" "$ARGUMENTS" --since "$HEAD_SHA"
```

On exit `1`, abort without applying any edit:

```
⛔ validate: the base moved during validation. <the script's reasons>
Pull or rebase, then re-run validate: the findings were made against a copy that is no longer current.
```

If a reason prints a push command, the rule in step 6 of the preconditions applies: relay the reason whole and never run that push yourself.

Exit `2`, or the Bash call timing out, sets `CURRENCY_UNVERIFIED=1` as in the preconditions and continues. Any other result, including exit `3`, aborts without applying any edit and reports the output: only `0`, `2`, and a timeout may reach the edits.

After the first Edit call begins, validate's own writes will advance mtime — no further re-stats are meaningful.

Apply findings in this order: **additive findings first** (any finding whose `suggested_correction` contains its `claim` verbatim and is longer than it: it adds a statement or an annotation before or after the claim and leaves the claim's own words in place), then **`source: citations`**, then the rest of the reviewers'. Order matters because the supersession rule below drops whichever finding of a pair is reached second, and "a `citations` finding always wins its pair" would otherwise be reversed for every pair that dedupe does not cover (dedupe fires only at similarity ≥ `DEDUPE_SIMILARITY`; the band below it lands here instead).

For each finding to apply (after gating resolutions), apply this loop:

1. **Skip first, if the correction is marked.** If this is a `source: citations` finding whose `suggested_correction` begins with `[manual] `, add it to `MANUAL_FINDINGS`, make NO Edit, and move to the next finding — before step 2, so a `[manual]` finding can never be reclassified as superseded and slip past the `Important`-severity `MANUAL_FINDINGS` clean-bless caveat. This is a control-flow guard, not a formatting note — the text after the marker is an instruction to a human, and applying it would replace a citation with an English sentence.

   Skip second, if the correction changes nothing: a `fact-check` or `citations` finding whose `suggested_correction` equals its `claim` (a claim the reviewer could not verify and does not propose to change) gets no Edit. Add it to `COULD_NOT_VERIFY`, list it in the report, and move to the next finding, so it is never treated as additive or superseded.

2. **Verify claim-text-in-spec.** Applies to findings carrying a `claim` (`fact-check` and `citations`); a `solid-hygiene` finding carries `concern` and no quoted text, so it skips to step 3. Read the spec content. Search for the exact `claim` string verbatim. An occurrence of the `claim` does not count as found when the spec text at that place already contains this finding's whole `suggested_correction`: a correction that contains its claim (a truncated id corrected to the full id still starts with the truncated one) would otherwise match again and be applied on top of itself. Any other occurrence counts, including one in a line an earlier Edit changed. If not found, decide WHY before classifying it:

   Keep the spec's **pre-edit** content — the bytes as read before the first Edit of this run — and search THAT for the same `claim`:

   - **Superseded claims**: present in the pre-edit content, absent now, and **every part of the claim that this finding's correction changes was already replaced by an earlier Edit**, even if the two corrections differ in form (the checker wrote one line number and the reviewer proposed another, or a single line against a range). The earlier Edit stands: for a citation that is the checker's number, read off disk this run. Add to `SUPERSEDED_FINDINGS`, make no Edit, continue, and list both corrections in the report. **This is not a hallucination and must not block.** Exception: if a reviewer's number for a citation was written before the checker's (its correction contained its claim, so it was applied first), the checker's correction is written over the citation as it now stands. A correction that only adds text (it contains its claim) is never superseded by an Edit that did not add that text: treat it as overtaken.
   - **Overtaken, with work left**: present in the pre-edit content, absent now, and its correction also changes text the earlier Edit left as it was (a citation on the line was fixed, and this finding also corrects a value elsewhere on it; an addition landed inside or beside its claim). It is not superseded. Apply that remaining change to the text as it now stands and keep what the earlier Edit wrote. If you cannot place it, add the finding to `UNAPPLIED_FINDINGS`, which blocks a clean bless and is listed in the report.
   - **Hallucinated** — absent from the pre-edit content too. The reviewer quoted text the spec never contained. Downgrade to a Low-severity advisory, add to `HALLUCINATED_FINDINGS`, and skip the Edit.

   In all three cases, step 3 does not run for this finding; an overtaken finding's Edit is the one its bullet describes.

   **Why the distinction is load-bearing.** Two sources reporting the same drift at one location is the normal case, not an anomaly — in one real run, every citation finding had a fact-check counterpart. Whichever Edit lands first necessarily invalidates the other's quoted text. Classing that as a hallucination made a CORRECT fix produce `⛔ validate blocked: reviewer claims didn't match spec text`, and hallucinated findings always block — so the better the citation check performed, the more likely the run was to fail. Dedupe should collapse most such pairs before they reach this step; this is the backstop for when it does not, and a backstop that turns a success into a block is worse than none.
3. **Apply the Edit.** Use the Edit tool with:
   - `file_path` = absolute path to spec
   - `old_string` = the verified claim text
   - `new_string` = the corrected text per the type below

   The corrected text depends on the finding type:

   - **`fact-check` findings, all of them** (mechanical drift, a wrong value from an external system, an `UNVERIFIED:` annotation, a statement the spec left unsaid): `old_string` = the `claim` text, `new_string` = the **`suggested_correction` verbatim**. The reviewer's template defines that field as the exact replacement text for the claim. `reality` is the evidence (a `file:line`, or a probe's command and output) and is never written into the spec. (A finding whose correction equals its claim never reaches this step: see step 1.)

   - **`source: citations` findings** that reach this point (i.e. survived the step-2 guard, so their correction carries no `[manual] ` marker): `old_string` = the `claim` text, `new_string` = the **`suggested_correction` verbatim**. No annotation.

     **Never the `reality` field.** For a citation finding `reality` is prose explaining the drift (`` `usr/bin/env` is at `resolve-pr-remotes.sh:1`, not at 2. ``) while `suggested_correction` is the replacement citation (`` `resolve-pr-remotes.sh:1` (`usr/bin/env`) ``). Using `reality` here would write that sentence over the citation: the exact failure the `[manual]` marker exists to prevent, on the one verdict that both auto-applies and permits a clean bless.

     The marker is emitted by the checker rather than listed here on purpose. An exception list in this file is exactly what went stale the first time: it named a verdict the checker no longer had, and undercounted the ones needing a human. A new verdict added to the checker carries its own marker, so this rule does not need editing to stay correct.

   - **Advisory SOLID findings** (`gate_status: advisory`): address by adding/revising design notes within the relevant section. Add a "Design note (<date>):" subsection at the end of the section explaining the improvement made in response to the SOLID concern. Format: `> **Design note (<date>):** <description of how the section was revised in response to the SOLID concern>`.

   - **Addressed net-negative findings** (gated as `Address`): rewrite the section named by `location` along the lines of the finding's `suggested_direction`. This is the one finding type whose Edit is a section rewrite rather than a string substitution, so `old_string` is the section's current body, not a quoted claim — which is why step 2 lets a `solid-hygiene` finding through without one. Without this bullet an executor reaches step 3 holding an `Address` finding that matches no case, issues no Edit, and is then blocked by the unchanged-section check below for doing exactly what this document said.

   - **Accepted net-negative findings** (gated as `Accept`): append an "Accepted net-negative tradeoff" annotation. Format: `> **Accepted net-negative tradeoff (<date>):** <reviewer's concern verbatim>. <user's reasoning if provided; otherwise "explicit operator approval">`.

4. **One Edit call per logical concern.** Don't batch unrelated findings into a single Edit. If a single finding requires multiple text replacements (e.g., the claim text appears in three places), use Edit's `replace_all: true` only if all instances are the same drift, and never for an additive finding, which is placed once, at the occurrence on its `location` line (when the `claim` occurs elsewhere too, widen `old_string` and `new_string` with the neighbouring text of that line, then of the lines around it, until `old_string` occurs once); otherwise issue one Edit per location.

Preserve the spec's voice — don't rewrite paragraphs you didn't have a finding about. The goal is targeted correction, not stylistic refresh.

## Verify net-positive

Mostly a deterministic re-scan of the post-edit spec — a check that the user's gating choices were honored. The one exception is a net-negative marked `Address`, which re-dispatches the SOLID reviewer: see step 1. Nothing else re-runs a reviewer.

**First, before the per-finding pass: the `Address` re-review.** This runs once for the whole run, not per finding.

If any section named by an `Address` finding is unchanged from its pre-edit content, block — listing EVERY unchanged one, so a re-run is not blocked again by a sibling:
```
⛔ validate blocked: the spec sections for these Addressed net-negatives are unchanged: <location, one per line, with the finding's concern>. Re-run validate after redesigning them.
```
The section is the heading named in `location`, with surrounding quotes and any trailing ` (file:line)` reference stripped. If no heading in the document matches, block with the same message rather than guessing.

Otherwise **re-dispatch the SOLID reviewer once** against the edited spec: one Task call, `subagent_type: general-purpose`, using the template, the placeholder substitution, and the placeholder-verification abort from "Dispatch reviewers in parallel" — but NOT its dispatch-failure fallback, which offers to proceed with a surviving reviewer and none survives here. Parse with steps 1-5 of "Parse findings" only; do NOT run its final "Combine … into `FINDINGS`" line, or the counts table and frontmatter will be inflated by findings that passed no gate.

**Block if that dispatch fails or times out, and block if it returns any `net-negative`** — with one exception: a net-negative at a section this run annotated as an accepted tradeoff, which is the reviewer re-reading its own concern that the edit phase pasted there verbatim.
```
⛔ validate blocked: the redesign did not clear re-review. <the failure, or the returned concern and its location>. Re-run validate.
```
Otherwise continue, and print the rest of the re-review's output under "Re-review findings" in the report, untriaged.

**Why re-dispatch at all.** Every other verification here checks that an edit happened. This one checks that an edit WORKED, and they are not the same: the redesign is authored by the same controller that then dispatches its implementation, and the operator chose `Address` before seeing the result. A diff-non-emptiness check is satisfied by a one-word edit.

**Why not matched to the original finding's location.** The re-review reads the EDITED spec, so a surviving concern legitimately reports a different line, and under the section-heading form a match would need two runs of a nondeterministic reviewer to emit byte-identical free text. Matching missed in the ordinary case, and the miss direction was silent pass-through — a survivor recorded as cleared. On a path already in trouble, stop.

For each finding in `FINDINGS` after triage:

1. **Net-negative finding marked `Accept`:**
   - Confirm the "Accepted net-negative tradeoff" annotation appears in the spec body at the finding's location.
   - If absent, block (same form as above; "annotation absent").

2. **Findings in `SUPERSEDED_FINDINGS`** (claim present in the pre-edit content, absent after this run's Edits):
   - Never blocking, and nothing to verify: membership already required that the claim was in the pre-edit content and that an earlier Edit replaced every part of it the finding would change, so the drift was addressed by construction. List them in the report so the operator can see that two sources agreed.

3. **Findings in `HALLUCINATED_FINDINGS`** (claim text absent with no applied Edit accounting for it):
   - Always block. Report:
     ```
     ⛔ validate: <count> findings could not be auto-edited because reviewer claims didn't match spec text. Manual triage required. See report below for the affected findings.
     ```

4. **`[manual]` citation findings:**
   - No Edit was issued for these by design, so there is nothing to verify. Confirm only that each is present in `MANUAL_FINDINGS`, which the Report step below is required to list under "Manual citations:" — an unapplied finding that is also unreported is a silent drop.

5. **All other findings for which an Edit was issued** (advisory, mechanical, substantive, Critical fact-check applied):
   - No verification needed; the Edit call either succeeded (the spec was modified) or threw (the run already aborted). Trust that the Edit happened.
   - Findings deferred at Gate 1 or skipped at Gate 3 also land here and had no Edit issued. They need no verification either — they are reported, not applied.

If all checks pass, the spec is BLESSED. Proceed to the report. If any block fires, the spec is NOT blessed; do NOT update the frontmatter `validated:` block.

## Report

### Check the base one last time

A bless says the document was checked against a commit and that the commit was current. Before printing anything, run the currency check one last time:

```bash
bash "$SKILL_DIR/check-currency.sh" "$ARGUMENTS" --since "$HEAD_SHA"
```

On exit `1`, the run is not a bless, whatever the findings were. Report `⛔ validate: the base moved before the bless could be recorded.` with the script's reasons in place of the banner this run would otherwise print (blessed or blocked; a reason that prints a push command is relayed whole and that push is never run by you), do not write the `validated:` block, skip "Persist the spec file" (do not stage or commit anything), and skip "Auto-continue on clean bless". The edits already applied stay uncommitted in the working copy for the operator to carry across a pull. Exit `2`, or the Bash call timing out, sets `CURRENCY_UNVERIFIED=1`: a timeout is "could not tell", the same at all three calls, and never "the base moved". Any other result, including exit `3`, is handled as exit `1` with the script's own message. Only `0`, `2`, and a timeout may reach the banner and the block, and only `0` may write `base_current: true`.

On exit `0`, keep the number from the script's `behind_default=<n>` line as `BEHIND_DEFAULT`, and clear `CURRENCY_UNVERIFIED` if an earlier call set it: this call shows `HEAD` is still the commit the run started on, that nothing it must be level with is ahead of it now, and that the document and the files it cites are unchanged on every remote's default branch, so the same held earlier. The flag stays set only when this last call is itself exit `2` or a timeout. On every other path `BEHIND_DEFAULT` is unset, and nothing below prints or records a number for it.

### Print the structured banner

If verification passed (spec is blessed), print:

```
✅ validate blessed <spec_path> against <SHORT_SHA>
```

If verification failed (any block fired), print:

```
⛔ validate blocked <spec_path>: <description of the first block that fired>
```

### Print the counts table

```
Findings:
  Critical:    <X> (fact-check: <A>, solid: <B>)
  Important:   <X> (fact-check: <A>, solid: <B>, citations: <C>)
  Medium:      <X>
  Low:         <X>
  Nitpick:     <X>
  ---
  Total:       <X>
  Citations:   <N> found, <V> verified, <U> unverifiable, <B> broken
  Manual citations: <X> (<Y> Important — gating; <Z> Low — reported only)
  Superseded:  <X> (a second source reported the same drift; not blocking)
  Unapplied:   <X> (an addition or correction that could not be placed; blocks a clean bless)
  Unverified annotations: <X> (`UNVERIFIED:` lines in the spec after the edits; blocks a clean bless)
  Deduped:     <X> (kept more-specific in each pair)
  Hallucinated: <X> (claim text not in spec; surfaced for manual review)
  Net-negative: <X> raised (<Z> accepted, <Y> addressed; re-review:
                cleared | BLOCKED | not run) — any non-zero raised count is a
                clean-bless caveat
  Base:        current, <BEHIND_DEFAULT> commit(s) behind the default branch |
               UNVERIFIED (<the script's reasons>) — a clean-bless caveat |
               STALE (<the script's reasons>) — not a bless
```

Take the `Base:` line from `check-currency.sh` (a reason can run to several lines when it lists commits: put its first line in the cell and the rest under the table): `UNVERIFIED` if `CURRENCY_UNVERIFIED` is still set after the last call, with the reason that call printed. If any call printed a `note:` line, print it under the table. A non-zero count means the checkout is that many commits behind the default branch, and that neither the document nor any file it cites (`path:NN`, as `check-citations.py` reads them) changed in those commits; a cited file that did change there is `STALE` (a file inside a submodule counts when the submodule's pointer moved, and a cited path the default branch added counts too). When that cannot be told, for example a cited file that this branch moved and rewrote, the script says `UNVERIFIED` with the reason. Code the document describes without citing is not compared, which is one more reason to cite. (`check-currency.sh --no-cited` turns the cited-file comparison off; validate does not pass it.) It is recorded, and it is not a caveat.

Take the `Citations:` numbers from the `<!-- citations: … -->` comment on the first line of `CITATION_RAW`. Print the line even when all four numbers are zero: a run that found no citations and a run where the check never happened produce the same empty findings list, and only this line distinguishes them.

**List every finding in `MANUAL_FINDINGS` under a "Manual citations:" subsection**, each with its `claim`, its `reality`, and its correction with the `[manual] ` prefix stripped. These were deliberately not applied as edits, so this subsection is the only place their text reaches the operator — count without list is a number the operator cannot act on.

If any contradiction pairs were resolved at the contradiction gate, list them under a "Conflict resolutions:" subsection with the pair and the operator's choice.

If any findings were deferred via Gate 1, list them under a "Deferred:" subsection with reasoning.
If any findings hallucinated quotes (in `HALLUCINATED_FINDINGS`), list each with the original claim text and the reviewer's intended `reality` so the operator can manually triage.

If the `Address` re-review returned findings that were not net-negative, list them verbatim under a "Re-review findings (not triaged this run):" subsection. They passed no gate and had no Edit issued, so they are information for the operator's next run — print them whether or not the run blocked.

If the fact-check reviewer's output held a `## Probes run` section, print it under a "Probes the fact-check reviewer ran:" heading, verbatim. It is the only record of what touched a live system.

**List every finding in `COULD_NOT_VERIFY` under a "Could not verify:" subsection**, each with its `location`, its `claim`, and its `reality`. These are claims the reviewer could neither confirm nor refute; they do not block a bless, and the operator should still see which they are.

**List every finding in `UNAPPLIED_FINDINGS` under an "Unapplied:" subsection**, each with its `claim`, its `reality`, and its `suggested_correction`, so the operator can place it by hand. A finding dropped without being listed is a silent drop.

If any findings were superseded (in `SUPERSEDED_FINDINGS`), list each with the finding that superseded it. Two sources independently reporting one drift is corroboration and worth seeing; it is not a caveat, and it does not affect the bless.

### Update the spec's frontmatter (only on bless)

If the spec is blessed, update the spec's frontmatter to add a `validated:` block. Use the Edit tool with:

- `file_path` = absolute path to spec
- `old_string` = the existing closing `---` of the frontmatter
- `new_string` = a `validated:` block immediately above the closing `---`, in this format:

```yaml
validated:
  sha: <HEAD_SHA>
  date: <ISO 8601 timestamp from `date -u +"%Y-%m-%dT%H:%M:%SZ"`>
  reviewers: [fact-check, solid-hygiene]
  base_current: <true, or `unverified` when CURRENCY_UNVERIFIED is set>
  behind_default: <BEHIND_DEFAULT: commits this checkout was behind the remote default branch; 0 when level, omitted when base_current is unverified>
  findings:
    critical: <count>
    important: <count>
    medium: <count>
    low: <count>
    nitpick: <count>
  net_negative_raised: <count that reached Gate 2, post-dedupe; the same count the clean-bless caveat uses>
  net_negative_addressed: <count resolved via Gate 2 `Address`, all of which cleared re-review — a blocked run never reaches the frontmatter>
  net_negative_remaining: <count of accepted net-negatives, from Gate 2 `Accept`>
```

If a `validated:` block already exists from a prior validate run, replace it (the new block always reflects the most recent run).

### Persist the spec file

Check whether the spec's directory is gitignored:

```bash
git -C "$(dirname "$ARGUMENTS")" check-ignore "$ARGUMENTS"
```

Exit code 0 means gitignored.

- **If gitignored:** the spec file is already saved (Edits wrote to disk). Print: `Spec saved at <spec_path> (path is gitignored — no commit performed).`
- **If tracked:** create an atomic commit:
  ```bash
  git -C "$REPO_ROOT" add "$ARGUMENTS"
  git -C "$REPO_ROOT" commit -m "docs(spec): validate findings addressed for <topic>"
  ```
  Where `<topic>` is derived from the spec's filename (strip the date prefix and `-design.md` suffix; replace dashes with spaces). Print: `Spec committed: <commit_sha>.`

No Claude attribution in the commit message — never `Co-Authored-By` or `Generated with Claude Code` lines.

## Auto-continue on clean bless

This section runs ONLY after a successful bless. If any block fired during "Verify net-positive," the skill already stopped — there is no auto-continue. Auto-continue is strictly downstream of an already-successful bless and changes none of the reviewing, parsing, gating, or bless logic above.

### Define "clean bless" (maximum confidence)

A bless is **clean** only when the spec/plan is blessed AND every one of these caveat counts is zero (and both reviewers ran):

- Deferred findings (Gate 1 deferrals) = 0
- Net-negative findings **raised** = 0 — ANY Gate 2 resolution counts as a caveat, including `Address`, and including an `Address` that cleared the re-review in "Verify net-positive". Clearing re-review establishes that the redesign WORKS; it does not establish that the design never needed rescuing. A raised net-negative means a reviewer judged the change actively harmful and human judgment was required to resolve it — less than maximal confidence however it went.

  This is the same rule already applied to reviewer contradictions below, and a net-negative is the stronger signal: one reviewer asserting the change is harmful, not two reviewers disagreeing. Note the incentives if `Address` were exempt — `Accept`, where the operator consciously takes the tradeoff with eyes open, would block, while `Address`, where the controller rewrites the section, would not. The honest resolution would be penalized and the self-graded one rewarded.
- Skipped Critical fact-checks (Gate 3 `Skip`, downgraded to advisory) = 0
- Hallucinated findings (`HALLUCINATED_FINDINGS`) = 0
- Findings that could not be placed (`UNAPPLIED_FINDINGS`) = 0
- `UNVERIFIED:` annotations in the spec after the edits = 0. Count lines outside code fences that hold the string, ignoring only the bare code span `` `UNVERIFIED:` `` (a document may name the marker without using it): `awk '/^[[:space:]]*(```|~~~)[^`]*$/{f=!f;next} !f{gsub(/`UNVERIFIED:`/,"");if(/UNVERIFIED:/)n++} END{print n+0}' "$ARGUMENTS"`. An annotation that is itself inside a code span still counts. Each one marks something about an external system that a step depends on and that nobody could establish, so the spec can bless but must not auto-continue into planning or implementation on it.
- **Important**-severity unapplied citation findings (`MANUAL_FINDINGS`) = 0. These are citations the checker proved wrong and cannot repair mechanically, so nothing downstream will catch them: without this line a spec with thirty broken citations blesses clean and auto-continues into planning with every one intact.

  **`Low`-severity `[manual]` findings do NOT gate.** Those are citations the checker could not *determine* — an ambiguous bare filename, an anchor that identifies no single line, a submodule with nothing checked out. The citation may well be correct. They are surfaced under "Manual citations:" and left alone. Measured on one real repository, 55 of 57 findings were that class; gating on them meant no document could ever bless clean, which is how a check stops being read. `--strict` promotes every one of them to `Important`, so a hardening run gates on all of them — that is what the flag is for.
- Parse failures = 0 — counting BOTH classes from "Parse findings": a `### ` block whose heading failed the `^### (Critical|Important|Medium|Low|Nitpick):` match, AND any finding surfaced as raw text because a required field was missing/malformed
- Reviewer contradictions that reached the contradiction gate ("Detect contradictions") = 0 — ANY operator resolution counts as a caveat, including picking a side (`Apply fact-check finding (skip SOLID)` / `Apply SOLID finding (skip fact-check)`), not only `Skip both — manual triage`. A triggered contradiction gate means the reviewers disagreed about an underlying premise and human judgment was required — that is less than maximal confidence regardless of how it was resolved.
- `KIND` was determined by frontmatter, path, or content shape — NOT by the tie-break AskUserQuestion ("Detect kind" step 4). A tie-broken kind means the artifact's identity was itself ambiguous; do not auto-continue (especially into implementation) off a guess.
- Both reviewers ran to completion — NOT degraded/single-reviewer mode (the dispatch-failure fallback was not taken)
- Base currency was established — `CURRENCY_UNVERIFIED` is not set. A clean bless auto-continues into planning or implementation with no operator checkpoint, so a bless against a checkout that could not be compared with its remote is not one to act on unattended.

If the bless is **not** clean (any caveat above is present), do NOT auto-continue. After the normal report, print one line recommending the next step and stop:

```
🟡 validate: blessed with caveats — recommend running the next stage manually after reviewing the deferred/accepted/skipped items and the Base line above.
  Next stage: <superpowers:writing-plans if KIND==spec, else superpowers:subagent-driven-development>
```

The operator drives the next step by hand. This preserves a human checkpoint whenever confidence is anything less than maximal.

### On a clean bless, announce then proceed

No confirmation prompt — announce, then immediately invoke the next skill. But guard the handoff first: the auto-continue depends on the next-stage skill being model-invocable, and that is not guaranteed.

1. **Resolve the next-stage skill** from `KIND`. Two names refer to it: `<target>` is the fully-qualified, invocable skill id; `<next stage>` is its bare name (used only in the green banner).
   - `KIND == spec` → `<target>` = `superpowers:writing-plans`, `<next stage>` = `writing-plans`
   - `KIND == plan` → `<target>` = `superpowers:subagent-driven-development`, `<next stage>` = `subagent-driven-development`

2. **Confirm the target is model-invocable BEFORE announcing.** Base this on one observable fact: **does `<target>` appear in the list of skills you can invoke via the Skill tool (the model-invocable skills enumerated in your context)?** You cannot read other skills' frontmatter — you only see presence or absence. A skill is absent from that list when it isn't installed, or when its frontmatter sets `disable-model-invocation: true` (making it user-only); either way the Skill tool cannot call it. If `<target>` is **absent**, do NOT print the clean-bless banner and do NOT silently stop — take the **manual-fallback** path (below), then stop. Only the automatic handoff is skipped; the bless and frontmatter update are unaffected.

   **Manual-fallback (canonical).** Print this `🟡` line, substituting `<reason>`, then stop:

   ```
   🟡 validate: auto-continue unavailable (the bless itself is clean) — <reason>. Run the next stage yourself: invoke <target>, pointing it at <absolute path of the blessed file>.
   ```

   For the absent-target case, `<reason>` = `<target> isn't an invocable skill (not installed, or model-invocation disabled)`. This `🟡` is intentionally distinct from the "blessed with caveats" `🟡` earlier: that one means the bless had caveats; this one means the bless was clean but the handoff couldn't run. Keep the two separate — do not collapse them.

3. **If `<target>` is invocable, print the banner:**

   ```
   🟢 validate: clean bless, maximum confidence — auto-continuing to <next stage>.
   ```

4. **Invoke the next skill via the Skill tool.** For the skill's input, provide the blessed file's **resolved absolute path** — the same absolute path computed for `{spec_path}` during "Dispatch reviewers in parallel" (via `realpath` or `cd $(dirname) && pwd`), NOT the argument as it was typed, which may be relative — together with a one-line instruction telling the downstream skill to operate on that file (skills take free-form input text, not a path argument):

   - `KIND == spec` → invoke `superpowers:writing-plans` with input: the absolute spec path plus "build the implementation plan from this spec." The plan it produces can itself be re-validated by re-running this skill on the plan.
   - `KIND == plan` → invoke `superpowers:subagent-driven-development` with input: the absolute plan path plus "execute this plan, and when implementation is complete and green, ALWAYS finish by pushing the branch and opening a pull request — never merge, and never leave the work only on a local branch. Opening a PR is a hard requirement for any validate-driven auto-execution."

   Auto-continue proceeds whether the spec was committed (tracked path) or merely saved to disk (gitignored path) in "Persist the spec file" — in both cases a stable, blessed file is on disk for the downstream skill to read. If the invocation fails **after** the banner — the Skill call errors, the target isn't found, or it returns without acting on the input — take the **manual-fallback** path from step 2 with `<reason>` = `the handoff failed after it was announced`, so the run doesn't end in an ambiguous state.

### Plan→implementation override

On this clean-bless auto-continue path, validate goes STRAIGHT into `superpowers:subagent-driven-development` for a blessed plan. It does NOT present the usual "Subagent-Driven vs Direct Implementation" choice. This is a deliberate, scoped override of that default workflow ask: a clean bless on a plan is the explicit signal to proceed with subagent-driven execution. The ask still applies anywhere outside this auto-continue path (e.g., a blessed-with-caveats plan, where the operator drives the next step manually).

**Always finish with a PR.** Because this path runs autonomously end-to-end with no operator checkpoint before integration, the subagent-driven execution MUST conclude by pushing the branch and opening a pull request (via `superpowers:finishing-a-development-branch` / `gh pr create`). It must NEVER merge to the default branch and NEVER stop with the work only on a local branch. The operator reviews and merges the PR; auto-execution never merges. This holds even if the implementation, reviews, and tests are all green — green means "ready for a PR," not "ready to merge."

### Done

The skill exits after the report. Operator can re-run validate at any time; subsequent runs are stateless and re-scan against the current `HEAD`.
