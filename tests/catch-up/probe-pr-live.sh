#!/usr/bin/env bash
# probe-pr-live.sh: do `catch-up-check.py pr` and `related` still read what GitHub and gh give today?
#
# Usage: tests/catch-up/probe-pr-live.sh OWNER/REPO NUMBER
# Runs both subcommands on a real pull request (`pr` asking about everything
# since the year 2000, `related` about the last 7 days, since it reads every
# pull request merged since then), and compares what they print with a second reading made
# another way (`gh pr view`, which asks GitHub's GraphQL API, where `pr` asks
# its REST API): the state, the head commit, how many comments and commits
# there are, how many comments sit on the diff, and how many issues it
# closes. Give it a pull request that has comments on its diff when the
# question is whether those are still read. It prints how many reviews each
# reading found and does not compare them, since the two count a review's
# replies differently. It only reads, as whoever gh is signed in as. On a
# pull request of ordinary size that is ten calls: two of its own, five by
# `pr`, and three by `related`. A long thread costs more (the timeline, the
# comments on the diff, and the files come 100 to a call), and so does a busy
# week (merged pull requests come 50 to a call, and each one that moves a
# file or changes over 100 costs one more). Exit 0 if every comparison holds,
# 1 if one does not, 3 if gh is missing or the pull request cannot be read.
#
# Run it after a gh update, when a test with the stub passes and a real run
# looks wrong, and after changing what `pr` or `related` reads: the tests in
# test-catch-up-check.sh use canned answers, so they cannot notice GitHub or
# gh changing the shape of a real one.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/skills/catch-up/catch-up-check.py"
[[ $# -eq 2 && "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ && "$2" =~ ^[1-9][0-9]*$ ]] || { sed -n '2,21p' "${BASH_SOURCE[0]}" >&2; exit 3; }
command -v gh >/dev/null || { echo "gh is not installed" >&2; exit 3; }
slug=$1; number=$2
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
count() { grep -c -- "$2" <<<"$1" || true; }

seen="$(gh pr view "$number" --repo "$slug" --json state,headRefOid,comments,commits,reviews,closingIssuesReferences \
  --jq '[.state, .headRefOid, (.comments | length), (.commits | length), (.reviews | length), (.closingIssuesReferences | length)] | @tsv')" \
  || { echo "gh could not read $slug#$number as a pull request" >&2; exit 3; }
IFS=$'\t' read -r state head comments commits reviews closes <<<"$seen"

o="$(PYTHONDONTWRITEBYTECODE=1 python3 "$C" pr "$slug" "$number" --since 2000-01-01 --head "$head")"; rc=$?
is "pr: exit (everything since 2000 is something)" "$rc" 1
is "pr: it is a pull request" "$(count "$o" "^is	pull request	$slug#$number	")" 1
is "pr: state" "$(awk -F'\t' '$1 == "state" {print toupper($2)}' <<<"$o" | sed 's/, A DRAFT$//')" "$state"
is "pr: head commit" "$(awk -F'\t' '$1 == "head" {print $2}' <<<"$o")" "$head"
is "pr: the head it was told is the head, so no note" "$(count "$o" '^note	the head is not')" 0
is "pr: comments" "$(awk -F'\t' '$1 == "event" && $4 == "commented"' <<<"$o" | wc -l | xargs)" "$comments"
if [[ "$commits" -lt 100 ]]; then
  is "pr: commits" "$(awk -F'\t' '$1 == "event" && $4 == "committed"' <<<"$o" | wc -l | xargs)" "$commits"
else
  echo "not compared: gh pr view lists at most 100 commits, and this pull request has that many or more"
fi
on_diff="$(gh api --paginate "repos/$slug/pulls/$number/comments" --jq '.[].id' | wc -l | xargs)" || on_diff="unread"
is "pr: comments on the diff, against GitHub's own list of them" "$(awk -F'\t' '$1 == "event" && $4 == "comment on the diff"' <<<"$o" | wc -l | xargs)" "$on_diff"
echo "reviews: gh pr view counts $reviews, and pr printed $(awk -F'\t' '$1 == "event" && $4 == "reviewed"' <<<"$o" | wc -l | xargs) reviewed entries (not compared)"
echo "pushes: pr printed $(count "$o" '^push	') push line(s) and $(count "$o" '^note	pushes to') note(s) that they could not be read"
is "pr: a verdict line ends it" "$(tail -n 1 <<<"$o" | cut -c1-9)" "VERDICT: "

week="$(python3 -c 'from datetime import datetime, timedelta, timezone; print((datetime.now(timezone.utc) - timedelta(days=7)).strftime("%Y-%m-%dT%H:%M:%SZ"))')"
o="$(PYTHONDONTWRITEBYTECODE=1 python3 "$C" related "$slug" "$number" --since "$week")"; rc=$?
# With no news in what it read, a list it read only in part is "could not tell": a pull request with over 100 files of its own is one.
cut_short="$(count "$o" '^note	only [0-9]* of the [0-9]* ')"
is "related: exit is 0 or 1, or 3 with a note that a list was read in part" "$([[ "$rc" -eq 0 || "$rc" -eq 1 || ( "$rc" -eq 3 && "$cut_short" -gt 0 ) ]] && echo yes || echo "no: $rc")" yes
is "related: it is a pull request" "$(count "$o" "^is	pull request	$slug#$number$")" 1
is "related: issues it closes" "$(count "$o" '^closes	')" "$closes"
is "related: a verdict line ends it" "$(tail -n 1 <<<"$o" | cut -c1-9)" "VERDICT: "

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
