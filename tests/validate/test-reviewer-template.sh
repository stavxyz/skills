#!/usr/bin/env bash
# test-reviewer-template.sh: pins the fact-check reviewer's rules about
# external systems, and the line in SKILL.md that applies their findings.
#
# The template is prose a reviewer subagent follows, so there is no behavior
# to execute here. What can break silently is the wording: issue #21 came from
# one "or" that let documentation stand in for a probe of the live instance,
# and from the absence of any rule about what a plan leaves unsaid. These
# assertions fail if either comes back.
#
# Usage: tests/validate/test-reviewer-template.sh
# Exit:  0 all passed, 1 otherwise.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T="$ROOT/skills/validate/fact-check-reviewer.md"
S="$ROOT/skills/validate/SKILL.md"
pass=0; fail=0
has()  { if grep -qF -- "$3" "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n  missing from %s: %s\n' "$1" "$2" "$3"; fi; }
lacks() { if grep -qF -- "$3" "$2"; then fail=$((fail + 1)); printf 'FAIL: %s\n  present in %s: %s\n' "$1" "$2" "$3"; else pass=$((pass + 1)); fi; }

has   "instance state needs a probe"                 "$T" "a read-only probe of that instance is required and documentation is not an acceptable source"
has   "a failed probe is not a pass"                 "$T" "the claim is unverified: do not pass it on the strength of documentation"
lacks "the old rule that let docs stand in"          "$T" "run a read-only probe where checkable (a command, disk state), or fetch the official documentation"
has   "a probe never writes"                         "$T" "A probe never writes, deletes, publishes, or triggers anything on that system."
has   "literal identifiers are checked"              "$T" "an abbreviated, truncated, or invented value"
for q in "**Write then read.**" "**Identifier format.**" "**Credential reach.**" "**Propagation.**" "**Plan or tier.**"; do
  has "the sweep asks: $q" "$T" "$q"
done
has   "a silence is anchored to prose"               "$T" "**\`Claim\`**: prose from the {kind}, on one line"
has   "an unanswered question is annotated"          "$T" "UNVERIFIED: <the question>"
has   "a check that fails on correct work is graded" "$T" "a check that fails on correct work is the wrong result"
has   "the no-claims line accounts for external systems" "$T" "and touches no external system, output a single line"
has   "SKILL.md applies the correction for every fact-check finding" "$S" "**\`fact-check\` findings, all of them**"
has   "and never writes the evidence into the spec"  "$S" "and is never written into the spec"
lacks "the case that wrote the reality field over the claim" "$S" "replace verbatim with the verified reality"
has   "additive findings are applied first"          "$S" "**additive findings first**"
has   "superseded means the changed part was already replaced" "$S" "every part of the claim that this finding's correction changes was already replaced by an earlier Edit"
has   "an addition is never superseded"               "$S" "A correction that only adds text (it contains its claim) is never superseded by an Edit that did not add that text"
has   "a finding with work left is not superseded"   "$S" "**Overtaken, with work left**"
has   "the checker's line number wins a disagreement" "$S" "The earlier Edit stands: for a citation that is the checker's number"
has   "prose after a blank line is not applied"      "$S" "a blank line followed by a non-blank line that does not open a code fence"
has   "an UNVERIFIED annotation blocks auto-continue" "$S" "\`UNVERIFIED:\` annotations in the spec after the edits = 0"
has   "a true assumption is not reported"            "$T" "The answer shows the steps work as written: **report nothing.**"
has   "could-not-establish is Important"             "$T" "**Important**, never Critical"
has   "one finding per question per system"          "$T" "Report at most one finding per question per external system"
has   "the anchor is never inside a code fence"      "$T" "Never a line inside a code fence, a heading, or a table row"
has   "no credential is fetched"                     "$T" "Never fetch one from a password manager or keychain"
has   "a probe does not wait on a prompt"            "$T" "or it needs an approval or a prompt, which you do not wait for"
has   "evidence is redacted"                         "$T" "naming a credential by its variable and never by its value"
has   "a probe never prints a secret"                "$T" "Never print a secret"
has   "a GET is not proof of read-only"              "$T" "Being a GET does not make a call read-only"
has   "a display script is not a source"             "$T" "A script that formats for display"
has   "an external system is defined"                "$T" "The local filesystem, git, and the operating system are not"
has   "the reviewer lists its probes"                "$T" "## Probes run"
has   "the split ignores headings inside a fence"    "$S" "Split at each line outside a code fence that starts with \`### \`"
has   "stray headings and separators are trimmed"    "$S" "remove from its end, repeatedly, blank lines and any line outside a code fence that is \`---\` or starts with \`## \`"
has   "a correction that adds a section goes to the operator" "$S" "do not apply it: add the finding to \`UNAPPLIED_FINDINGS\`"
has   "every block is counted, bad severities too"   "$S" "must equal the number of blocks (findings parsed, plus both classes of parse failure, plus any block step 5 falls back on)"
has   "a corrected value is not matched again"       "$S" "already contains this finding's whole \`suggested_correction\`"
has   "other findings on an edited line still count" "$S" "Any other occurrence counts, including one in a line an earlier Edit changed"
has   "wrong values on one line are separate findings" "$T" "Two wrong values on one line are two findings with separate claims"
has   "an additive finding is never replace_all"     "$S" "never for an additive finding"
has   "a Claim is the smallest unique part of its line" "$T" "The smallest part of that line that holds the wrong text and occurs once in the file"
has   "a wrapped wrong statement is one finding"     "$T" "report the line that carries the false part and rewrite it so the sentence is true"
has   "corrections to a wrapped statement compose"   "$T" "write the corrections so the sentence reads correctly with all of them applied"
has   "an unverified wrapped statement is one finding" "$T" "An unverified statement that wraps (Hard rule 1) gets one finding, on its first line"
has   "a non-unique anchor is extended, not moved"   "$T" "extend it leftward along its own line until it occurs once"
has   "the trailing sections match loosely"          "$S" "(ignoring case)"
has   "a non-unique additive placement is widened"   "$S" "widen \`old_string\` and \`new_string\` with the neighbouring text"
has   "the reviewer adds no other ## heading"        "$T" "Use no \`## \` heading other than the two named here"
has   "could-not-verify findings are listed"          "$S" "List every finding in \`COULD_NOT_VERIFY\` under a \"Could not verify:\" subsection"
has   "an answered annotation is reported by its answer" "$T" "Once you can answer it, report by the answer"
has   "unapplied findings are listed in the report"  "$S" "List every finding in \`UNAPPLIED_FINDINGS\` under an \"Unapplied:\" subsection"
has   "a correction equal to its claim gets no Edit" "$S" "Skip second, if the correction changes nothing"
lacks "no reference to the removed mechanical-drift case" "$S" "mechanical-drift bullet"
has   "an unverifiable Low claim keeps its text"     "$T" "a \`Suggested correction\` that is the claim's text unchanged"
has   "SKILL.md shows the probes to the operator"    "$S" "Probes the fact-check reviewer ran:"
has   "every Claim is one line, copied byte for byte" "$T" "Text from a single line of the file, copied byte for byte"
has   "an anchor ends at the sentence's punctuation" "$T" "ending at that sentence's final punctuation or at the colon that introduces a fence"
has   "an annotation stays out of a code span too"   "$T" "inside a code fence or a code span"
has   "a verified annotation is removed"             "$T" "the claim without the annotation"
has   "the report has an unverified-annotations row" "$S" "Unverified annotations: <X>"

# The fixture for these rules: its stand-in system behaves as the fixture's
# README says, and cannot be changed by running the plan.
F="$ROOT/tests/validate-fixtures"
CMS="$F/instance-state/cms.py"
tmp="$(mktemp -d)"
cp "$F/instance-state/data.json" "$tmp/data.json"
ck() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n  want: %s\n  got:  %s\n' "$1" "$2" "$3"; fi; }
python3 "$CMS" set k3Vq8ZtL0pWxYc2RmN7hGd bio x >/dev/null 2>&1; ck "set refuses the checked-in data" 3 "$?"
python3 "$CMS" publish k3Vq8ZtL0pWxYc2RmN7hGd >/dev/null 2>&1; ck "publish refuses the checked-in data" 3 "$?"
ck "the checked-in rows are all published" 3 "$(python3 "$CMS" rows artists | grep -c '"state": "published"')"
python3 "$CMS" rows nosuch >/dev/null 2>&1; ck "an unknown table is an error, not an empty answer" 1 "$?"
ids="$(grep -oE 'cms\.py set [A-Za-z0-9]+' "$F/fixture-instance-state.md" | awk '{print $3}')"
ck "the plan has three ids" 3 "$(grep -c . <<<"$ids")"
for id in $ids; do
  ck "plan id $id is 8 characters" 8 "${#id}"
  ck "plan id $id is a prefix of exactly one real id" 1 "$(grep -c "\"id\": \"$id" "$tmp/data.json")"
  CMS_DATA="$tmp/data.json" python3 "$CMS" set "$id" bio x >/dev/null 2>&1; ck "set with truncated id $id fails" 1 "$?"
