#!/usr/bin/env bash
# probe-push-format.sh DIR: where does git say a push of a branch goes? For each setup it prints what git names for the
# branch as %(push), %(push:remotename), and %(push:remoteref), and where `git push --dry-run` goes. The setups: a
# second remote named by branch.<name>.pushRemote or by remote.pushDefault, under each push.default; an address in
# place of that remote; no push setting at all, with one remote, with two of which one is named origin, with two of
# which neither is, and with a remote of the branch's own; a push setting of the remote that renames the branch
# (remote.<name>.push), with the remote set to fetch every branch and one branch only; each form such a setting can
# name the branch in, and two settings that fit, with the refs a push writes; a place with no refs/ before it when the
# remote holds a branch or a tag that the name fits; a setting that begins with ^ beside a pattern, naming the branch
# here, the ref there by its full name, by a short one, and by a pattern; and an address that
# url.<base>.insteadOf rewrites, fetched as it is, by a made-up name, and beside a setting that rewrites it to itself.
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
# The forms a push setting can name the branch in, and two settings that fit it. The second line of each row is the
# refs that `git push` writes on the remote: %(push:remoteref) names one of them for some of the forms only.
checkout form
writes() { printf '%-62s a push writes: %s\n' "" "$(g -C "$D/${1:-form}" push --dry-run --porcelain 2>&1 | awk -F'\t' 'NF >= 3 { sub(/^[^:]*:/, "", $2); printf "%s ", $2 }')"; }
for value in 'topic:me/topic' 'topic:refs/heads/me/topic' 'heads/topic:me/topic' 'refs/heads/topic:me/topic' 'HEAD:refs/heads/me/topic' '@:me/topic' 'refs/heads/t*c:refs/heads/me/t*c'; do
  git -C "$D/form" config --replace-all remote.origin.push "$value"; show form "remote.origin.push=$value"; writes
done
git -C "$D/form" config --replace-all remote.origin.push 'refs/heads/topic:refs/heads/a'; git -C "$D/form" config --add remote.origin.push 'topic:b'
show form "two push settings that fit the branch"; writes
# A place with no refs/ before it, when the remote holds a ref that the name fits: git pushes to that ref, and to a
# branch of the name as it is written when there is none. Then a setting that begins with ^, beside a pattern.
checkout dst; git -C "$D/dst" config remote.origin.push 'topic:heads/held'
show dst "remote.origin.push=topic:heads/held, and no branch held there"; writes dst
g -C "$D/o" push -q origin main:refs/heads/held; show dst "the same, and the remote has a branch held"; writes dst
g -C "$D/o" push -q origin main:refs/tags/pub; git -C "$D/dst" config --replace-all remote.origin.push 'topic:pub'
show dst "remote.origin.push=topic:pub, and the remote has a tag pub"; writes dst
git -C "$D/dst" config --replace-all remote.origin.push 'refs/heads/*:refs/heads/me/*'; git -C "$D/dst" config --add remote.origin.push '^refs/heads/topic'
show dst "a pattern that fits the branch, beside ^refs/heads/topic"; writes dst
git -C "$D/dst" config --replace-all remote.origin.push 'refs/heads/*:refs/heads/me/*'; git -C "$D/dst" config --add remote.origin.push '^refs/heads/me/topic'
show dst "the same pattern, beside ^refs/heads/me/topic"; writes dst
for bar in '^me/topic' '^refs/heads/me/t*'; do
  git -C "$D/dst" config --replace-all remote.origin.push 'refs/heads/*:refs/heads/me/*'; git -C "$D/dst" config --add remote.origin.push "$bar"
  show dst "the same pattern, beside $bar"; writes dst
done
# An address that url.<base>.insteadOf rewrites to a mirror. The mirror is one commit behind the repository, so what a
# fetch brought says which of the two it read.
git clone -q --mirror "$D/r.git" "$D/mirror.git"; checkout rw; was="$(git -C "$D/rw" rev-parse origin/main)"
echo b > "$D/o/b"; g -C "$D/o" add -A; g -C "$D/o" commit -qm later; g -C "$D/o" push -q origin main
git -C "$D/rw" config "url.$D/mirror.git.insteadOf" "$D/r.git"
reads() { # reads LABEL COMMAND...: which place the fetch that COMMAND makes read
  local label="$1" place="fails"; shift
  if "$@" >/dev/null 2>&1; then
    place="the place insteadOf rewrites the address to"; [[ "$(git -C "$D/rw" rev-list --count "$was..FETCH_HEAD")" == 1 ]] && place="the address as it is written"
  fi
  printf '%-62s reads %s\n' "$label" "$place"; }
reads "git fetch <the address>" git -C "$D/rw" fetch -q "$D/r.git" main
reads "git fetch <a made-up name> that one setting rewrites to it" env GIT_CONFIG_COUNT=1 "GIT_CONFIG_KEY_0=url.$D/r.git.insteadOf" GIT_CONFIG_VALUE_0=made-up-name: git -C "$D/rw" fetch -q made-up-name: main
reads "git fetch <the address>, and a setting rewrites it to itself" env GIT_CONFIG_COUNT=1 "GIT_CONFIG_KEY_0=url.$D/r.git.insteadOf" "GIT_CONFIG_VALUE_0=$D/r.git" git -C "$D/rw" fetch -q "$D/r.git" main
