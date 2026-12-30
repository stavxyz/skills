#!/usr/bin/env bash
# probe-recipe-depth.sh DIR: does the copy of the base that SKILL.md gives work with --depth 1 added to its fetch?
# It builds a remote under DIR and tries the copy from a full checkout, a shallow one, one whose base commit is no
# ref's tip any more, and one cloned with --filter=blob:none, each with and without --depth 1. It writes only under DIR.
# It reaches no network, and leaves what it made there.
# Usage: bash probe-recipe-depth.sh /some/scratch/folder
set -uo pipefail
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
# The usage message ends only the command substitution it is in, so the exit is what stops the script.
D="$(mktemp -d "${1:?usage: probe-recipe-depth.sh DIR}/recipe-depth.XXXXXX")" || exit 3
gg() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
git init -q --bare "$D/r.git"; git -C "$D/r.git" symbolic-ref HEAD refs/heads/main; git -C "$D/r.git" config uploadpack.allowFilter true
git init -q "$D/o"; git -C "$D/o" symbolic-ref HEAD refs/heads/main; git -C "$D/o" remote add origin "$D/r.git"
for n in 1 2 3 4 5; do printf '%s\n' "$n" > "$D/o/a.txt"; gg -C "$D/o" add -A; gg -C "$D/o" commit -q -m "c$n"; done
gg -C "$D/o" push -q origin main; tip="$(git -C "$D/o" rev-parse HEAD)"; older="$(git -C "$D/o" rev-parse HEAD~2)"
git clone -q "$D/r.git" "$D/full"; git clone -q --depth 1 "file://$D/r.git" "$D/shallow"; git clone -q --filter=blob:none "file://$D/r.git" "$D/blobless"
try() { # try NAME REPO COMMIT EXTRA...
  local name="$1" repo="$2" commit="$3"; shift 3
  local to; to="$(mktemp -d "$D/copy.XXXXXX")"
  git init --quiet "$to/base" && git -C "$to/base" fetch --quiet "$@" --update-shallow "$repo" "$commit" 2>"$to/err" && git -C "$to/base" checkout --quiet --detach FETCH_HEAD 2>>"$to/err"
  printf '%-58s exit %s  a.txt=%s  commits in the copy=%s  %s\n' "$name [$*]" "$?" "$(cat "$to/base/a.txt" 2>/dev/null)" "$(git -C "$to/base" rev-list --count HEAD 2>/dev/null)" "$(head -n 1 "$to/err" | cut -c1-90)"
}
# The case the skill meets: the base moved, and the checkout fetched the new commit and never checked it out.
printf '6\n' > "$D/o/a.txt"; gg -C "$D/o" add -A; gg -C "$D/o" commit -q -m c6; gg -C "$D/o" push -q origin main; new="$(git -C "$D/o" rev-parse HEAD)"
for kind in full shallow blobless; do git -C "$D/$kind" fetch -q origin main; done
git --version
for extra in "" "--depth 1"; do
  # shellcheck disable=SC2086  # one word or two
  { try "full checkout, the tip it has checked out" "$D/full" "$tip" $extra
    try "full checkout, a commit that is no tip" "$D/full" "$older" $extra
    try "full checkout, a commit it only fetched" "$D/full" "$new" $extra
    try "shallow checkout, a commit it only fetched" "$D/shallow" "$new" $extra
    try "blobless checkout, the tip it has checked out" "$D/blobless" "$tip" $extra
    try "blobless checkout, a commit it only fetched" "$D/blobless" "$new" $extra
    (cd "$D/full" && try "full checkout, given as a relative path" . "$new" $extra); }
done