done
CMS_DATA="$tmp/data.json" python3 "$CMS" set k3Vq8ZtL0pWxYc2RmN7hGd bio "Painter." >/dev/null 2>&1; ck "set with the real id works on a copy" 0 "$?"
ck "a written row is hidden from the published read" 2 "$(CMS_DATA="$tmp/data.json" python3 "$CMS" rows artists | grep -c .)"
CMS_DATA="$tmp/data.json" python3 "$CMS" publish k3Vq8ZtL0pWxYc2RmN7hGd >/dev/null 2>&1
ck "and visible again once published" 3 "$(CMS_DATA="$tmp/data.json" python3 "$CMS" rows artists | grep -c .)"

# The parsing rule SKILL.md states, executed: the trailing sections do not
# leak into the last finding's correction, and the label form the template
# writes is the one the field pattern matches.
parsed="$(python3 - <<'PY'
import re
out = """## Findings

### Critical: one
**Location:** a.md:1
**Claim:** Task 2 verifies.
**Reality:** nothing publishes
**Suggested correction:** Task 2 verifies. Publish first:

```
### Task 3: this heading is inside a fence
## so is this
```

---

## Important

### Bogus: not a severity
**Location:** a.md:9

### Critical: two
**Location:** a.md:2
**Claim:** Set the rows:
**Reality:** probe says drafts
**Suggested correction:** Set the rows: Publish each row.

## Summary

Two findings.

## Probes Run:

- cms.py rows artists

## suggestions

Consider batching.
"""
FENCE = re.compile(r"\s*(```|~~~)[^`]*$")
TRAIL = re.compile(r"## (Probes run|Suggestions):?\s*$", re.I)
lines = out.split("\n")
blocks, cur, fence, headings = [], None, False, 0
for line in lines:
    if FENCE.match(line):
        fence = not fence
    elif not fence and line.startswith("### "):
        cur = [line]; blocks.append(cur); headings += 1
        continue
    elif not fence and TRAIL.match(line):
        cur = None; continue
    if cur is not None:
        cur.append(line)
