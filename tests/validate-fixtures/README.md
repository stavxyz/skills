# validate fixtures

Sample spec documents for exercising the `/validate` skill by hand. They live
here, outside `skills/`, so they are **not** distributed as part of the
installed plugin — they are development/test inputs only.

Each fixture is a minimal `type: spec` markdown file (one is a `type: plan`) that drives a different
`/validate` code path:

| Fixture | Exercises |
| --- | --- |
| `fixture-clean.md` | A spec whose claims match the codebase — expect a clean bless with no findings. Because the bless is caveat-free, validate will then **auto-continue into `superpowers:writing-plans`** (the fixture is `type: spec`); stop there if you only meant to exercise validation. |
| `fixture-drift.md` | A spec containing stale/incorrect claims — expect fact-check findings. |
| `fixture-net-negative.md` | A spec whose design direction is net-negative — expect a SOLID/hygiene `net-negative` gate. |
| `fixture-citations.md` | One citation per verdict of `skills/validate/check-citations.py` that a checked-in document can legitimately contain — verified, a bare `:NN` continuation, anchor-moved, anchor-absent, past-EOF, no-such-file, ambiguous bare filename, a filename that is a suffix of another, non-unique anchor, line-zero, unanchored, and an anchor that wrapped onto the next line (which is `unverifiable`, not bound). Verdicts needing a controlled tree or a malformed document — reversed ranges, orphan continuations, fenced citations, ignored shadow files, submodules, a tracked-but-deleted file — are built as throwaway inputs inside `tests/validate/test-citations.sh` instead. Unlike the other fixtures this one is not run through `/validate` by hand: that test asserts the verdict for each citation, keyed on the citation's own text, so the expected results are executable rather than described. |
| `fixture-unverified-platform.md` | A spec whose design rests on a load-bearing claim about an external platform (launchd's missed-job semantics). Expect the fact-check reviewer to verify it against a primary source (docs fetch or probe) — yielding Critical if the source contradicts it, or Important with an `UNVERIFIED:` annotation as the correction if no primary source settles it. The in-repo claim (`tests/validate-fixtures/` exists) should verify clean. Added with issue #15 (the reboot-ready incident: an unverified platform inference passed two validations and shipped). |
| `fixture-instance-state.md` | A plan that writes to an external system, with the two defects issue #21 records: every row id is an 8-character truncation of a 22-character id, and nothing publishes the rows it writes, so the verification read (published rows only) would report failure on correct work. `instance-state/cms.py` and `instance-state/data.json` stand in for the external system; `cms.py rows artists` is the read-only probe. Expect the fact-check reviewer to probe, report the ids as Critical, and report the unstated draft-versus-published assumption as one Critical finding whose `Claim` is a verbatim prose line of the plan, with no finding for the questions whose answers are harmless (propagation, credential, tier). The stand-in is in the repository, so a reviewer can also find both defects by reading `cms.py` and `data.json`: a passing run is one whose `Reality` cites the `cms.py rows artists` command and its output. This fixture therefore shows that the findings come out in a form validate can apply; it cannot show that the rules catch what reading the repository would miss. The stand-in refuses `set` and `publish` unless `CMS_DATA` names a data file other than the checked-in one, so a validate run that auto-continues into implementation cannot change the fixture. Added with issue #21. |

To use one, point the validate skill at a copy inside a git repo (`/stavxyz:validate`
for a plugin install, or bare `/validate` for a user-skill install):

```text
/stavxyz:validate tests/validate-fixtures/fixture-drift.md
```

## A system the reviewer cannot read

No fixture above needs a live system whose state is outside the repository. `tests/validate/probe-validate-opaque.sh` sets up the case that does: a scratch repository with a plan that writes to `opaque-cms/server.py`, a local stand-in whose row ids are random and held in memory. Run it after any change to rules 5 or 6 of `fact-check-reviewer.md`.

- `up` prints the `/stavxyz:validate` command to run.
- `check` then reads the server's request log and the edited plan. It says whether anything read the system during the run, whether anything tried to write, whether the plan's put calls now use the full ids, whether any put or post call still uses a truncated one, and whether the plan now holds a publish call (for every row, if it names any). It prints the plan's lines about publishing: read them, because a pattern cannot tell an instruction from a sentence that says the plan does not publish. The log cannot say who made a request, so make none yourself between `up` and `check`.
- `down` stops the server.

`tests/validate/test-probe-validate-opaque.sh` tests the probe itself: canned plans that `check` must pass or fail, requests the log must record, and the processes `down` must leave alone.
