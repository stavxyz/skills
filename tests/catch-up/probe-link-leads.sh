#!/usr/bin/env bash
# probe-link-leads.sh DIR [SCRIPT]: does `rules` say where a link among the instructions leads on the base, and exit
# as it must, for every pair of places a link can lead to?
#
# A link can lead to a file the commit holds (held), to a submodule's top (modtop), to a file of a submodule
# (modfile), to one by way of a folder that is itself a link (moddeep), outside the repository by a way that is
# relative (outrel) or a full path (outfull), to a place the commit does not hold (nowhere), through more than 40
# links (endless), or on past a name the commit does not hold, with a .. after it (past); and the path can hold a
# file that is no link (file), or nothing (absent). For each pair of those, the first at the starting point and the
# second on the base, this makes a remote and a checkout of it, runs `catch-up-check.py rules` there, and checks two
# things: that the exit is 1, and that exactly one note begins `on origin/main,` and is, word for word, the base's
# half followed by the starting point's. A pair of one kind twice is run with two different places of that kind.
# Two ways through more than 40 links read the same, so that one pair has no such note: its link is a `reread` line.
# Then each kind is run once with the link as it was and another file changed on the base: no such note may be
# printed, and the exit must be 0, or 3 for `past`, with the note that says where the link leads cannot be told.
# It runs SCRIPT, or else the catch-up-check.py of the repository this file is in. Every remote is a folder, so no
# network is reached. It makes one new folder under DIR, and leaves it there.
# Run it after changing how catch-up-check.py follows a link (lead, followed, led_to, or the notes of rules).
#
# Usage: bash tests/catch-up/probe-link-leads.sh /some/scratch/folder
# It prints a line for each setup that is not as expected, and a count. The last line is a VERDICT. Exit 0 when
# every setup is as expected, 1 when one is not, and 3 for a usage error.
set -uo pipefail
[[ $# -ge 1 && $# -le 2 && -d "$1" ]] || { echo "usage: probe-link-leads.sh DIR [SCRIPT]" >&2; exit 3; }
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 PYTHONDONTWRITEBYTECODE=1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_COUNT
C="${2:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/skills/catch-up/catch-up-check.py}"
[[ -f "$C" ]] || { echo "usage: probe-link-leads.sh DIR [SCRIPT] ($C is no file)" >&2; exit 3; }
D="$(mktemp -d "$1/link-leads.XXXXXX")" || exit 3
gt() { command git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

# The text of a link of each kind, at the first place of that kind and at the second, and the words `rules` has for each.
text1() { case "$1" in held) echo v1/rules.md;; modtop) echo sub1;; modfile) echo sub1/docs/r.md;; moddeep) echo cura/docs/r.md;; outrel) echo ../one/r.md;;
  outfull) echo /nowhere-1/r.md;; nowhere) echo gone1/r.md;; endless) echo la/r.md;; past) echo lack1/../house.md;; esac; }
text2() { case "$1" in held) echo v2/rules.md;; modtop) echo sub2;; modfile) echo sub1/other/r.md;; moddeep) echo curb/docs/r.md;; outrel) echo ../two/r.md;;
  outfull) echo /nowhere-2/r.md;; nowhere) echo gone2/r.md;; endless) echo lb/r.md;; past) echo lack2/../house.md;; esac; }
words1() { case "$1" in held) echo "leads to v1/rules.md";; modtop) echo "leads into the submodule sub1";; modfile) echo "leads into the submodule sub1, to docs/r.md there";;
  moddeep) echo "leads into the submodule sub1, to x/docs/r.md there";; outrel) echo "leads outside the repository, to ../one/r.md";;
  outfull) echo "leads outside the repository, to /nowhere-1/r.md";; nowhere) echo "leads to gone1/r.md, which the commit does not hold";;
  endless) echo "leads through more than 40 links";; past) echo "goes on past lack1, which is not in the commit, so where it leads cannot be told (its way is lack1/../house.md)";;
  file|absent) echo "is no link";; esac; }
words2() { case "$1" in held) echo "leads to v2/rules.md";; modtop) echo "leads into the submodule sub2";; modfile) echo "leads into the submodule sub1, to other/r.md there";;
  moddeep) echo "leads into the submodule sub1, to y/docs/r.md there";; outrel) echo "leads outside the repository, to ../two/r.md";;
  outfull) echo "leads outside the repository, to /nowhere-2/r.md";; nowhere) echo "leads to gone2/r.md, which the commit does not hold";;
  endless) echo "leads through more than 40 links";; past) echo "goes on past lack2, which is not in the commit, so where it leads cannot be told (its way is lack2/../house.md)";; esac; }