def fenced_lines(b):
    inside, f = set(), False
    for n, l in enumerate(b):
        if FENCE.match(l): f = not f
        elif f: inside.add(n)
    return inside
def trim(b):
    # SKILL.md step 1: remove from the end, repeatedly, blank lines and any
    # unfenced line that is --- or starts with "## ".
    while len(b) > 1:
        last = b[-1]
        if (len(b) - 1) not in fenced_lines(b) and (last.strip() in ("", "---") or last.startswith("## ")):
            b.pop()
        else:
            break
    return "\n".join(b)
def unplaceable(correction):
    b = correction.split("\n"); inside = fenced_lines(b)
    if any(l.startswith("## ") and n not in inside for n, l in enumerate(b) if n > 0):
        return True
    return any(b[n].strip() == "" and n not in inside and n + 1 < len(b) and b[n + 1].strip() != "" and not FENCE.match(b[n + 1])
               for n in range(len(b)))
bs = [trim(b) for b in blocks]
field = lambda b: (re.search(r"^\*\*(Suggested correction):?\*\*:?\s*(.+?)(?=^\*\*|\Z)", b, re.M | re.S) or [None]*3)[2]
print(len(bs), headings)
c0 = field(bs[0]).strip()
print("fence-kept" if "inside a fence" in c0 and c0.endswith("```") else "fence-lost")
print("stray-heading-out" if "## Important" not in c0 and "---" not in c0.split("```")[-1] else "stray-heading-in")
c2 = field(bs[2]).strip()
print("summary-goes-to-operator" if unplaceable(c2) and c2.startswith("Set the rows: Publish each row.") else "summary-applied")
print("unplaceable" if unplaceable(c0) else "placeable")
print("heading-fix-placeable" if not unplaceable("## Changes to `src/new.py`") else "heading-fix-held")
print("trailing-prose-held" if unplaceable("Set the rows: Publish each row.\n\nThat is everything I found.") else "trailing-prose-applied")
print("hash-summary-held" if unplaceable("fix two\n\n# Summary\n\nTwo findings.") else "hash-summary-applied")
m = re.search(r"^## Probes run:?\n(.*?)(?=^## |\Z)", out, re.M | re.S | re.I)
print("probes-kept" if m and "cms.py rows artists" in m.group(1) else "probes-lost")
PY
)"
ck "blocks split outside fences, a bad-severity block still counts, a stray heading is trimmed, a closing summary with a body is not applied, and the trailing sections do not leak" "3 3
fence-kept
stray-heading-out
summary-goes-to-operator
placeable
heading-fix-placeable
trailing-prose-held
hash-summary-held
probes-kept" "$parsed"

