#!/usr/bin/env bash
# probe-git-names-a-token.sh [--port-9] DIR [GIT...]: what does git say of a name, a password, or a token in an address, and
# does catch-up-check.py withhold every line that holds one?
#
# catch-up-check.py prints what git said of a command that failed, unless a test says the words may hold a password:
# words() looks at the settings git reads, and spoken() at the line itself. Both rest on what git prints, and that is
# what this reads, with each GIT given (a path to a git; the git on PATH when none is given):
#   1. What `git credential fill` says when it wants a password it may not ask for, with the name in the address, in
#      credential.username, in credential.<url>.username, and printed by a credential helper, for https, http, and
#      ftp; and what it says of a helper whose own line holds the token and that tells git to quit. Each line that
#      names the token must be one that spoken() does not print.
#   2. How `git fetch-pack --diag-url` reads an address in each form a name and a password can be written in. Where
#      git's reading holds the password or the token, words() must withhold for a repository whose remote is written
#      so. An address with a user's name and no password (ssh://git@host, git://alice@host) must not be withheld.
#   3. Only with --port-9: what `git ls-remote` says of an https address it cannot reach, with a name before the
#      host and with a name that holds a /. Each line that names the token must be one that spoken() does not print.
# It runs the catch-up-check.py of the repository this file is in, under GIT_CONFIG_GLOBAL=/dev/null,
# GIT_CONFIG_NOSYSTEM=1, and GIT_TERMINAL_PROMPT=0, so that no setting and no credential helper of this machine is
# asked and nothing waits at a terminal. The first two commands contact no address and look no name up, and they are
# all that is run unless --port-9 is given. The third is made through a proxy setting at 127.0.0.1 port 9, so this
# machine's own port 9 is the one place reached for, and no name is looked up. Give --port-9 only where nothing
# listens on that port: the attempt is then refused at once (`Failed to connect to 127.0.0.1 port 9 after 0 ms`,
# from both gits on 2027-01-01). What git does where something listens there was not tried. It makes one new folder
# under DIR, and leaves it there.
# Run it after a git update, and after changing words() or spoken(): the words() docstring rests on what it prints.
#
# Usage: bash tests/catch-up/probe-git-names-a-token.sh [--port-9] /some/scratch/folder [/usr/bin/git /opt/homebrew/bin/git]
# The last line is a VERDICT. Exit 0 when every line and every form is as said above, 1 when one is not, and 3 for
# a usage error.
set -uo pipefail
reach=""; if [[ "${1-}" == "--port-9" ]]; then reach=1; shift; fi
[[ $# -ge 1 && -d "$1" ]] || { echo "usage: probe-git-names-a-token.sh [--port-9] DIR [GIT...]" >&2; exit 3; }
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 PYTHONDONTWRITEBYTECODE=1
unset GIT_ASKPASS SSH_ASKPASS GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_COUNT
C="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/skills/catch-up/catch-up-check.py"
D="$(mktemp -d "$1/git-names-a-token.XXXXXX")" || exit 3
shift
if [[ $# -eq 0 ]]; then set -- "$(command -v git)"; fi
for G in "$@"; do [[ -x "$G" && ! -d "$G" ]] || { echo "usage: probe-git-names-a-token.sh [--port-9] DIR [GIT...] ($G cannot be run)" >&2; exit 3; }; done

# check NAME ARGS...: what the script's own function NAME gives for ARGS, one line.
check() {
  python3 -c 'import importlib.util, sys
spec = importlib.util.spec_from_file_location("check", sys.argv[1]); check = importlib.util.module_from_spec(spec); spec.loader.exec_module(check)
print(getattr(check, sys.argv[2])(*sys.argv[3:]))' "$C" "$@"
}
wrong=0; seen=0
for G in "$@"; do
  "$G" --version
  "$G" init -q "$D/r$seen"; R="$D/r$seen"
  echo "  1. what git says when it wants a password that it may not ask for"
  for row in 'https|the name in the address|username=TOKEN123|' 'https|credential.username|| -c credential.username=TOKEN123' \
      'https|credential.<url>.username||-c credential.https://127.0.0.1:9.username=TOKEN123' 'https|a helper that prints the name||helper' \
      'https|a helper that holds it and quits||quits' \
      'http|the name in the address|username=TOKEN123|' 'ftp|the name in the address|username=TOKEN123|'; do
    IFS='|' read -r scheme how name setting <<<"$row"
    case "$setting" in
      helper) a=(-c 'credential.helper=!f() { echo username=TOKEN123; }; f');;
      quits) a=(-c 'credential.helper=!f() { echo password=TOKEN123 >/dev/null; echo quit=1; }; f');;
      *) read -r -a a <<<"$setting";;
    esac
    said="$(printf 'protocol=%s\nhost=127.0.0.1:9\n%s\n\n' "$scheme" "$name" | "$G" -C "$R" ${a[@]+"${a[@]}"} credential fill 2>&1 | head -n 1)"
    seen=$((seen + 1)); verdict="printed, with no token in it"
    if [[ "$said" == *TOKEN123* ]]; then
      if [[ "$(check spoken "$said")" == *TOKEN123* ]]; then verdict="WRONG: the script prints this line"; wrong=$((wrong + 1)); else verdict="withheld"; fi
    fi
    printf '     %-5s %-32s %s\n           -> %s\n' "$scheme" "$how" "$said" "$verdict"
  done
  echo "  2. how git reads an address, and whether the script withholds git's words for a remote written so"
  for row in 'git://alice:S3cret@127.0.0.1:9/x.git|yes' 'git://alice%3AS3cret@127.0.0.1:9/x.git|yes' 'git://alice%3aS3cret@127.0.0.1:9/x.git|yes' \
      'git://alice:S3%40cret@127.0.0.1:9/x.git|yes' 'git://alice:S3%2Fcret@127.0.0.1:9/x.git|yes' 'git://alice:S3/cret@127.0.0.1:9/x.git|yes' \
      'https://alice:S3cret@127.0.0.1:9/x.git|yes' 'https://TOKEN123@127.0.0.1:9/x.git|yes' 'HTTPS://TOKEN123@127.0.0.1:9/x.git|yes' \
      'https://TOK/EN123@127.0.0.1:9/x.git|yes' 'https://TOKEN123%40corp@127.0.0.1:9/x.git|yes' 'ssh://alice:S3cret@127.0.0.1:9/x.git|yes' \
      'ssh://git@127.0.0.1:9/x.git|no' 'git://alice@127.0.0.1:9/x.git|no' 'git@127.0.0.1:x.git|no' 'https://127.0.0.1:9/x.git|no'; do
    written="${row%%|*}"; want="${row##*|}"
    reads="$("$G" -C "$R" fetch-pack --diag-url "$written" 2>&1 | sed -n 's/^Diag: //p' | grep -vE '^url=' | tr '\n' ' ')"
    reads="${reads:-nothing apart from the address as it is written}"
    "$G" -C "$R" config remote.fork.url "$written"
    got=no; [[ "$(check words "$R" 'fatal: git said this')" == "fatal: git said this" ]] || got=yes
    seen=$((seen + 1)); verdict="as expected"
    if [[ "$got" != "$want" ]]; then verdict="WRONG: expected $want"; wrong=$((wrong + 1)); fi
    printf '     %-44s git reads: %s\n           -> withheld: %s (%s)\n' "$written" "$reads" "$got" "$verdict"
  done
  "$G" -C "$R" config --unset remote.fork.url
  echo "  3. what git says of an https address it cannot reach (asked through a proxy setting at 127.0.0.1 port 9)"
  [[ -n "$reach" ]] || echo "     not asked: give --port-9 for it"
  for written in ${reach:+'https://TOKEN123@127.0.0.1:9/x.git' 'https://TOK/EN123@127.0.0.1:9/x.git' 'https://alice:S3cret@127.0.0.1:9/x.git'}; do
    said="$("$G" -C "$R" -c http.proxy=http://127.0.0.1:9 ls-remote "$written" 2>&1 | head -n 1)"
    seen=$((seen + 1)); verdict="printed, with no name or token in it"
    if [[ "$said" == *TOK* || "$said" == *alice* || "$said" == *S3cret* ]]; then
      if [[ "$(check spoken "$said")" == "$said" ]]; then verdict="WRONG: the script prints this line"; wrong=$((wrong + 1)); else verdict="withheld"; fi
    fi
    printf '     %-44s %s\n           -> %s\n' "$written" "$said" "$verdict"
  done
done
if [[ "$wrong" -gt 0 ]]; then
  echo "VERDICT: $wrong of $seen line(s) and form(s) are not handled as the script's tests of git's words expect"; exit 1
fi
echo "VERDICT: each of $seen line(s) and form(s) is handled as expected: every line that names the token is withheld, and so is every form that holds a password or a token"