# setup NAME KIND: a remote whose CLAUDE.md is of KIND, and a checkout of it on a branch of its own. Sets O, W, and F.
setup() {
  O="$D/$1-o"; W="$D/$1"
  gt init -q "$O"; gt -C "$O" symbolic-ref HEAD refs/heads/main
  mkdir -p "$O/v1" "$O/v2" "$O/dir" "$O/sub1" "$O/sub2"; printf 'house\n' > "$O/house.md"; printf 'f\n' > "$O/file"; printf 'x\n' > "$O/dir/x"
  printf 'do this\n' > "$O/v1/rules.md"; printf 'stop\n' > "$O/v2/rules.md"
  gt -C "$O" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub1
  gt -C "$O" update-index --add --cacheinfo 160000,2222222222222222222222222222222222222222,sub2
  ln -s lb "$O/la"; ln -s la "$O/lb"; ln -s sub1/x "$O/cura"; ln -s sub1/y "$O/curb"
  case "$2" in file) printf 'rules\n' > "$O/CLAUDE.md";; absent) ;; *) ln -s "$(text1 "$2")" "$O/CLAUDE.md";; esac
  gt -C "$O" add -A; gt -C "$O" commit -q -m start
  gt clone -q "$O" "$W" 2>/dev/null; gt -C "$W" checkout -q -b topic; F="$(gt -C "$W" rev-parse HEAD)"
}
# ask: commit what the base changed, and run rules in the checkout from the first commit. Sets out and code.
ask() {
  gt -C "$O" add -A; gt -C "$O" commit -q -m "the base moved"
  out="$(python3 "$C" rules "$W" origin/main --since "$F" 2>/dev/null)"; code=$?
}

KINDS="held modtop modfile moddeep outrel outfull nowhere endless past file absent"
setups=0; wrong=0
for k1 in $KINDS; do
  for k2 in $KINDS; do
    case "$k1$k2" in fileabsent|absentfile|filefile|absentabsent) continue;; esac
    setup "p-$k1-$k2" "$k1"
    if [[ "$k1" == "$k2" ]]; then to="$(text2 "$k2")"; there="$(words2 "$k2")"; else to="$(text1 "$k2")"; there="$(words1 "$k2")"; fi
    case "$k2" in file) rm -f "$O/CLAUDE.md"; printf 'rules, as a file\n' > "$O/CLAUDE.md";; absent) gt -C "$O" rm -q CLAUDE.md;; *) ln -sfn "$to" "$O/CLAUDE.md";; esac
    ask
    want="note	on origin/main, CLAUDE.md $there; at the starting point it $(words1 "$k1")"
    got="$(grep -E '^note	on origin/main, ' <<<"$out")"
    if [[ "$k1$k2" == endlessendless ]]; then want="reread	CLAUDE.md"; got="$got$(grep -E '^reread	' <<<"$out")"; fi
    setups=$((setups + 1))
    if [[ "$code" -ne 1 || "$got" != "$want" ]]; then
      wrong=$((wrong + 1)); printf 'WRONG  %s at the starting point, %s on the base: exit %s\n    wanted: %s\n    got:    %s\n' "$k1" "$k2" "$code" "$want" "$got"
    fi
  done
done
pairs="$setups"
for k in held modtop modfile moddeep outrel outfull nowhere endless past; do
  setup "s-$k" "$k"; printf 'more\n' >> "$O/file"; ask
  want=0; said="$(grep -cE '^note	CLAUDE.md is a link that goes on past ' <<<"$out")"; wantsaid=0
  if [[ "$k" == past ]]; then want=3; wantsaid=1; fi
  setups=$((setups + 1))
  if [[ "$code" -ne "$want" || "$said" -ne "$wantsaid" ]] || grep -qE '^note	on origin/main, ' <<<"$out"; then
    wrong=$((wrong + 1)); printf 'WRONG  %s in both commits, and another file changed: exit %s, wanted %s\n' "$k" "$code" "$want"; sed 's/^/    /' <<<"$out"
  fi
done
echo "$pairs pairs of kinds, and $((setups - pairs)) kinds with the link as it was: $((setups - wrong)) as expected, $wrong not"
if [[ "$wrong" -gt 0 ]]; then
  echo "VERDICT: $wrong of $setups setup(s) did not print the note expected, or did not exit as expected"; exit 1
fi
echo "VERDICT: each of $setups setup(s) printed the note expected, and exited as expected"