# Step 2's two classes, executed on the pairs reviewers reproduced: a finding
# is superseded when the earlier Edit replaced every part of the claim that
# its correction changes, and overtaken when its correction also changes text
# the earlier Edit left alone.
classes="$(python3 - <<'PY'
import difflib
def changed(claim, correction):
    spans = []
    for op, a0, a1, _, _ in difflib.SequenceMatcher(None, claim, correction, autojunk=False).get_opcodes():
        if op != "equal":
            spans.append((a0, a1))
    return spans
def classify(pre, earlier_old, claim, correction):
    start = pre.index(claim); e0 = pre.index(earlier_old); e1 = e0 + len(earlier_old)
    if claim in correction and len(correction) > len(claim):
        return "overtaken"   # it only adds text, and the earlier Edit did not add it
    for a0, a1 in changed(claim, correction):
        if a0 == a1:   # an insertion: covered only strictly inside the text of the earlier Edit
            if not (e0 < start + a0 < e1):
                return "overtaken"
        elif not (e0 <= start + a0 and start + a1 <= e1):
            return "overtaken"
    return "superseded"
line = "The helper at `src/app.py:5-6` (`def handle`) retries 3 times."
cite = "`src/app.py:5-6` (`def handle`)"
print(classify(line, cite, "src/app.py:5-6", "src/app.py:2-3"))                    # a range, where the checker wrote :2
print(classify(line, cite, "`src/app.py:5-6` (`def handle`)", "`src/app.py:2` (`def handle`)"))  # identical
print(classify(line, cite, line, "The helper at `src/app.py:2` (`def handle`) retries 5 times."))  # also fixes a value
anchor = "The helper at `src/app.py:5-6` (`def handle`)"
print(classify(line, cite, anchor, anchor + " Rows are drafts; publish first."))        # an addition whose anchor ends in the replaced citation
print(classify(line, cite, "`def handle`) retries", "`def handle`)_retries"))            # changes the character just past the citation
print("still-found" if "retries 3 times" in line.replace(cite, "`src/app.py:2` (`def handle`)") else "lost")  # a claim the citation Edit never touched
PY
)"
ck "a differing correction for the same citation is superseded; a finding that also fixes a value, or only adds text, is overtaken; an untouched claim is still found" "superseded
superseded
overtaken
overtaken
overtaken
still-found" "$classes"

