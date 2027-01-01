#!/usr/bin/env bash
# test-no-positional-tokens.sh: no skill body may contain a positional token.
#
# Claude Code replaces `$N` and `$ARGUMENTS[N]` in a skill body with the Nth
# argument of the invocation (0-based), including inside inline code. A token
# with no argument at its index is left as written, so the damage only shows
# when a call carries enough arguments: polish-pr quoted an awk program that
# printed field two, and a three-argument call rendered it as the third
# argument. That went unnoticed for months of one-argument calls.
#
# A token escaped with a backslash is left alone by Claude Code and passes here.
#
# Usage: tests/skill-bodies/test-no-positional-tokens.sh [file...]
#        (no arguments: every SKILL.md and validate reviewer template)
# Exit:  0 none found, 1 some found, 2 the search did not read every file.

set -uo pipefail
# Nothing of the caller's may change what the search finds. Seen on 2027-01-01
# with the grep of macOS (BSD grep, GNU compatible, 2.6.0-FreeBSD): with
# GREP_OPTIONS=-q it printed no line for a file that holds a token and exited
# 0, and with LC_ALL=en_US.UTF-8 it matched nothing on a line that holds a byte
# which is no UTF-8 (\351) before the token, exited 1, and wrote nothing to
# stderr. Either way this test said `ok`. So the variable is taken out, and the
# search reads bytes: the pattern holds ASCII only. UNVERIFIED: what GNU grep
# does with either, which was not run.
unset GREP_OPTIONS

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)

if [ $# -gt 0 ]; then
  files=("$@")
else
  files=("$ROOT"/skills/*/SKILL.md "$ROOT"/skills/validate/*-reviewer.md)
fi

# The pattern is a literal regex, so the dollar signs must not expand.
# shellcheck disable=SC2016
hits=$(LC_ALL=C grep -nE '(^|[^\\])\$([0-9]|ARGUMENTS\[)' "${files[@]}"); searched=$?
# grep exits 1 where no line matches. Above 1 it did not read every file (one it
# cannot read, or no grep at all, which the shell answers with 127), and finding
# nothing is then no answer. What it found in the files it did read is printed
# all the same.
if [ "$searched" -gt 1 ]; then
  printf 'ERROR: the search did not read every file (grep exit %d), so nothing says that these files hold no positional token\n' "$searched" >&2
  if [ -n "$hits" ]; then printf 'In the files it did read:\n%s\n' "$hits" >&2; fi
  exit 2
fi
if [ -n "$hits" ]; then
  printf 'FAIL: positional tokens in skill bodies (argument substitution will replace them):\n%s\n' "$hits"
  exit 1
fi
printf 'ok: no positional tokens in %d skill bodies\n' "${#files[@]}"
