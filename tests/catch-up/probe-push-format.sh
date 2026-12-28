#!/usr/bin/env bash
# probe-push-format.sh DIR: what git's %(push) names for a branch whose pushes go to a second remote, under each
# push.default. It makes one new folder under DIR, reaches no network, and leaves the folder there.
# Usage: bash probe-push-format.sh /some/scratch/folder
set -uo pipefail
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1   # git's own defaults, whatever this machine sets
D="$(mktemp -d "${1:?usage: probe-push-format.sh DIR}/push-format.XXXXXX")" || exit 3
g() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
git init -q --bare "$D/r.git"; git -C "$D/r.git" symbolic-ref HEAD refs/heads/main
git init -q --bare "$D/fork.git"
git init -q "$D/o"; git -C "$D/o" symbolic-ref HEAD refs/heads/main; git -C "$D/o" remote add origin "$D/r.git"
echo a > "$D/o/a"; g -C "$D/o" add -A; g -C "$D/o" commit -qm start; g -C "$D/o" push -q origin main
git clone -q "$D/r.git" "$D/w"; git -C "$D/w" checkout -q -b topic; echo m > "$D/w/m"; g -C "$D/w" add -A; g -C "$D/w" commit -qm mine
git -C "$D/w" remote add fork "$D/fork.git"
git --version
show() { printf '%-58s %%(push) = [%s]   a push goes to: %s\n' "$1" "$(git -C "$D/w" for-each-ref --format='%(push)' refs/heads/topic)" \
  "$(g -C "$D/w" push --dry-run --porcelain 2>&1 | sed -n "s|^To $D/||p; s|^fatal: \(.*\)|refused (\1)|p" | head -1)"; }
for how in branch.topic.pushRemote remote.pushDefault; do
  git -C "$D/w" config "$how" fork
  show "$how=fork, push.default unset"
  for d in simple current matching upstream nothing; do git -C "$D/w" config push.default "$d"; show "$how=fork, push.default=$d"; done
  git -C "$D/w" config --unset push.default; git -C "$D/w" config --unset "$how"
done
git -C "$D/w" config branch.topic.pushRemote "$D/fork.git"; show "branch.topic.pushRemote=<an address>, push.default unset"
git -C "$D/w" config push.default current; show "branch.topic.pushRemote=<an address>, push.default=current"