# The count guard fires when a parser loses or invents a block: a split that
# is not fence-aware sees a heading inside a fenced correction as a block.
guard="$(python3 - <<'PY'
import re
out = "\n".join(["### Low: one", "**Suggested correction:** x", "```", "### Task 3: in a fence", "```", "", "### Low: two", "**Suggested correction:** y", ""])
FENCE = re.compile(r"\s*(```|~~~)[^`]*$")
unfenced, f = 0, False
for line in out.split("\n"):
    if FENCE.match(line): f = not f
    elif not f and line.startswith("### "): unfenced += 1
naive = len(re.split(r"^### ", out, flags=re.M)) - 1
print(unfenced, naive, "guard-blocks" if unfenced != naive else "guard-silent")
PY
)"
ck "the count guard catches a split that ignored a fence" "2 3 guard-blocks" "$guard"

# The UNVERIFIED count SKILL.md gives, run as written: fenced text and the
# bare marker in a code span do not count; an annotation inside a span does.
cnt_cmd="$(grep -o "awk '/\^\[\[:space:\]\]\*.*END{print n+0}'" "$S" | head -n 1)"
printf 'Rows are drafts. UNVERIFIED: is a write visible?\nThe marker `UNVERIFIED:` is named here.\nLimit is `UNVERIFIED: 500 rows`.\n```\nUNVERIFIED: in a fence\n```\n```inline``` starts this prose line.\nUNVERIFIED: after an inline span that looks like a fence\n' > "$tmp/doc.md"
if [[ -n "$cnt_cmd" ]]; then ck "the UNVERIFIED count command counts 3 of 5" 3 "$(eval "$cnt_cmd \"$tmp/doc.md\"")"; else fail=$((fail + 1)); echo "FAIL: SKILL.md does not give the UNVERIFIED count command"; fi

# The "clean" fixture is only clean if what it names exists in this repository.
clean_files="$(grep -oE '`(skills|tests)/[A-Za-z0-9_./-]+`' "$F/fixture-clean.md" | tr -d '`' | sort -u)"
ck "the clean fixture names two files" 2 "$(grep -c . <<<"$clean_files")"
for f in $clean_files; do
  if [[ -f "$ROOT/$f" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: fixture-clean.md names a file that does not exist: $f"; fi
done
has "the clean fixture's function exists" "$ROOT/skills/validate/check-citations.py" "def citations("
has "the clean fixture's variable exists" "$ROOT/tests/validate/test-citations.sh" 'CHECKER="$REPO_ROOT/skills/validate/check-citations.py"'

# Every placeholder the template uses is one SKILL.md fills in.
unknown="$(grep -oE '\{[a-z_]+\}' "$T" | sort -u | grep -vxE '\{(kind|spec_path|repo_root|head_sha)\}' || true)"
if [[ -z "$unknown" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: the template uses placeholders nothing fills in: %s\n' "$unknown"; fi

if [[ "$fail" -eq 0 ]]; then printf 'ok: %d reviewer-template cases passed\n' "$pass"; exit 0; fi
printf '%d passed, %d failed\n' "$pass" "$fail"; exit 1
