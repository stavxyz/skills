#!/usr/bin/env bash
# probe-push-format.sh DIR: where does git say a push of a branch goes? For each setup it prints what git names for the
# branch as %(push), %(push:remotename), and %(push:remoteref), and where `git push --dry-run` goes. The setups: a
# second remote named by branch.<name>.pushRemote or by remote.pushDefault, under each push.default; an address in
# place of that remote; no push setting at all, with one remote, with two of which one is named origin, with two of
# which neither is, and with a remote of the branch's own; and a push setting of the remote that renames the branch
# (remote.<name>.push), with the remote set to fetch every branch and one branch only.
# It makes one new folder under DIR, reaches no network, and leaves the folder there.
# Usage: bash probe-push-format.sh /some/scratch/folder
set -uo pipefail
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1   # git's own defaults, whatever this machine sets
D="$(mktemp -d "${1:?usage: probe-push-format.sh DIR}/push-format.XXXXXX")" || exit 3
g() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
git init -q --bare "$D/r.git"; git -C "$D/r.git" symbolic-ref HEAD refs/heads/main
git init -q --bare "$D/fork.git"
git init -q "$D/o"; git -C "$D/o" symbolic-ref HEAD refs/heads/main; git -C "$D/o" remote add origin "$D/r.git"
echo a > "$D/o/a"; g -C "$D/o" add -A; g -C "$D/o" commit -qm start; g -C "$D/o" push -q origin main
# The fork holds a branch topic already, pushed from a checkout that has no remote for the fork: push.default=matching
# pushes only a branch that both ends have, and the checkouts below are to hold no record of it.
g -C "$D/o" push -q "$D/fork.git" main:topic
checkout() { git clone -q "$D/r.git" "$D/$1"; git -C "$D/$1" checkout -q -b topic; echo m > "$D/$1/m"; g -C "$D/$1" add -A; g -C "$D/$1" commit -qm mine; }
checkout w; git -C "$D/w" remote add fork "$D/fork.git"
git --version
show() { # show CHECKOUT LABEL
  printf '%-62s %%(push) = [%s]  remotename = [%s]  remoteref = [%s]  a push goes to: %s\n' "$2" \
    "$(git -C "$D/$1" for-each-ref --format='%(push)' refs/heads/topic)" \
    "$(git -C "$D/$1" for-each-ref --format='%(push:remotename)' refs/heads/topic | sed "s|^$D/.*|<the address>|")" \
    "$(git -C "$D/$1" for-each-ref --format='%(push:remoteref)' refs/heads/topic)" \
    "$(g -C "$D/$1" push --dry-run --porcelain 2>&1 | sed -n "s|^To $D/||p; s|^fatal: \(.*\)|refused (\1)|p" | head -1)"; }
for how in branch.topic.pushRemote remote.pushDefault; do
  git -C "$D/w" config "$how" fork
  show w "$how=fork, push.default unset"
  for d in simple current matching upstream nothing; do git -C "$D/w" config push.default "$d"; show w "$how=fork, push.default=$d"; done
  git -C "$D/w" config --unset push.default; git -C "$D/w" config --unset "$how"
done
git -C "$D/w" config branch.topic.pushRemote "$D/fork.git"; show w "branch.topic.pushRemote=<an address>, push.default unset"
git -C "$D/w" config push.default current; show w "branch.topic.pushRemote=<an address>, push.default=current"
git -C "$D/w" config --unset branch.topic.pushRemote
# No push setting. push.default is current in these rows, so that git says where it would push and does not refuse.
show w "no push setting, remotes origin and fork"
git -C "$D/w" remote rename origin upstream 2>/dev/null; show w "no push setting, remotes upstream and fork"
git -C "$D/w" config branch.topic.remote fork; git -C "$D/w" config branch.topic.merge refs/heads/other
show w "no push setting, the branch's own remote is fork"
checkout one; git -C "$D/one" config push.default current; show one "no push setting, one remote, named origin"
git -C "$D/one" remote rename origin upstream 2>/dev/null; show one "no push setting, one remote, named upstream"
# A push setting of the remote renames the branch. push.default is unset again.
checkout ren; git -C "$D/ren" config remote.origin.push 'refs/heads/*:refs/heads/me/*'; show ren "remote.origin.push renames the branch"
git -C "$D/ren" remote set-branches origin main; show ren "the same, and origin is set to fetch main only"
git -C "$D/ren" remote rename origin upstream 2>/dev/null; show ren "the same, and the one remote is named upstream"
git -C "$D/ren" config remote.upstream.push 'refs/heads/topic:refs/for/main'; show ren "remote.upstream.push names a ref outside refs/heads"
