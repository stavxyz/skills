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
has   "a probe never prints a secret"                "$T" "never print a secret"
has   "literal identifiers are checked"              "$T" "an abbreviated, truncated, or invented value"
for q in "**Write then read.**" "**Identifier format.**" "**Credential reach.**" "**Propagation.**" "**Plan or tier.**"; do
  has "the sweep asks: $q" "$T" "$q"
done
has   "a silence is anchored to verbatim text"       "$T" "\`Claim\` is the verbatim sentence or step in the {kind} that performs the interaction"
has   "an unanswered question is annotated"          "$T" "UNVERIFIED: <the question>"
has   "a check that fails on correct work is graded" "$T" "a check that fails on correct work is the wrong result"
has   "the no-claims line accounts for external systems" "$T" "and touches no external system, output a single line"
has   "SKILL.md applies the correction, not the reality field" "$S" "**External-system findings**"
has   "and says which field"                         "$S" "\`reality\` is the evidence for it, not replacement text"
# Every placeholder the template uses is one SKILL.md fills in.
unknown="$(grep -oE '\{[a-z_]+\}' "$T" | sort -u | grep -vxE '\{(kind|spec_path|repo_root|head_sha)\}' || true)"
if [[ -z "$unknown" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: the template uses placeholders nothing fills in: %s\n' "$unknown"; fi

if [[ "$fail" -eq 0 ]]; then printf 'ok: %d reviewer-template cases passed\n' "$pass"; exit 0; fi
printf '%d passed, %d failed\n' "$pass" "$fail"; exit 1
