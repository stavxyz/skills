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
has   "a silence is anchored to verbatim text"       "$T" "\`Claim\` is one line of prose from the {kind}, verbatim"
has   "an unanswered question is annotated"          "$T" "UNVERIFIED: <the question>"
has   "a check that fails on correct work is graded" "$T" "a check that fails on correct work is the wrong result"
has   "the no-claims line accounts for external systems" "$T" "and touches no external system, output a single line"
has   "SKILL.md applies the correction for every fact-check finding" "$S" "**\`fact-check\` findings, all of them**"
has   "and never writes the evidence into the spec"  "$S" "and is never written into the spec"
lacks "the case that wrote the reality field over the claim" "$S" "replace verbatim with the verified reality"
has   "additive findings are applied first"          "$S" "**additive findings first**"
has   "an additive finding is never superseded"      "$S" "an additive finding (its \`suggested_correction\` contains its \`claim\`) is never superseded"
has   "an UNVERIFIED annotation blocks auto-continue" "$S" "\`UNVERIFIED:\` annotations in the spec after the edits = 0"
has   "a true assumption is not reported"            "$T" "The answer shows the steps work as written: **report nothing.**"
has   "could-not-establish is Important"             "$T" "**Important**, never Critical"
has   "one finding per question per system"          "$T" "Report at most one finding per question per external system"
has   "the anchor is never inside a code fence"      "$T" "It is never a line inside a code fence, a heading, or a table row"
has   "no credential is fetched"                     "$T" "Never fetch one from a password manager or keychain"
has   "a probe does not wait on a prompt"            "$T" "or it needs an approval or a prompt, which you do not wait for"
has   "evidence is redacted"                         "$T" "naming a credential by its variable and never by its value"
has   "a probe never prints a secret"                "$T" "Never print a secret"
has   "a GET is not proof of read-only"              "$T" "Being a GET does not make a call read-only"
has   "a display script is not a source"             "$T" "A script that formats for display"
has   "an external system is defined"                "$T" "The local filesystem, git, and the operating system are not"
has   "the reviewer lists its probes"                "$T" "## Probes run"
has   "SKILL.md shows the probes to the operator"    "$S" "Probes the fact-check reviewer ran:"
has   "the anchor is copied byte for byte"           "$T" "copied byte for byte, with no quotation marks or backticks added around it"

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

# Every placeholder the template uses is one SKILL.md fills in.
unknown="$(grep -oE '\{[a-z_]+\}' "$T" | sort -u | grep -vxE '\{(kind|spec_path|repo_root|head_sha)\}' || true)"
if [[ -z "$unknown" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: the template uses placeholders nothing fills in: %s\n' "$unknown"; fi

if [[ "$fail" -eq 0 ]]; then printf 'ok: %d reviewer-template cases passed\n' "$pass"; exit 0; fi
printf '%d passed, %d failed\n' "$pass" "$fail"; exit 1
