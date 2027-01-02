#!/usr/bin/env bash
# test-check-skills.sh: tests .claude/skills/develop-skill/check-skills.py.
#
# Usage: tests/develop-skill/test-check-skills.sh
# Exit 0 if every case passes. It builds a small repository that keeps every
# convention (three skills a person can type, one that only Claude invokes,
# one script with its test), checks that it passes, and then breaks one
# convention at a time and checks that the break is named. Each frontmatter
# case is read twice, with PyYAML where this python3 has it and with the
# import made to fail, and has to get the same answer, but for the two places
# of a tab that only PyYAML judges, which have cases of their own. The last cases run
# the checker on this repository itself, which has to pass, after the cases
# for .githooks/pre-push, which runs the checker on a copy of the commit each
# pushed ref names: by hand, with the lines git would write to it, and as git runs
# it on a push to a bare repository in the scratch folder. It reaches no network.
# `bash` on PATH is pointed at the shell this test runs under, so that
# `/bin/bash tests/develop-skill/test-check-skills.sh` puts the hook, as git
# starts it, and the checker's `bash -n` under that shell too. The scratch
# folder, under the system temp folder, is removed when every case passed
# and left, with its path printed, when one failed.

set -uo pipefail
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/.claude/skills/develop-skill/check-skills.py"
export PYTHONDONTWRITEBYTECODE=1
# Checked: with T empty the repositories below would be /repo1, /repo2, and so on.
T="$(mktemp -d "${TMPDIR:-/tmp}/check-skills-test.XXXXXX")" && [[ -n "$T" && -d "$T" ]] || { echo "could not make a scratch folder under ${TMPDIR:-/tmp}" >&2; exit 1; }
mkdir "$T/shell" && ln -s "$BASH" "$T/shell/bash" || { echo "could not point bash at $BASH" >&2; exit 1; }
export PATH="$T/shell:$PATH"
PY="$(python3 -c 'import sys; print(sys.executable)')"   # python3 by its own path, for the cases that take PATH or HOME away
pass=0; fail=0
is() { if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want [$3], got [$2])"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (no line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; fi; }
lacks() { if grep -qE -- "$3" <<<"$2"; then fail=$((fail + 1)); echo "FAIL: $1 (a line matches [$3] in:"; echo "$2" | sed 's/^/    /'; echo "  )"; else pass=$((pass + 1)); fi; }
g() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

# A repository that keeps every convention. R is set to it.
n=0
mk() {
  n=$((n + 1)); R="$T/repo$n"
  mkdir -p "$R/.claude-plugin" "$R/skills/alpha" "$R/skills/beta" "$R/skills/gamma" "$R/skills/delta" "$R/tests/alpha" "$R/tests/skill-bodies"
  printf '%s\n' '{"name": "acme", "version": "1.0.0", "description": "/acme:alpha, /acme:gamma, and /acme:delta"}' > "$R/.claude-plugin/plugin.json"
  printf '%s\n' '{"metadata": {"version": "1.0.0"}, "plugins": [{"description": "/acme:alpha, /acme:gamma, and /acme:delta"}]}' > "$R/.claude-plugin/marketplace.json"
  printf '%s\n' '---' 'name: alpha' 'description: Use when the first letter is wanted.' '---' '' 'Run `run.sh` and read its last line.' > "$R/skills/alpha/SKILL.md"
  printf '%s\n' '#!/usr/bin/env bash' '# run.sh: prints the first letter.' '#' '# Usage: run.sh [WORD]' '# Exit codes: 0 always.' '' 'echo "VERDICT: a"' > "$R/skills/alpha/run.sh"
  chmod +x "$R/skills/alpha/run.sh"
  printf '%s\n' '---' 'name: beta' 'description: Background knowledge about the second letter.' 'user-invocable: false' '---' '' 'B.' > "$R/skills/beta/SKILL.md"
  printf '%s\n' '---' 'name: gamma' 'description: "Use when: the third letter is wanted."' '---' '' 'G.' > "$R/skills/gamma/SKILL.md"
  printf '%s\n' '---' 'name: delta' 'description: Use when the fourth letter' '  is wanted.' '---' '' 'D.' > "$R/skills/delta/SKILL.md"
  printf '%s\n' '#!/usr/bin/env bash' 'bash "$(dirname "$0")/../../skills/alpha/run.sh"' > "$R/tests/alpha/test-run.sh"
  cp "$ROOT/tests/skill-bodies/test-no-positional-tokens.sh" "$R/tests/skill-bodies/"
  cat > "$R/README.md" <<'EOF'
| Skill | Command |
| --- | --- |
| **alpha** | `/acme:alpha` |
| **beta** | none: Claude invokes it |
| **gamma** | `/acme:gamma` |
| **delta** | `/acme:delta` |

Installed, they are `/acme:alpha`, `/acme:gamma`, and `/acme:delta`.

### `/acme:alpha`
### `/acme:gamma`
### `/acme:delta`

ln -s "$PWD/skills/skills/alpha" ~/.claude/skills/alpha
ln -s "$PWD/skills/skills/beta" ~/.claude/skills/beta
ln -s "$PWD/skills/skills/gamma" ~/.claude/skills/gamma
ln -s "$PWD/skills/skills/delta" ~/.claude/skills/delta

By bare name: `/alpha`, `/gamma`, and `/delta`.

├── skills/
│   ├── alpha/
│   │   ├── SKILL.md
│   │   └── run.sh
│   ├── beta/
│   ├── gamma/
│   └── delta/
└── tests/
    └── alpha/
EOF
  g -C "$R" init -q -b main; g -C "$R" add -A; g -C "$R" commit -qm "a repository that keeps every convention"
}
run() { o="$(python3 "$C" check "$@" 2>&1)"; rc=$?; }
# broken LABEL PATTERN: the checkout at R fails, and one FAIL line matches.
broken() { run "$R"; is "$1: exit" "$rc" 1; has "$1: named" "$o" "^FAIL	$2"; }
edit() { python3 - "$R/$1" "$2" "$3" <<'EOF'
import sys
path, old, new = sys.argv[1:]
text = open(path).read()
assert text.count(old) == 1, (path, old, text.count(old))
open(path, "w").write(text.replace(old, new))
EOF
}

# --- the repository that keeps every convention
mk; run "$R"; is "kept: exit" "$rc" 0
is "kept: the whole output is the verdict" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"

# --- frontmatter
mk; printf '\n%s' "$(cat "$R/skills/alpha/SKILL.md")" > "$R/skills/alpha/SKILL.md"
broken "a blank line before the frontmatter" "skills/alpha	the file does not open with \`---\`"
mk; printf '%s\n' '---' 'name: alpha' 'description: Use when a.' '' 'Run run.sh.' > "$R/skills/alpha/SKILL.md"
broken "no closing marker" "skills/alpha	the frontmatter has no closing"
mk; edit skills/beta/SKILL.md "user-invocable: false" "user_invocable: false"
broken "a field Claude Code does not know" "skills/beta	the frontmatter field \`user_invocable\` is not one Claude Code knows"
has "a misspelt user-invocable makes the skill one a person types, so the README owes it a section" "$o" "^FAIL	skills/beta	README.md has no section headed \`/acme:beta\`"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpah"
broken "a name that is not the folder's" "skills/alpha	the frontmatter \`name\` is \`alpah\` and the folder is \`alpha\`"
mk; edit skills/alpha/SKILL.md "name: alpha
" ""
broken "no name" "skills/alpha	the frontmatter \`name\` is \`\` and the folder is \`alpha\`"
mk; mv "$R/skills/gamma" "$R/skills/Gamma_3"; edit skills/Gamma_3/SKILL.md "name: gamma" "name: Gamma_3"
broken "a folder named with a capital and an underscore" "skills/Gamma_3	the folder's name must be lower-case words"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted.
" ""
broken "no description" "skills/alpha	the frontmatter has no \`description\`"
mk; edit skills/alpha/SKILL.md "wanted." "wanted. $(printf 'x%.0s' $(seq 1 1499))"
run "$R"; is "a description of 1,536 characters: exit" "$rc" 0
edit skills/alpha/SKILL.md "wanted. x" "wanted. xx"
broken "a description of 1,537 characters" "skills/alpha	\`description\` and \`when_to_use\` are 1537 characters together"
mk; edit skills/alpha/SKILL.md "wanted." "wanted. $(printf 'x%.0s' $(seq 1 1400))"; edit skills/alpha/SKILL.md "---

Run" "when_to_use: $(printf 'y%.0s' $(seq 1 200))
---

Run"
broken "a description and a when_to_use too long for the listing together" "skills/alpha	\`description\` and \`when_to_use\` are 1638 characters together, and the skill listing cuts them at 1536"
mk; edit skills/alpha/SKILL.md "Use when the first letter is wanted." 'Use when someone says "letter #1 please", or asks for it.'
broken "a value with a space and a hash outside quotes" "skills/alpha	the value of \`description\` holds \` #\` outside quotes: YAML takes the rest of the line for a comment, so the value ends at \`Use when someone says \"letter\`"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: 'Use when someone says \"letter #1 please\".'"
run "$R"; is "the same value in quotes: exit" "$rc" 0
mk; edit skills/alpha/SKILL.md "Use when the first letter is wanted." "Use when: the first letter is wanted."
broken "a value with a colon and a space outside quotes" "skills/alpha	the value of \`description\` holds a colon followed by a space, or ends in one, outside quotes"
mk; edit skills/delta/SKILL.md "  is wanted." "  is wanted: now."
broken "the same on a continued line" "skills/delta	the value of \`description\` holds a colon followed by a space, or ends in one, outside quotes"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
name: alpha"
broken "a field given twice" "skills/alpha	line 3: the field \`name\` is given twice"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
this line is nothing"
broken "a line that is no field" "skills/alpha	line 3 of the frontmatter is neither a field nor the continuation of one"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
hooks:
  PreToolUse:
    - matcher: Bash
metadata: {owner: someone}
allowed-tools: [Read, Grep]"
run "$R"; is "fields that hold a map or a list, whose inner lines hold colons: exit" "$rc" 0

# --- frontmatter: what YAML allows is allowed, and the answer is the same with PyYAML and without it
# both LABEL WANT-EXIT [PATTERN]: the checkout at R, read with PyYAML where this python3 has it and
# then with `import yaml` made to fail, gives the same exit and, when PATTERN is given, a FAIL line
# that matches it both times.
mkdir -p "$T/noyaml"; printf '%s\n' 'raise ImportError("no PyYAML in this run")' > "$T/noyaml/yaml.py"
both() {
  local label="$1" want="$2" pattern="${3:-}" with
  for with in "as python3 has it" "without PyYAML"; do
    if [[ "$with" == without* ]]; then o="$(PYTHONPATH="$T/noyaml" python3 "$C" check "$R" 2>&1)"; rc=$?; else run "$R"; fi
    is "$label, $with: exit" "$rc" "$want"
    if [[ -n "$pattern" ]]; then has "$label, $with: named" "$o" "^FAIL	$pattern"; fi
  done
}
mk; o="$(PYTHONPATH="$T/noyaml" python3 "$C" check "$R" 2>&1)"; is "without PyYAML, the repository that keeps every convention: exit" "$?" 0
has "without PyYAML: a note says the frontmatters were read by the script's own reader alone" "$o" "^note	check-skills.py	PyYAML is not installed for this python3"
has "without PyYAML: the verdict counts the note" "$o" "^VERDICT: no convention broken that a command can check, in 4 skill\(s\), and 1 note\(s\) to read$"
if python3 -c 'import yaml' 2>/dev/null; then
  run "$R"; lacks "with PyYAML: no such note" "$o" "PyYAML"
else
  echo "note: PyYAML is not installed, so each case below ran twice without it"
fi
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
allowed-tools:
- Read
- Grep
paths:
  - src/**"
both "a list whose items stand at the field's own indentation" 0
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
allowed-tools: Read
- Grep"
both "a list item after a field that has a value of its own" 1 "skills/alpha	line 4 of the frontmatter is neither a field nor the continuation of one"
mk; edit skills/beta/SKILL.md "user-invocable: false" "user-invocable: false # only Claude loads it"
both "a comment after a switch" 0
o="$(python3 "$C" inventory "$R" 2>&1)"; has "a comment after a switch: the switch is read without it" "$o" "^beta	skills/beta	invoked by Claude only$"
o="$(PYTHONPATH="$T/noyaml" python3 "$C" inventory "$R" 2>&1)"; has "the same without PyYAML" "$o" "^beta	skills/beta	invoked by Claude only$"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
# a comment on a line of its own
allowed-tools: Read Grep # and one after a list of tools
metadata:
  # a comment among a value's lines
  owner: someone"
both "comments on their own lines and after a value that is no sentence" 0
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
argument-hint: issue #"
both "a hint with a space and a hash outside quotes is a sentence cut short" 1 "skills/alpha	the value of \`argument-hint\` holds \` #\` outside quotes"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: "Use when asked to "send it" for a letter."'
both "a double quote inside double quotes" 1 "skills/alpha	the value of \`description\` goes on after the quote that closes it"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: 'Use when it's the first letter.'"
both "a single quote inside single quotes" 1 "skills/alpha	the value of \`description\` goes on after the quote that closes it"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: 'Use when it''s the first letter: \"a\".'"
both "the same quote doubled, as YAML wants it" 0
o="$(python3 "$C" inventory "$R" 2>&1)"; has "a doubled quote is read as one" "$o" "^  description: Use when it's the first letter: \"a\"\.$"
o="$(PYTHONPATH="$T/noyaml" python3 "$C" inventory "$R" 2>&1)"; has "the same without PyYAML" "$o" "^  description: Use when it's the first letter: \"a\"\.$"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: "Use when asked for \"a\", the first letter."'
both "a double quote escaped with a backslash" 0
o="$(PYTHONPATH="$T/noyaml" python3 "$C" inventory "$R" 2>&1)"; has "an escaped quote is read as one, without PyYAML" "$o" "^  description: Use when asked for \"a\", the first letter\.$"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: "Use when the first letter is wanted.'
both "a quote that is never closed" 1 "skills/alpha	the value of \`description\` opens with a quote that is never closed"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: "Use when the first letter is wanted." # the usual one'
both "a comment after a quoted value" 0
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
argument-hint: [filename] [format]"
both "a hint that opens a list and goes on after it, as the documentation's own example does" 1 "skills/alpha	the value of \`argument-hint\` opens a list or a map with \`\[\` and goes on after it closes"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
argument-hint: \"[filename] [format]\""
both "the same hint in quotes" 0
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
argument-hint: [issue-number]
allowed-tools: [Read, \"Bash(git log *)\"] # two of them"
both "a list on one line, one with a quoted item and a comment after it" 0
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
allowed-tools: [Read, Grep"
both "a list that is never closed" 1 "skills/alpha	the value of \`allowed-tools\` opens a list or a map with \`\[\` that is never closed"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: null"
both "a description that YAML reads as nothing" 1 "skills/alpha	the frontmatter has no \`description\`"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: ~"
both "the same written with a tilde" 1 "skills/alpha	the frontmatter has no \`description\`"
if python3 -c 'import yaml' 2>/dev/null; then
  mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: 2026-13-45"
  broken "with PyYAML, a value shaped like a date that is none" "skills/alpha	the frontmatter does not parse as YAML"
  lacks "with PyYAML, a value shaped like a date that is none: no traceback" "$o" "Traceback"
  has "with PyYAML, a value shaped like a date that is none: a verdict all the same" "$o" "^VERDICT: 1 convention\(s\) broken"
fi

mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: # to be written"
both "a description that is only a comment" 1 "skills/alpha	the frontmatter has no \`description\`"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: Use when the first letter is wanted:"
both "a value that ends in a colon" 1 "skills/alpha	the value of \`description\` holds a colon followed by a space, or ends in one, outside quotes"
mk; edit skills/alpha/SKILL.md "name: alpha" '"name": alpha'; edit skills/alpha/SKILL.md "description: Use" "'description' : Use"
both "a field whose name is in quotes, and one with a space before its colon" 0
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: `run.sh` is run when the first letter is wanted.'
both "a value that opens with a character YAML keeps for itself" 1 "skills/alpha	the value of \`description\` opens with \`\`run.sh\`\`, which YAML does not read as the start of text"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: "Use before letter #1 is wanted" # checked'
both "a quoted value with a hash in it and a comment after it" 0
for with in "$T/noyaml" ""; do
  o="$(PYTHONPATH="$with" python3 "$C" inventory "$R" 2>&1)"; has "the same: the value is what the quotes hold (PYTHONPATH=[$with])" "$o" "^  description: Use before letter #1 is wanted$"
done
for opener in ">" ">-" "|" "|+" ">2"; do
  mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: $opener
    Use when the first letter
    is wanted: now. #1"
  both "a block of text opened with $opener, which may hold a colon and a hash" 0
  for with in "$T/noyaml" ""; do
    o="$(PYTHONPATH="$with" python3 "$C" inventory "$R" 2>&1)"; has "a block of text opened with $opener is read as one line (PYTHONPATH=[$with])" "$o" "^  description: Use when the first letter is wanted: now\. #1$"
  done
done
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: > # folded
  Use when the first letter is wanted."
both "a block of text with a comment after the mark that opens it" 0
# A description, or a when_to_use, has to be text: what YAML reads as something else is named.
shaped() {   # shaped LABEL SHAPE LINE...: the lines given, in place of alpha's description, are named as SHAPE and not text
  local label="$1" shape="$2"; shift 2
  mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "$(printf '%s\n' "$@")"
  both "$label" 1 "skills/alpha	the value of \`description\` is $shape to YAML, and not text"
}
shaped "a description that is a map, on the line after the field" "a map" "description:" "  Use when: the first letter is wanted"
shaped "a description that is a map in braces" "a map" "description: {use: when}"
shaped "a description that is a list in brackets" "a list" "description: [first, letter]"
shaped "a description that is a list, one item on a line" "a list" "description:" "  - first" "  - letter"
shaped "a description that is the word true" "true or false" "description: true"
shaped "a description that is the word Yes" "true or false" "description: Yes"
shaped "a description that is a number" "a number" "description: 42"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
when_to_use: [first, letter]"
both "a when_to_use that is a list" 1 "skills/alpha	the value of \`when_to_use\` is a list to YAML, and not text"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
argument-hint: [letter]"
both "an argument-hint in brackets, which is how Claude Code's page writes one" 0
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: "true"'
both "a description that is the word true in quotes is text" 0
# What PyYAML's `safe_load` does not read, this script's own reader does not read either. For a tab the message says no
# more than that: libyaml takes one, and which reader Claude Code uses is not known here.
mk; edit skills/alpha/SKILL.md "description: Use when" "description:$(printf '\t')Use when"
both "a tab between a field and its value" 1 "skills/alpha	line 3: a tab stands before the value of \`description\`\. PyYAML's \`safe_load\` does not read a tab there, and libyaml does\. UNVERIFIED: whether Claude Code does\. Use a space$"
mk; edit skills/alpha/SKILL.md "Use when the first letter" "Use when$(printf '\t')the first letter"
both "a tab inside a value that is not in quotes" 1 "skills/alpha	the value of \`description\` holds a tab outside quotes\. PyYAML's \`safe_load\` does not read a tab there, and libyaml does\. UNVERIFIED: whether Claude Code does\. Use a space, or put the value in quotes$"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: \"Use when$(printf '\t')the first letter is wanted.\""
both "a tab inside a value in quotes" 0
# A tab between the quotes of a value on a line after the field's own is read, as PyYAML reads it.
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
  columns: \"name$(printf '\t')state\""
both "a tab between quotes in a value of a nested map" 0
# On a line after the field's own, a tab is named where this script's own reader can place it outside quotes: on a line
# that holds no quote and does not begin inside a quoted value. PyYAML's `safe_load` refuses each of these four.
later="holds a tab outside quotes, on a line after the field's own\. PyYAML's \`safe_load\` does not read a tab there, and libyaml reads one in some such places\. UNVERIFIED: whether Claude Code does\. Use a space, or put the value in quotes$"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description:
  Use when the first letter,$(printf '\t')or the one after it, is wanted."
both "a tab inside a description that is written on the line after its field" 1 "skills/alpha	the value of \`description\` $later"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
  columns: name$(printf '\t')state"
both "a tab inside a value of a nested map that is not in quotes" 1 "skills/alpha	the value of \`metadata\` $later"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
allowed-tools:
  - Read$(printf '\t')Grep"
both "a tab inside an item of a list" 1 "skills/alpha	the value of \`allowed-tools\` $later"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
  \"owner\": someone
  team: tools$(printf '\t')and more"
both "a tab on a line with no quote, below a line whose quotes are closed" 1 "skills/alpha	the value of \`metadata\` $later"
# A value that starts on the field's own line and is plain text gets the one message it had, and not a second one.
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: Use when the first
  letter$(printf '\t')is wanted."
both "a tab on the second line of a description that starts on the field's own line" 1 "skills/alpha	the value of \`description\` holds a tab outside quotes\. PyYAML's \`safe_load\` does not read a tab there, and libyaml does\."
is "a tab on the second line of a description that starts on the field's own line: said once" "$(grep -c 'holds a tab' <<<"$o")" 1
# A tab that PyYAML reads is read here too: between the quotes of a value that runs over lines, in a block of text, and
# in a comment.
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
  note: \"a first line
    and a$(printf '\t')second
    and a third\""
both "a tab on the middle line of a quoted value of a nested map" 0
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: \"Use when
  the$(printf '\t')first letter
  is wanted.\""
both "a tab on the middle line of a description in quotes" 0
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
  note: |
    a$(printf '\t')b
  owner: someone"
both "a tab in a block of text of a nested map" 0
# A block of text may open with a tag or an anchor before the bar, and with the bar alone on the line under its key.
# Before this script's own reader knew those, it named the tab in each where PyYAML is not installed.
# blocked LABEL LINE...: a nested map whose `note` opens a block of text with the lines given, above a line of that
# text which holds a tab and a sibling key. It is read with PyYAML, without it, and by the system's own python3.
blocked() {
  local label="$1"; shift
  mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
$(printf '  %s\n' "$@")
    a$(printf '\t')b
  owner: someone"
  both "$label" 0
  if [[ -x /usr/bin/python3 ]]; then o="$(/usr/bin/python3 "$C" check "$R" 2>&1)"; is "$label, under the system's own python3: exit" "$?" 0; fi
}
blocked "a tab in a block of text that opens with a tag before the bar" 'note: !!str |'
blocked "a tab in a block of text that opens with an anchor before the bar" 'note: &n |'
blocked "a tab in a block of text that opens with an anchor and a tag before the bar" 'note: &n !!str |-'
blocked "a tab in a block of text whose bar is alone on the line under its key" 'note:' '  |'
blocked "a tab in a block of text whose bar is alone under its key, with a comment between them" 'note:' '  # the text' '  |'
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: Use when
  |
  the first$(printf '\t')letter is wanted."
both "a bar alone on a line of plain text opens no block of text: the tab under it is named" 1 "skills/alpha	the value of \`description\` holds a tab outside quotes"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
  note:
  |
  a$(printf '\t')b"
o="$(PYTHONPATH="$T/noyaml" python3 "$C" check "$R" 2>&1)"; is "a bar alone that is indented no further than its key opens no block of text, without PyYAML: the tab under it is named, so exit" "$?" 1
has "a bar alone that is indented no further than its key, without PyYAML: named" "$o" "^FAIL	skills/alpha	the value of \`metadata\` $later"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
  owner: someone # a comment with a$(printf '\t')tab in it"
both "a tab in a comment after a value of a nested map" 0
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
  # a comment with a$(printf '\t')tab in it
  owner: someone"
both "a tab in a comment line of a nested map" 0
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
  owner: someone$(printf '\t')# why"
both "a tab between a value of a nested map and the comment after it" 1 "skills/alpha	the value of \`metadata\` $later"
# What this script's own reader does not judge, as the usage text says: a tab on a later line that holds a quote, and a
# tab in a line's indentation. PyYAML refuses both, and that message says no more of a tab than the ones above do.
elsewhere="holds a tab outside quotes\. PyYAML's \`safe_load\` does not read a tab there, and libyaml reads one in some such places\. UNVERIFIED: whether Claude Code does\. Use spaces$"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
  columns: \"name\"$(printf '\t')# two of them"
o="$(PYTHONPATH="$T/noyaml" python3 "$C" check "$R" 2>&1)"; is "a tab outside quotes on a later line that holds a quote, without PyYAML: not judged, so exit" "$?" 0
if python3 -c 'import yaml' 2>/dev/null; then
  broken "with PyYAML, a tab outside quotes on a later line that holds a quote" "skills/alpha	line 4 of the frontmatter $elsewhere"
  lacks "with PyYAML, a tab outside quotes on a later line that holds a quote: nothing is said of what Claude Code does with it" "$o" "does not parse as YAML|loads with no fields set"
  mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
metadata:
$(printf '\t')columns: name"
  broken "with PyYAML, a tab that indents a line" "skills/alpha	line 4 of the frontmatter $elsewhere"
fi
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: "Use when \d, a digit, is wanted."'
both "an escape between double quotes that YAML does not know" 1 "skills/alpha	the value of \`description\` holds \`\\\\d\` between double quotes, which is no escape YAML knows"
# Every escape PyYAML reads between double quotes is read by this script's own reader too, so the two give one answer.
for esc in 0 a b t "$(printf '\t')" n v f r e ' ' '"' '\' / N _ L P x41 u0041 U00000041; do
  mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: \"Use when \\${esc}, an escape, is wanted.\""
  both "the escape [\\${esc}] between double quotes, which PyYAML reads" 0
done
if python3 -c 'import yaml' 2>/dev/null; then
  is "the escapes this script's own reader knows are the ones in PyYAML's two tables" "$(python3 -c 'import importlib.util, sys
from yaml.scanner import Scanner
spec = importlib.util.spec_from_file_location("check_skills", sys.argv[1])
mine = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mine)
theirs = set(Scanner.ESCAPE_REPLACEMENTS) | set(Scanner.ESCAPE_CODES)
print("in PyYAML alone:", sorted(theirs - mine.ESCAPES), "here alone:", sorted(mine.ESCAPES - theirs))' "$C" 2>&1)" "in PyYAML alone: [] here alone: []"
fi
# What YAML reads as true or false in capitals, and as a number with a decimal point, is no text either.
for word in TRUE NO On; do
  mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: $word"
  both "a description that is the word $word" 1 "skills/alpha	the value of \`description\` is true or false to YAML, and not text"
done
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: 1.5"
both "a description that is a number with a decimal point" 1 "skills/alpha	the value of \`description\` is a number to YAML, and not text"
# A whole number that opens with 0 is one to PyYAML only where the rest is octal.
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: 010"
both "a description that is 010, which PyYAML reads as the number 8" 1 "skills/alpha	the value of \`description\` is a number to YAML, and not text"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: 08"
both "a description that is 08, which PyYAML reads as text" 0
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: "Use when \\d or \"a\" or \x41 or \/ is wanted."'
both "the escapes YAML knows, and a backslash written twice" 0
# What YAML reads, this script's own reader reads too.
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha "; edit skills/beta/SKILL.md "user-invocable: false" "user-invocable: false  "
both "a space after a name, and two after a switch that is off" 0
mk; edit skills/alpha/SKILL.md "name: alpha" 'name: alpha
metadata:
  "owner": someone
  team: tools
hooks:
  "PreToolUse":
    - matcher: Bash'
both "a map on the lines after its field, whose first key is in quotes" 0
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description:
  "Use when: the first letter is wanted."'
both "a description in quotes on the line after its field is text, whatever colon it holds" 0
mk; edit skills/alpha/SKILL.md "name: alpha" 'name: alpha
allowed-tools: ["Bash(a]b)", Read]'
both "a list in brackets with an item in quotes that holds a bracket" 0
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: @here, when the first letter is wanted."
both "a value that opens with an at sign" 1 "skills/alpha	the value of \`description\` opens with \`@here,\`, which YAML does not read as the start of text"
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
model: *fast"
both "a value that opens with a star" 1 "skills/alpha	the value of \`model\` opens with \`\*fast\`, which YAML does not read as the start of text"
for word in Null NULL; do
  mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: $word"
  both "a description that is the word $word, which YAML reads as nothing" 1 "skills/alpha	the frontmatter has no \`description\`"
done
mk; edit skills/alpha/SKILL.md "name: alpha" "name: alpha
when_to_use: Use it for letter #1 too."
both "a when_to_use with a space and a hash outside quotes" 1 "skills/alpha	the value of \`when_to_use\` holds \` #\` outside quotes"
for word in no Off 0 FALSE; do
  mk; edit skills/beta/SKILL.md "user-invocable: false" "user-invocable: $word"
  both "user-invocable: $word is false, so the skill owes no section" 0
  for with in "$T/noyaml" ""; do
    o="$(PYTHONPATH="$with" python3 "$C" inventory "$R" 2>&1)"; has "user-invocable: $word is read as false (PYTHONPATH=[$with])" "$o" "^beta	skills/beta	invoked by Claude only$"
  done
done
mk; printf '%s\n' '---' '---' '' 'Run `run.sh` and read its last line.' > "$R/skills/alpha/SKILL.md"
both "a frontmatter with nothing in it" 1 "skills/alpha	the frontmatter is not a list of fields: it holds none"
mk; printf '%s\n' '---' '# name: alpha' '---' '' 'Run `run.sh` and read its last line.' > "$R/skills/alpha/SKILL.md"
both "a frontmatter that is only a comment" 1 "skills/alpha	the frontmatter is not a list of fields: it holds none"
mk; printf '%s\n' '---' 'just some words' '---' '' 'Run `run.sh` and read its last line.' > "$R/skills/alpha/SKILL.md"
both "a frontmatter that is one value and no field" 1 "skills/alpha	line 2 of the frontmatter is neither a field nor the continuation of one"
# Where PyYAML is installed it decides what parses: YAML that this script's own reader does not know is read.
mk; edit skills/alpha/SKILL.md "name: alpha" "? name
: alpha"
o="$(PYTHONPATH="$T/noyaml" python3 "$C" check "$R" 2>&1)"; is "YAML this script's own reader does not know, without PyYAML: exit" "$?" 1
has "YAML this script's own reader does not know, without PyYAML: the line is named" "$o" "^FAIL	skills/alpha	line 2 of the frontmatter is neither a field nor the continuation of one$"
if python3 -c 'import yaml' 2>/dev/null; then run "$R"; is "the same with PyYAML, which reads it: exit" "$rc" 0; fi

# --- a body
mk; printf '%s\n' 'Print field two with `awk "{print $2}"`.' >> "$R/skills/gamma/SKILL.md"
broken "a positional token in a body" "skills/gamma/SKILL.md	line 7 holds a positional token"
mk; printf '%s\n' 'Print field two with `awk "{print \$2}"`.' >> "$R/skills/gamma/SKILL.md"
run "$R"; is "the token escaped with a backslash: exit" "$rc" 0
mk; printf '%s\n' 'A template that reads $ARGUMENTS[1].' > "$R/skills/gamma/template.md"; printf '%s\n' '│   │   └── template.md' >> "$R/README.md"
broken "a positional token in another Markdown file of the skill" "skills/gamma/template.md	line 1 holds a positional token"
has "a positional token in another Markdown file of the skill: what Claude Code does with it there is not stated as known" "$o" "^FAIL	skills/gamma/template.md	line 1 holds a positional token\. Claude Code replaces one in a SKILL\.md with an argument of the call\. UNVERIFIED: whether it does so in a file a skill reads\."
mk; mkdir "$R/skills/gamma/references"; printf '%s\n' 'Field two: awk "{print $2}"' > "$R/skills/gamma/references/guide.md"; printf '%s\n' '│   │   └── guide.md' >> "$R/README.md"
broken "a positional token in a Markdown file in a folder of the skill" "skills/gamma/references/guide.md	line 1 holds a positional token\. Claude Code replaces one in a SKILL\.md"
mk; printf '%s\n' 'Print field two with `awk "{print $2}"`.' >> "$R/skills/gamma/SKILL.md"
run "$R"; has "a positional token in a SKILL.md: what Claude Code does with it is stated, from its page" "$o" "^FAIL	skills/gamma/SKILL.md	line 7 holds a positional token, which Claude Code replaces with an argument of the call: escape it with a backslash$"
# With no grep on the PATH of whoever runs the check, the test searches all the same: it looks grep up on the system's
# default PATH. Before it did, the search did not run here, and the check said that it could not tell (exit 3).
mkdir "$T/nogrep"; for tool in git dirname; do printf '%s\n' '#!/bin/sh' "exec $(command -v "$tool") \"\$@\"" > "$T/nogrep/$tool"; done
printf '%s\n' '#!/bin/sh' "exec $BASH \"\$@\"" > "$T/nogrep/bash"; chmod +x "$T/nogrep/git" "$T/nogrep/dirname" "$T/nogrep/bash"
o="$(PATH="$T/nogrep" "$PY" "$C" check "$R" 2>&1)"; is "no grep on the PATH of whoever runs the check, over a body that holds a token: the search runs all the same, so exit" "$?" 1
has "no grep on the PATH of whoever runs the check: the token is named" "$o" "^FAIL	skills/gamma/SKILL.md	line 7 holds a positional token"
mk; printf '%s\n' '#!/usr/bin/env bash' 'echo "ok: no positional tokens in 0 skill bodies"' > "$R/tests/skill-bodies/test-no-positional-tokens.sh"
run "$R"; is "a test for the tokens that says it read another number of files: exit 3" "$rc" 3
has "a test for the tokens that says it read another number of files: said" "$o" "^VERDICT: error \(tests/skill-bodies/test-no-positional-tokens\.sh exited 0 without saying that it read 4 file\(s\): ok: no positional tokens in 0 skill bodies\)$"
mk; rm "$R/tests/skill-bodies/test-no-positional-tokens.sh"
broken "the test that looks for the tokens is gone" "tests/skill-bodies/test-no-positional-tokens.sh	is missing, so skill bodies were not searched"
# What a shell writes to stderr as it starts is not the test failing: a locale the machine does not have, which
# bash 5 warns of, and a startup file that writes there.
mk; o="$(LC_ALL=xx_YY.UTF-8 python3 "$C" check "$R" 2>&1)"; is "with LC_ALL naming a locale this machine does not have: exit" "$?" 0
has "with LC_ALL naming a locale this machine does not have: the verdict" "$o" "^VERDICT: no convention broken that a command can check, in 4 skill\(s\)$"
printf '%s\n' 'echo "a line from a startup file" >&2' > "$T/startup.sh"
o="$(BASH_ENV="$T/startup.sh" python3 "$C" check "$R" 2>&1)"; is "with a startup file of bash that writes to stderr: exit" "$?" 0
has "with a startup file of bash that writes to stderr: the verdict" "$o" "^VERDICT: no convention broken that a command can check, in 4 skill\(s\)$"
printf '%s\n' 'Read $1.' >> "$R/skills/gamma/SKILL.md"
o="$(BASH_ENV="$T/startup.sh" LC_ALL=xx_YY.UTF-8 python3 "$C" check "$R" 2>&1)"; is "with both, a positional token in a body: exit" "$?" 1
has "with both, a positional token in a body: named" "$o" "^FAIL	skills/gamma/SKILL.md	line 7 holds a positional token"
# The test says for itself that it could not search, with exit 2, and the checker takes any exit but 0 and 1 for that.
o="$(bash "$ROOT/tests/skill-bodies/test-no-positional-tokens.sh" "$R/skills/alpha/SKILL.md" "$T/no-such-file.md" 2>&1)"; is "the test for the tokens, given a file that is not there: exit 2" "$?" 2
has "the test for the tokens, given a file that is not there: says the search did not read every file" "$o" "^ERROR: the search did not read every file \(grep exit 2\), so nothing says that these files hold no positional token$"
mk; printf '%s\n' '#!/usr/bin/env bash' 'echo "could not look"; exit 2' > "$R/tests/skill-bodies/test-no-positional-tokens.sh"
run "$R"; is "a test for the tokens that exits 2: exit 3, and not a pass" "$rc" 3
has "a test for the tokens that exits 2: said in the verdict" "$o" "^VERDICT: error \(tests/skill-bodies/test-no-positional-tokens\.sh could not tell \(exit 2\): could not look\)$"
# The search reads bytes and takes no option from whoever runs it. Seen with this machine's grep before it did: a token
# on a line that is not valid UTF-8 was not found in a UTF-8 locale, and none was printed with GREP_OPTIONS=-q.
mk; printf 'A byte that is no UTF-8, \351, and then $1.\n' > "$R/skills/gamma/notes.md"; printf '%s\n' '│   │   └── notes.md' >> "$R/README.md"
o="$(LC_ALL=en_US.UTF-8 bash "$ROOT/tests/skill-bodies/test-no-positional-tokens.sh" "$R/skills/gamma/notes.md" 2>&1)"; is "the test for the tokens, in a UTF-8 locale, given a token on a line that is not valid UTF-8: exit 1" "$?" 1
is "the test for the tokens, in a UTF-8 locale, given a token on a line that is not valid UTF-8: the line is named" "$(LC_ALL=C grep -c '^1:A byte that is no UTF-8, ' <<<"$o")" 1   # this grep reads bytes too
o="$(LC_ALL=en_US.UTF-8 python3 "$C" check "$R" 2>&1)"; is "a positional token on a line that is not valid UTF-8, with a UTF-8 locale: exit" "$?" 1
has "a positional token on a line that is not valid UTF-8, with a UTF-8 locale: named" "$o" "^FAIL	skills/gamma/notes.md	line 1 holds a positional token"
mk; printf '%s\n' 'Read $1.' >> "$R/skills/gamma/SKILL.md"
for options in -q -x -w '--include=*.txt'; do
  o="$(GREP_OPTIONS="$options" bash "$ROOT/tests/skill-bodies/test-no-positional-tokens.sh" "$R/skills/gamma/SKILL.md" 2>&1)"; is "the test for the tokens, with GREP_OPTIONS=$options around it, given a token: exit 1" "$?" 1
  has "the test for the tokens, with GREP_OPTIONS=$options around it, given a token: the line is named" "$o" "^7:Read "
done
o="$(GREP_OPTIONS=-q python3 "$C" check "$R" 2>&1)"; is "a positional token in a body, with GREP_OPTIONS=-q around the check: exit" "$?" 1
has "a positional token in a body, with GREP_OPTIONS=-q around the check: named" "$o" "^FAIL	skills/gamma/SKILL.md	line 7 holds a positional token"
# Nor does a grep of the caller's do the searching. A grep first on PATH, a function that a startup file defines, and a
# function that the shell around the test exports each say that no line matched, and the token is found all the same.
mkdir "$T/fakegrep"; printf '%s\n' '#!/bin/sh' 'exit 1' > "$T/fakegrep/grep"; chmod +x "$T/fakegrep/grep"
printf '%s\n' 'grep() { return 1; }' > "$T/grepfn.sh"
o="$(PATH="$T/fakegrep:$PATH" "$BASH" "$ROOT/tests/skill-bodies/test-no-positional-tokens.sh" "$R/skills/gamma/SKILL.md" 2>&1)"; is "the test for the tokens, with a grep first on PATH that matches nothing, given a token: exit 1" "$?" 1
has "the test for the tokens, with a grep first on PATH that matches nothing: the line is named" "$o" "^7:Read "
o="$(BASH_ENV="$T/grepfn.sh" "$BASH" "$ROOT/tests/skill-bodies/test-no-positional-tokens.sh" "$R/skills/gamma/SKILL.md" 2>&1)"; is "the test for the tokens, with a startup file that defines a function named grep, given a token: exit 1" "$?" 1
has "the test for the tokens, with a startup file that defines a function named grep: the line is named" "$o" "^7:Read "
o="$(grep() { return 1; }; export -f grep; "$BASH" "$ROOT/tests/skill-bodies/test-no-positional-tokens.sh" "$R/skills/gamma/SKILL.md" 2>&1)"; is "the test for the tokens, with a function named grep that the shell around it exports, given a token: exit 1" "$?" 1
has "the test for the tokens, with a function named grep that the shell around it exports: the line is named" "$o" "^7:Read "
o="$(PATH="$T/fakegrep:$PATH" python3 "$C" check "$R" 2>&1)"; is "a positional token in a body, with a grep first on PATH that matches nothing around the check: exit" "$?" 1
has "a positional token in a body, with a grep first on PATH that matches nothing around the check: named" "$o" "^FAIL	skills/gamma/SKILL.md	line 7 holds a positional token"
# Where the search did not read every file, what it found in the ones it read is printed with the error.
o="$(bash "$ROOT/tests/skill-bodies/test-no-positional-tokens.sh" "$R/skills/gamma/SKILL.md" "$T/no-such-file.md" 2>&1)"; is "the test for the tokens, given a file with a token and one that is not there: exit 2" "$?" 2
has "the test for the tokens, given a file with a token and one that is not there: says the search did not read every file" "$o" "^ERROR: the search did not read every file \(grep exit 2\), so nothing says that these files hold no positional token$"
has "the test for the tokens, given a file with a token and one that is not there: the token it found is printed" "$o" "/skills/gamma/SKILL\.md:7:Read "

# --- a bundled script
mk; chmod -x "$R/skills/alpha/run.sh"
broken "a script that is not executable" "skills/alpha	run.sh is not executable"
mk; printf '%s\n' 'if then' >> "$R/skills/alpha/run.sh"
broken "a shell script that does not parse" "skills/alpha	run.sh does not parse: "
mk; edit skills/alpha/run.sh "# Usage: run.sh [WORD]
" ""
broken "no usage line" "skills/alpha	run.sh has no \`Usage:\` line in its header"
mk; edit skills/alpha/run.sh "# Usage: run.sh [WORD]
" ""; printf '%s\n' '# Usage: run.sh [WORD]' >> "$R/skills/alpha/run.sh"
broken "a usage line below the header" "skills/alpha	run.sh has no \`Usage:\` line in its header"
mk; edit skills/alpha/run.sh "# Exit codes: 0 always.
" ""; printf '%s\n' 'exit 0' >> "$R/skills/alpha/run.sh"
broken "a header that does not say what the exit codes mean" "skills/alpha	run.sh does not say in its header what its exit codes mean"
mk; edit skills/alpha/SKILL.md 'Run `run.sh` and read its last line.' 'Read the last line.'
broken "a script the skill never names" "skills/alpha	run.sh is not named in SKILL.md"
mk; edit tests/alpha/test-run.sh "run.sh" "other.sh"
broken "a script no test names" "skills/alpha	run.sh has no test: no tests/alpha/test-\*.sh names it"
mk; mv "$R/tests/alpha/test-run.sh" "$R/tests/alpha/probe-run.sh"
broken "a script named only by a probe" "skills/alpha	run.sh has no test"
mk; printf '%s\n' '#!/usr/bin/env python3' '"""tool.py: prints.' '' 'Usage: tool.py' 'Exit 0.' '"""' 'print("VERDICT: ok"' > "$R/skills/alpha/tool.py"; chmod +x "$R/skills/alpha/tool.py"
broken "a Python script that does not parse" "skills/alpha	tool.py does not parse: line [0-9]+: "
mk; printf '%s\n' '#!/usr/bin/env python3' '"""tool.py: prints.' '' 'Usage: tool.py' 'Exit 0.' '"""' 'print("VERDICT: ok")' > "$R/skills/alpha/tool.py"; chmod +x "$R/skills/alpha/tool.py"
printf '%s\n' 'Then run `tool.py`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' 'test -f skills/alpha/tool.py' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── tool.py' >> "$R/README.md"
run "$R"; is "a Python script that keeps every convention: exit" "$rc" 0
mk; mkdir "$R/skills/epsilon"; printf '%s\n' '#!/bin/sh' 'echo hi' > "$R/skills/epsilon/hi.sh"
broken "a folder beside the skills that holds no SKILL.md" "skills/epsilon	holds no SKILL.md, spelt so"
mk; mkdir -p "$R/skills/epsilon/SKILL.md"
broken "a folder beside the skills whose SKILL.md is itself a folder" "skills/epsilon	holds no SKILL.md, spelt so"
mk; ln -s nowhere "$R/skills/epsilon"
broken "a link beside the skills that leads nowhere" "skills/epsilon	is a link that leads nowhere$"
mk; mkdir "$R/.claude"; ln -s nowhere "$R/.claude/skills"
run "$R"; is "a .claude/skills that is a link which leads nowhere: exit 3, and not a repository with no project skill" "$rc" 3
has "a .claude/skills that is a link which leads nowhere: said" "$o" "^VERDICT: error \(cannot read .*/\.claude/skills: it is a link that leads nowhere\)$"
mk; g -C "$R" rm -q skills/alpha/SKILL.md
broken "a skill whose SKILL.md was removed, and whose script is still there" "skills/alpha	holds no SKILL.md, spelt so"
mk; g -C "$R" rm -q -r skills/gamma
broken "a skill whose folder was removed, and whose row is still in the README" "README.md	has a row for \`gamma\` in its skills table, and skills/gamma holds no skill"
has "a skill whose folder was removed: its section is still in the README" "$o" "^FAIL	README.md	has a section headed \`/acme:gamma\`, and skills/gamma holds no skill$"
has "a skill whose folder was removed: its line among the symlink install's is still there" "$o" "^FAIL	README.md	has an \`ln -s\` line for \`gamma\`, and skills/gamma holds no skill$"
for file in plugin.json marketplace.json; do
  has "a skill whose folder was removed: $file still names its command" "$o" "^FAIL	.claude-plugin	the description in $file names /acme:gamma, and skills/gamma holds no skill$"
done
lacks "a skill whose folder was removed: the skills that are left are not said to be missing from a list" "$o" "lists the skills"
is "a skill whose folder was removed: five places still name it" "$(grep -c '^FAIL' <<<"$o")" 5
# A row names a skill only in the table that holds the skills' rows.
mk; printf '%s\n' '' '| Variable | What |' '| --- | --- |' '| **Note** | a table of another kind |' >> "$R/README.md"
run "$R"; is "a bold first cell in a table of another kind: exit" "$rc" 0
is "a bold first cell in a table of another kind: nothing is said of it" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"
g -C "$R" rm -q -r skills/gamma; run "$R"
has "with that table there, a removed skill's row in the skills table is still named" "$o" "^FAIL	README.md	has a row for \`gamma\` in its skills table, and skills/gamma holds no skill$"
lacks "with that table there, a removed skill: the other table's row is not named" "$o" "Note"
# The skills table is the one whose header row opens `| Skill | Command |`. No other table is read for a skill's row.
mk; printf '%s\n' '' '| Tool | Calls |' '| --- | --- |' '| **alpha** | its own script |' '| **gh** | the network |' >> "$R/README.md"
run "$R"; is "a table of another kind that names one skill and one other thing: exit" "$rc" 0
is "a table of another kind that names one skill and one other thing: nothing is said of it" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"
mk; edit README.md '| **gamma** | `/acme:gamma` |
' ''; printf '%s\n' '' '| Tool | Calls |' '| --- | --- |' '| **gamma** | `/acme:gamma` |' >> "$R/README.md"
broken "a skill whose only row is in a table of another kind" "skills/gamma	README.md has no row for it in the skills table"
is "a skill whose only row is in a table of another kind: nothing else is said" "$(grep -c '^FAIL' <<<"$o")" 1
mk; edit README.md '| Skill | Command |' '| Name | Typed as |'
broken "a README whose table of skills has another header row" "README.md	has no skills table: no line opens \`\| Skill \| Command \|\`"
is "a README whose table of skills has another header row: said once, and not once for each skill" "$(grep -c '^FAIL' <<<"$o")" 1
# The skills table is a table: its header row has a row of dashes under it and stands in no fenced block. The same words
# in an example above the table, or at the start of a sentence, are not the table.
# above LINE...: the lines given are put at the top of the README at R.
above() { { printf '%s\n' "$@"; cat "$R/README.md"; } > "$T/readme$n"; cp "$T/readme$n" "$R/README.md"; }
mk; above 'A row is written so:' '' '```markdown' '| Skill | Command |' '| --- | --- |' '| **example** | `/acme:example` |' '```' ''
run "$R"; is "an example of the skills table in a fenced block above the table: exit" "$rc" 0
is "an example of the skills table in a fenced block above the table: nothing is said of it" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"
mk; above 'A row is written so:' '' '~~~' '| Skill | Command |' '| --- | --- |' '| **example** | `/acme:example` |' '~~~' ''
run "$R"; is "the same example in a block fenced with tildes: exit" "$rc" 0
mk; above '1. A row is written so:' '' '     ```markdown' '| Skill | Command |' '| --- | --- |' '| **example** | `/acme:example` |' '     ```' ''
run "$R"; is "the same example in a block whose fences are indented under a list item: exit" "$rc" 0
# A list item may open with the block, so that the fence stands after the item's marker. Read as no fence, the line
# that closes the block opened one that ran to the end, and the table below it was not found.
mk; above '- ```text' '  /plugin install acme@acme' '  ```' '- From a checkout.' ''
run "$R"; is "a list item that opens with a fenced block and closes it, above the table: exit" "$rc" 0
is "a list item that opens with a fenced block, above the table: every skill's row is found" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"
mk; above '1. ~~~' '   /plugin install acme@acme' '   ~~~' '2) ```text' '   /acme:alpha' '   ```' '- * ```' '    nested' '    ```' ''
run "$R"; is "numbered items and a nested item that open with a fenced block, above the table: exit" "$rc" 0
is "numbered items and a nested item that open with a fenced block: every skill's row is found" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"
mk; above '- ```text' '  | Skill | Command |' '  | --- | --- |' '  ```' ''
run "$R"; is "an example of the header row in a block that a list item opens with, above the table: exit" "$rc" 0
# A fence that nothing closes runs to the end, as the usage text says, so the table below it is in the block.
mk; above '```bash' 'gh pr view' ''
broken "a fenced block above the table that nothing closes" "README.md	has no skills table: no line opens \`\| Skill \| Command \|\` with a row of dashes under it, outside a fenced block\."
has "a fenced block above the table that nothing closes: the message names the header row it holds, and the line the block opened on" "$o" "^FAIL	README.md	has no skills table: .* has its row\. Line 4 holds such a header row inside the fenced block that opens on line 1$"
mk; above '| Skill | Command | is how the header row of the table below opens.' ''
run "$R"; is "the header row's words at the start of a sentence above the table: exit" "$rc" 0
is "the header row's words at the start of a sentence above the table: nothing is said of it" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"
mk; edit README.md '| **gamma** | `/acme:gamma` |
' ''; above '```markdown' '| Skill | Command |' '| --- | --- |' '| **alpha** | `/acme:alpha` |' '| **beta** | none: Claude invokes it |' '| **gamma** | `/acme:gamma` |' '| **delta** | `/acme:delta` |' '```' ''
broken "a skill whose row is gone from the table, below a fenced copy of the table that still holds it" "skills/gamma	README.md has no row for it in the skills table"
is "a skill whose row is gone from the table, below a fenced copy that still holds it: nothing else is said" "$(grep -c '^FAIL' <<<"$o")" 1
mk; edit README.md '| Skill | Command |' '```
| Skill | Command |'; edit README.md '| **delta** | `/acme:delta` |' '| **delta** | `/acme:delta` |
```'
broken "a README whose only table of skills is in a fenced block" "README.md	has no skills table: no line opens \`\| Skill \| Command \|\` with a row of dashes under it, outside a fenced block\."
has "a README whose only table of skills is in a fenced block: the message names the header row, and the line the block opened on" "$o" "^FAIL	README.md	has no skills table: .* has its row\. Line 2 holds such a header row inside the fenced block that opens on line 1$"
mk; edit README.md '| --- | --- |
' ''
broken "a README whose header row has no row of dashes under it" "README.md	has no skills table: no line opens \`\| Skill \| Command \|\` with a row of dashes under it"
lacks "a README whose header row has no row of dashes under it: no fenced block is named, since none holds a header row" "$o" "fenced block that opens"
# The header row may be spaced in any way, as the usage text says.
mk; edit README.md '| Skill | Command |' '|Skill|Command|'; edit README.md '| --- | --- |' '|---|:--|'
run "$R"; is "a header row and a row of dashes written without spaces: exit" "$rc" 0
g -C "$R" rm -q -r skills/gamma; run "$R"
has "a header row written without spaces: the table under it is the one read, so a removed skill's row is named" "$o" "^FAIL	README.md	has a row for \`gamma\` in its skills table, and skills/gamma holds no skill$"
# The row of dashes may be written with no bar at either end, as Markdown allows: the rows are the lines under it.
mk; edit README.md '| --- | --- |' '--- | ---'
run "$R"; is "a row of dashes with no bar at either end: exit" "$rc" 0
g -C "$R" rm -q -r skills/gamma; run "$R"
has "a row of dashes with no bar at either end: the rows under it are read, so a removed skill's row is named" "$o" "^FAIL	README.md	has a row for \`gamma\` in its skills table, and skills/gamma holds no skill$"
mk; : > "$R/skills/README-of-the-folder.txt"; mkdir "$R/skills/.hidden"
run "$R"; is "a file beside the skills, and a hidden folder, are no skill folder: exit" "$rc" 0
mk; mkdir "$R/skills/alpha/scripts"; printf '%s\n' 'if then' > "$R/skills/alpha/scripts/deep.sh"; printf '%s\n' '│   │   └── deep.sh' >> "$R/README.md"
run "$R"; is "a script in a folder of the skill's that keeps no convention: exit" "$rc" 1
has "a script in a folder of the skill's: not executable" "$o" "^FAIL	skills/alpha	scripts/deep.sh is not executable$"
has "a script in a folder of the skill's: does not parse" "$o" "^FAIL	skills/alpha	scripts/deep.sh does not parse: "
mk; mkdir "$R/skills/alpha/scripts"; printf '%s\n' '#!/usr/bin/env bash' '# deep.sh: prints.' '# Usage: scripts/deep.sh' '# Exit 0.' 'echo "VERDICT: deep"' > "$R/skills/alpha/scripts/deep.sh"; chmod +x "$R/skills/alpha/scripts/deep.sh"
printf '%s\n' 'Then run `scripts/deep.sh`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' 'bash "$(dirname "$0")/../../skills/alpha/scripts/deep.sh"' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── deep.sh' >> "$R/README.md"
run "$R"; is "a script in a folder of the skill's that keeps every convention: exit" "$rc" 0
o="$(python3 "$C" inventory "$R" 2>&1)"; has "inventory: a script in a folder of the skill's is listed by its path" "$o" "^  scripts/deep.sh:$"
mk; printf '%s\n' '#!/usr/bin/env bash' 'if then' > "$R/skills/alpha/helper"; printf '%s\n' '│   │   └── helper' >> "$R/README.md"
run "$R"; is "a file with no ending that opens with #!: exit" "$rc" 1
has "a file with no ending that opens with #!: read as a script" "$o" "^FAIL	skills/alpha	helper does not parse: "
has "a file with no ending that opens with #!: not executable" "$o" "^FAIL	skills/alpha	helper is not executable$"
mk; printf '%s\n' '#!/usr/bin/env python3' '"""helper: prints.' '' 'Usage: helper' 'Exit 0.' '"""' 'print("VERDICT: ok"' > "$R/skills/alpha/helper"; chmod +x "$R/skills/alpha/helper"; printf '%s\n' '│   │   └── helper' >> "$R/README.md"
broken "a Python script with no ending that does not parse" "skills/alpha	helper does not parse: line [0-9]+: "
mk; printf '%s\n' '#!/usr/bin/env node' '// helper.js: prints.' 'console.log("hi")' > "$R/skills/alpha/helper.js"; chmod +x "$R/skills/alpha/helper.js"; printf '%s\n' '│   │   └── helper.js' >> "$R/README.md"
run "$R"; is "a script for neither a shell nor Python: exit" "$rc" 1
lacks "a script for neither a shell nor Python is not parsed" "$o" "helper.js does not parse"
has "a script for neither a shell nor Python still owes a usage line" "$o" "^FAIL	skills/alpha	helper.js has no \`Usage:\` line in its header"
# `bash -n` parses a script for sh, bash, or dash. One for zsh or ksh may hold what bash does not read.
mk; printf '%s\n' '#!/bin/zsh' '# loop.zsh: prints.' '# Usage: loop.zsh' '# Exit 0.' 'for x (a b) echo "VERDICT: $x"' > "$R/skills/alpha/loop.zsh"; chmod +x "$R/skills/alpha/loop.zsh"
printf '%s\n' 'Then run `loop.zsh`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' 'test -f skills/alpha/loop.zsh' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── loop.zsh' >> "$R/README.md"
run "$R"; is "a zsh script in zsh's own syntax that keeps every convention: exit" "$rc" 0
mk; edit skills/alpha/run.sh '#!/usr/bin/env bash' '#!/bin/ksh'; printf '%s\n' 'for x (a b) echo "$x"' >> "$R/skills/alpha/run.sh"
run "$R"; is "a script that ends in .sh and opens with #! for ksh is not parsed by bash: exit" "$rc" 0
mk; edit skills/alpha/run.sh '#!/usr/bin/env bash' '#!/bin/dash'; printf '%s\n' 'if then' >> "$R/skills/alpha/run.sh"
broken "a script for dash is parsed" "skills/alpha	run.sh does not parse: "
mk; printf '%s\n' '#!/usr/bin/env fish' '# swim.sh: prints.' '# Usage: swim.sh' '# Exit 0.' 'if then' 'echo "VERDICT: swum"' > "$R/skills/alpha/swim.sh"; chmod +x "$R/skills/alpha/swim.sh"
printf '%s\n' 'Then run `swim.sh`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' 'test -f skills/alpha/swim.sh' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── swim.sh' >> "$R/README.md"
run "$R"; is "a script that ends in .sh and opens with #! for fish, in which bash would find an error: exit" "$rc" 0
has "a script whose #! names neither Python nor sh, bash, or dash: a note says it was not parsed" "$o" "^note	skills/alpha	swim\.sh opens with a \`#!\` line that names neither Python nor sh, bash, or dash, so it was not parsed"
has "a script whose #! names neither Python nor sh, bash, or dash: the verdict counts the note" "$o" "^VERDICT: no convention broken that a command can check, in 4 skill\(s\), and 1 note\(s\) to read$"
mk; printf '%s\n' 'Notes for the skill, with no first line that starts a script.' > "$R/skills/alpha/notes.txt"; printf '%s\n' '│   │   └── notes.txt' >> "$R/README.md"
run "$R"; is "a file that is no script owes nothing a script owes: exit" "$rc" 0
mk; ln -s nowhere.sh "$R/skills/alpha/gone.sh"; printf '%s\n' '│   │   └── gone.sh' >> "$R/README.md"
broken "a link that leads nowhere" "skills/alpha	gone.sh is a link that leads nowhere$"
mk; mkdir "$R/shared"; printf '%s\n' 'if then' > "$R/shared/deep.sh"; ln -s ../../shared "$R/skills/alpha/scripts"
broken "a link to a folder inside a skill, whose files are not read" "skills/alpha	scripts is a link to a folder, and this check reads no file through such a link"
mk; printf '%s\n' 'if then' > "$R/skills/alpha/.helper.sh"; mkdir "$R/skills/alpha/.cache"; printf '%s\n' 'if then' > "$R/skills/alpha/.cache/deep.sh"
run "$R"; is "a file and a folder of a skill that are named with a dot: exit" "$rc" 0
has "a file of a skill named with a dot: a note says it was not read" "$o" "^note	skills/alpha	\.helper\.sh is named with a dot, so it was not read"
has "a folder of a skill named with a dot: a note says it was not read" "$o" "^note	skills/alpha	\.cache is named with a dot, so it was not read"
is "what is named with a dot: two notes, and none for the file inside the folder" "$(grep -c '^note' <<<"$o")" 2
mk; : > "$R/skills/alpha/.gitkeep"; mkdir "$R/skills/alpha/assets"; : > "$R/skills/alpha/assets/.gitkeep"
run "$R"; is "an empty file of a skill that is named with a dot holds no script, so nothing is said of it" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"
mk; mkdir "$R/skills/alpha/__pycache__"; printf 'x' > "$R/skills/alpha/__pycache__/tool.cpython-314.pyc"; chmod +x "$R/skills/alpha/__pycache__/tool.cpython-314.pyc"
run "$R"; is "what Python keeps in __pycache__ inside a skill is no file of the skill: exit" "$rc" 0
is "what Python keeps in __pycache__ inside a skill: nothing is said of it" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"
mk; printf 'x = 1\0\n' > "$R/skills/alpha/nul.py"; chmod +x "$R/skills/alpha/nul.py"; printf '%s\n' '│   │   └── nul.py' >> "$R/README.md"
run "$R"; is "a Python script with a NUL byte in it: exit" "$rc" 1
has "a Python script with a NUL byte in it: said, with no traceback" "$o" "^FAIL	skills/alpha	nul.py does not parse: "
lacks "a Python script with a NUL byte in it: no traceback" "$o" "Traceback"
if [[ -x /usr/bin/python3 ]]; then
  o="$(/usr/bin/python3 "$C" check "$R" 2>&1)"; is "the same under the system's own python3: exit" "$?" 1
  lacks "the same under the system's own python3: no traceback" "$o" "Traceback"
fi
mk; edit skills/alpha/run.sh "# Usage: run.sh [WORD]" "# Usage: other.sh [WORD]"
broken "a usage line that names another script" "skills/alpha	run.sh has a \`Usage:\` part in its header that does not name run.sh"
mk; edit skills/alpha/run.sh "# Exit codes: 0 always." "# Take the exit ramp when done."
broken "a header whose only exit is no exit code" "skills/alpha	run.sh does not say in its header what its exit codes mean"
mk; edit skills/alpha/run.sh "# Exit codes: 0 always." "# Exit codes:
#   0  always"
run "$R"; is "exit codes listed on the lines after the word: exit" "$rc" 0
mk; edit skills/alpha/SKILL.md 'Run `run.sh` and read its last line.' 'Run `pre-run.sh` and read its last line.'
broken "a script named only as the end of another's name" "skills/alpha	run.sh is not named in SKILL.md"
mk; edit tests/alpha/test-run.sh 'bash "$(dirname "$0")/../../skills/alpha/run.sh"' '# run.sh has no test yet'
broken "a script a test names only in a comment" "skills/alpha	run.sh has no test: no tests/alpha/test-\*.sh names it on a line that is no comment"
mk; edit tests/alpha/test-run.sh 'skills/alpha/run.sh' 'skills/alpha/pre-run.sh'
broken "a test that names a script whose name ends the same" "skills/alpha	run.sh has no test"

mk; printf '%s\n' 'if then' > "$R/skills/alpha/helper"; printf '%s\n' '│   │   └── helper' >> "$R/README.md"
run "$R"; is "a file with no ending and no first line that says what runs it: exit" "$rc" 0
has "a file with no ending and no first line that says what runs it: a note says it was not read as a script" "$o" "^note	skills/alpha	helper has no ending and no \`#!\` line, so it was not read as a script"
has "a file with no ending: the verdict counts the note" "$o" "^VERDICT: no convention broken that a command can check, in 4 skill\(s\), and 1 note\(s\) to read$"
mk; printf '%s\n' 'some data' > "$R/skills/alpha/data.bin"; chmod +x "$R/skills/alpha/data.bin"; printf '%s\n' '│   │   └── data.bin' >> "$R/README.md"
broken "a file that is executable and no script this check knows" "skills/alpha	data.bin is executable, and neither ends in .sh or .py nor opens with \`#!\`"
mk; rm "$R/skills/gamma/SKILL.md"; ln -s nowhere.md "$R/skills/gamma/SKILL.md"
run "$R"; is "a SKILL.md that is a link which leads nowhere: exit 3, and the skill does not vanish from the count" "$rc" 3
has "a SKILL.md that is a link which leads nowhere: said" "$o" "^VERDICT: error \(cannot read .*/skills/gamma/SKILL\.md: it is a link that leads nowhere\)$"
if [[ "$(id -u)" -ne 0 ]]; then   # the user root reads a folder whatever its mode
  mk; chmod 000 "$R/skills/gamma"; run "$R"; chmod 755 "$R/skills/gamma"
  is "a skill folder that cannot be read: exit 3" "$rc" 3
  has "a skill folder that cannot be read: said" "$o" "^VERDICT: error \(cannot read .*/skills/gamma: Permission denied\)$"
  mk; mkdir "$R/skills/alpha/data"; chmod 000 "$R/skills/alpha/data"; run "$R"; chmod 755 "$R/skills/alpha/data"
  is "a folder inside a skill that cannot be read: exit 3" "$rc" 3
  has "a folder inside a skill that cannot be read: said" "$o" "^VERDICT: error \(cannot read .*/skills/alpha/data: Permission denied\)$"
  # A folder that can be listed and not entered: its files are named, and nothing can be asked of them.
  mk; mkdir "$R/skills/alpha/data"; printf '%s\n' 'if then' > "$R/skills/alpha/data/deep.sh"; chmod 444 "$R/skills/alpha/data"; run "$R"; chmod 755 "$R/skills/alpha/data"
  is "a folder inside a skill that can be listed and not entered: exit 3, and its script is not passed over" "$rc" 3
  has "a folder inside a skill that can be listed and not entered: said" "$o" "^VERDICT: error \(cannot read .*/skills/alpha/data/deep\.sh: Permission denied\)$"
  mk; mkdir -p "$R/.claude/skills"; chmod 000 "$R/.claude"; run "$R"; chmod 755 "$R/.claude"
  is "a .claude that cannot be entered: exit 3, and not a repository with no project skill" "$rc" 3
  has "a .claude that cannot be entered: said" "$o" "^VERDICT: error \(cannot read .*/\.claude/skills: Permission denied\)$"
  mk; mkdir "$R/docs"; printf '%s\n' 'Notes.' > "$R/docs/a.md"; g -C "$R" add docs; chmod 000 "$R/docs"; run "$R"; chmod 755 "$R/docs"
  is "a tracked file in a folder that cannot be entered: exit 3, and not a file with no home folder in it" "$rc" 3
  has "a tracked file in a folder that cannot be entered: said" "$o" "^VERDICT: error \(cannot read .*/docs/a\.md: Permission denied\)$"
fi
# --- the README
mk; edit README.md '| **gamma** | `/acme:gamma` |
' ''
broken "no row in the table" "skills/gamma	README.md has no row for it in the skills table"
mk; edit README.md '│   ├── gamma/
' ''
broken "not in the layout tree" "skills/gamma	README.md does not show gamma/ in its layout tree"
mk; edit README.md '    └── alpha/
' ''
broken "a skill with tests, shown once in the tree" "skills/alpha	README.md shows alpha/ once in its layout tree"
mk; edit README.md '│   │   └── run.sh
' ''
broken "a bundled file the tree does not show" "skills/alpha	README.md does not show run.sh in its layout tree"
mk; edit README.md 'ln -s "$PWD/skills/skills/beta" ~/.claude/skills/beta
' ''
broken "no line among the symlink install's" "skills/beta	README.md has no \`ln -s\` line for it"
mk; edit README.md '### `/acme:gamma`
' ''
broken "no section" "skills/gamma	README.md has no section headed \`/acme:gamma\`"
mk; edit README.md 'they are `/acme:alpha`, `/acme:gamma`, and `/acme:delta`.' 'they are `/acme:alpha` and `/acme:gamma`.'
run "$R"; is "a line that names two commands is no list: exit" "$rc" 0
mk; mkdir "$R/skills/eta"; printf '%s\n' '---' 'name: eta' 'description: Use when the seventh letter is wanted.' '---' 'E.' > "$R/skills/eta/SKILL.md"
run "$R"; is "a new skill that nothing names: exit" "$rc" 1
for want in "README.md has no row for it in the skills table" "README.md does not show eta/ in its layout tree" "README.md has no \`ln -s\` line for it" \
  "README.md has no section headed \`/acme:eta\`" "README.md line 8 lists the skills as a plugin command and leaves it out" "README.md line 19 lists the skills by its bare name and leaves it out" \
  "the description in .claude-plugin/plugin.json does not name /acme:eta" "the description in .claude-plugin/marketplace.json does not name /acme:eta"; do
  has "a new skill that nothing names: $want" "$o" "^FAIL	skills/eta	$want"
done
has "a new skill that nothing names: the verdict counts each place" "$o" "^VERDICT: 8 convention\(s\) broken across 5 skill\(s\)$"
lacks "a skill only Claude invokes owes no section, no place in a list, and no place in a manifest" "$o" "skills/beta"

mk; edit README.md 'ln -s "$PWD/skills/skills/beta" ~/.claude/skills/beta' 'ln -s "$PWD/skills/skills/beta" ~/.claude/skills/b'
broken "a line of the symlink install that links a skill under another name" "skills/beta	README.md links it to ~/.claude/skills/b: this repository's install links each skill under its own name$"
mk; printf '%s\n' '`/acme:alpha` calls `/acme:gamma` and hands over to `/acme:delta`.' >> "$R/README.md"
mkdir "$R/skills/eta"; printf '%s\n' '---' 'name: eta' 'description: Use when the seventh letter is wanted.' '---' 'E.' > "$R/skills/eta/SKILL.md"
run "$R"; has "a new skill, and a list of the skills: the list is named" "$o" "^FAIL	skills/eta	README.md line 8 lists the skills as a plugin command and leaves it out$"
lacks "a sentence that names three skills with other words between them is no list" "$o" "README.md line 30 lists the skills"
is "the sentence is line 30 of that README" "$(sed -n 30p "$R/README.md" | cut -c1-14)" '`/acme:alpha` '

# --- a project skill
mk; mkdir -p "$R/.claude/skills/zeta"; printf '%s\n' '---' 'name: zeta' 'description: Use when working on this repository.' '---' 'Z.' > "$R/.claude/skills/zeta/SKILL.md"
broken "a project skill the README does not mention" ".claude/skills/zeta	README.md does not mention .claude/skills/zeta"
lacks "a project skill owes no table row and no manifest entry" "$o" "zeta	(README.md has no row|the description in)"
printf '%s\n' 'The project skill is in .claude/skills/zeta.' >> "$R/README.md"
run "$R"; is "a project skill the README mentions: exit" "$rc" 0
has "a project skill is counted" "$o" "in 5 skill\(s\)$"
mk; mkdir -p "$R/.claude/skills/zeta"; printf '%s\n' '---' 'name: zeta' 'description: Use when working on this repository.' '---' 'Z.' > "$R/.claude/skills/zeta/SKILL.md"
printf '%s\n' 'The project skill is in .claude/skills/zeta.' >> "$R/README.md"; edit README.md '| **delta** | `/acme:delta` |' '| **delta** | `/acme:delta` |
| **zeta** | `/zeta`, in this repository only |'
run "$R"; is "a row for a project skill in the skills table is no row for a skill that is not there: exit" "$rc" 0
mk; mkdir -p "$R/.claude/skills/zeta"; printf '%s\n' '---' 'name: zeta' 'description: Use when working on this repository.' '---' 'Z.' > "$R/.claude/skills/zeta/SKILL.md"
printf '%s\n' 'An older one was in .claude/skills/zeta-old.' >> "$R/README.md"
broken "a project skill the README names only as the start of a longer name" ".claude/skills/zeta	README.md does not mention .claude/skills/zeta$"

# --- the manifests
mk; edit .claude-plugin/marketplace.json '"version": "1.0.0"' '"version": "1.0.1"'
broken "versions that differ" ".claude-plugin	plugin.json is at version 1.0.0 and marketplace.json at 1.0.1"
mk; edit .claude-plugin/plugin.json '/acme:gamma, ' ''
broken "a manifest description that leaves a skill out" "skills/gamma	the description in .claude-plugin/plugin.json does not name /acme:gamma"
mk; printf '%s\n' '{"metadata": {}}' > "$R/.claude-plugin/marketplace.json"
broken "a manifest without the fields" ".claude-plugin	a manifest could not be read: KeyError"
mk; printf '%s\n' 'not json' > "$R/.claude-plugin/plugin.json"
run "$R"; is "a plugin.json that is not JSON: exit" "$rc" 3
has "a plugin.json that is not JSON: said" "$o" "^VERDICT: error \(cannot read the plugin's name from .claude-plugin/plugin.json"
mk; mkdir "$R/skills/alp"; printf '%s\n' '---' 'name: alp' 'description: Use when a mountain is wanted.' '---' 'A.' > "$R/skills/alp/SKILL.md"
run "$R"; is "a skill whose name opens another's: exit" "$rc" 1
has "a skill whose name opens another's: plugin.json does not name it by naming the other" "$o" "^FAIL	skills/alp	the description in .claude-plugin/plugin.json does not name /acme:alp$"
has "a skill whose name opens another's: nor does marketplace.json" "$o" "^FAIL	skills/alp	the description in .claude-plugin/marketplace.json does not name /acme:alp$"
mk; printf '%s\n' '{"name": "acme", "version": "1.0.0", "description": null}' > "$R/.claude-plugin/plugin.json"
broken "a manifest whose description is no text" ".claude-plugin	a manifest could not be read: TypeError"
lacks "a manifest whose description is no text: no traceback" "$o" "Traceback"

mk; printf '%s\n' '{"name": null, "version": "1.0.0", "description": "/acme:alpha, /acme:gamma, and /acme:delta"}' > "$R/.claude-plugin/plugin.json"
run "$R"; is "a plugin.json whose name is no text: exit 3, and the skills are not taken for project skills" "$rc" 3
has "a plugin.json whose name is no text: said" "$o" "^VERDICT: error \(cannot read the plugin's name from .claude-plugin/plugin.json: it has no \`name\` that is text\)$"

# --- the home folder of whoever runs it
mk; mkdir "$T/home$n"; printf '%s\n' "see $T/home$n/notes.txt" > "$R/skills/gamma/notes.md"; printf '%s\n' '│   │   └── notes.md' >> "$R/README.md"
o="$(HOME="$T/home$n" python3 "$C" check "$R" 2>&1)"; is "an untracked file with the home folder in it: exit" "$?" 0
g -C "$R" add -A
o="$(HOME="$T/home$n" python3 "$C" check "$R" 2>&1)"; is "a tracked file with the home folder in it: exit" "$?" 1
has "a tracked file with the home folder in it: named" "$o" "^FAIL	skills/gamma/notes.md	line 1 holds the home folder of whoever is running this check"
o="$(HOME="$T/home$n/" python3 "$C" check "$R" 2>&1)"; is "the same with HOME written with a slash at its end: exit" "$?" 1
o="$(HOME="$T/elsewhere" python3 "$C" check "$R" 2>&1)"; is "another person's home folder is not looked for: exit" "$?" 0
mk; mkdir "$T/home$n"; printf '%s\n' "run it from $T/home$n" "cd $T/home$n; ls" > "$R/skills/gamma/notes.md"; printf '%s\n' '│   │   └── notes.md' >> "$R/README.md"; g -C "$R" add -A
o="$(HOME="$T/home$n" python3 "$C" check "$R" 2>&1)"; is "the home folder at the end of a line, with no slash after it: exit" "$?" 1
has "the home folder at the end of a line: named" "$o" "^FAIL	skills/gamma/notes.md	line 1 holds the home folder"
mk; mkdir "$T/home$n"; printf '%s\n' "see $T/home$n-archive/notes.txt and $T/home$n.old" > "$R/skills/gamma/notes.md"; printf '%s\n' '│   │   └── notes.md' >> "$R/README.md"; g -C "$R" add -A
o="$(HOME="$T/home$n" python3 "$C" check "$R" 2>&1)"; is "a folder whose name only opens with the home folder's is another folder: exit" "$?" 0

mk; mkdir "$T/home$n"; printf '%s\n' "see $T/home$n/notes.txt" > "$T/outside$n.md"; ln -s "$T/outside$n.md" "$R/skills/gamma/link.md"; printf '%s\n' '│   │   └── link.md' >> "$R/README.md"; g -C "$R" add -A
o="$(HOME="$T/home$n" python3 "$C" check "$R" 2>&1)"; is "a tracked link to a file outside the repository that holds the home folder: exit 0, since the repository does not hold that file" "$?" 0
mk; o="$(HOME=/ "$PY" "$C" check "$R" 2>&1)"; is "a home folder of /, which is in every path: exit 0" "$?" 0
lacks "a home folder of /: nothing is found" "$o" "^FAIL"   # a note may say PyYAML is missing: python3 looks for it under the home folder

# --- what the checkout changed since a base
mk; printf '%s\n' '#!/usr/bin/env bash' '# new.sh: new.' '# Usage: new.sh' '# Exit 0.' 'echo done' > "$R/skills/alpha/new.sh"; chmod +x "$R/skills/alpha/new.sh"
printf '%s\n' 'Then run `new.sh`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' 'test -f skills/alpha/new.sh' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── new.sh' >> "$R/README.md"
g -C "$R" add -A; g -C "$R" commit -qm "a new script"
run "$R"; is "a new script without a verdict line, and no base given: exit" "$rc" 0
run --base main~1 "$R"; is "the same with the base given: exit" "$rc" 1
has "the same with the base given: named" "$o" "^FAIL	skills/alpha/new.sh	is a new script that prints no \`VERDICT:\` line"
lacks "a script that was there at the base owes nothing new" "$o" "run.sh"
edit skills/alpha/new.sh "echo done" 'echo "VERDICT: done"'
run --base main~1 "$R"; is "a new script with a verdict line, not yet committed: exit" "$rc" 0
mk; printf 'A line with a dash \xe2\x80\x94 here.\nAnother \xe2\x80\x93 one.\nA plain one.\n' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "dashes"
printf 'A third \xe2\x80\x94 not committed.\n' >> "$R/skills/gamma/SKILL.md"
run --base main~1 "$R"; is "added lines with dashes: exit" "$rc" 0
has "added lines with dashes: counted, committed or not" "$o" "^note	skills/gamma/SKILL.md	3 line\(s\) added since main~1 hold an em or en dash$"
has "added lines with dashes: the verdict says there is a note" "$o" "^VERDICT: no convention broken that a command can check, in 4 skill\(s\), and 1 note\(s\) to read$"
run "$R"; lacks "dashes are not counted without a base" "$o" "dash"
# Git writes a line that holds a carriage return as one line, and the count of a hunk's lines has to read it as one.
mk; printf 'a\rb\rc\nA dash \xe2\x80\x94 here.\nAnother \xe2\x80\x93 one.\n' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "a carriage return, then dashes"
run --base main~1 "$R"; has "added lines with dashes after a line that holds carriage returns: counted" "$o" "^note	skills/gamma/SKILL.md	2 line\(s\) added since main~1 hold an em or en dash$"
# Where the base's last line had no line end, git writes `\ No newline at end of file` into the hunk, which is no line of it.
mk; printf 'A last line with no line end.' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "a last line with no line end"
printf '\nA dash \xe2\x80\x94 here.\n' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "a dash after it"
run --base main~1 "$R"; has "a line with a dash added after a last line that had no line end: counted" "$o" "^note	skills/gamma/SKILL.md	1 line\(s\) added since main~1 hold an em or en dash$"
# A file git does not track yet is as new as a committed one: the check is run before the first commit too.
mk; printf '%s\n' '#!/usr/bin/env bash' '# new.sh: new.' '# Usage: new.sh' '# Exit 0.' 'echo done' > "$R/skills/alpha/new.sh"; chmod +x "$R/skills/alpha/new.sh"
printf '%s\n' 'Then run `new.sh`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' 'test -f skills/alpha/new.sh' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── new.sh' >> "$R/README.md"
run --base main "$R"; is "a new script git does not track yet, without a verdict line: exit" "$rc" 1
has "a new script git does not track yet, without a verdict line: named" "$o" "^FAIL	skills/alpha/new.sh	is a new script that prints no \`VERDICT:\` line"
edit skills/alpha/new.sh "echo done" 'echo "VERDICT: done"'
run --base main "$R"; is "a new script git does not track yet, with a verdict line: exit" "$rc" 0
printf '%s\n' 'new.sh' > "$R/.gitignore"
edit skills/alpha/new.sh 'echo "VERDICT: done"' "echo done"
run --base main "$R"; lacks "a file git is told to ignore is not read as a new one" "$o" "is a new script that prints no"
mk; printf 'A line with a dash \xe2\x80\x94 here.\nAnother \xe2\x80\x93 one.\nA plain one.\n' > "$R/skills/gamma/notes.md"; printf '%s\n' '│   │   └── notes.md' >> "$R/README.md"
run --base main "$R"; has "dashes in a file git does not track yet: counted" "$o" "^note	skills/gamma/notes.md	2 line\(s\) added since main hold an em or en dash$"
mk; printf '%s\n' '#!/usr/bin/env bash' '# new.sh: new.' '# Usage: new.sh' '# Exit 0.' '# It will print a VERDICT: line one day.' 'echo done' > "$R/skills/alpha/new.sh"; chmod +x "$R/skills/alpha/new.sh"
printf '%s\n' 'Then run `new.sh`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' 'test -f skills/alpha/new.sh' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── new.sh' >> "$R/README.md"
g -C "$R" add -A; g -C "$R" commit -qm "a new script"
run --base main~1 "$R"; is "a new script whose only verdict line is a comment: exit" "$rc" 1
has "a new script whose only verdict line is a comment: named" "$o" "^FAIL	skills/alpha/new.sh	is a new script that prints no \`VERDICT:\` line"
mk; printf '%s\n' '#!/usr/bin/env python3' '"""later.py: a draft.' '' 'Usage: later.py' 'Exit 0. Prints no VERDICT: line yet.' '"""' '' 'def main():' '    """Prints no VERDICT: line either."""' '    print("done")' '' 'main()' > "$R/skills/alpha/later.py"
run --base main "$R"; has "a new Python script whose docstrings alone hold the word: named" "$o" "^FAIL	skills/alpha/later.py	is a new script that prints no \`VERDICT:\` line"
edit skills/alpha/later.py 'print("done")' 'print(f"VERDICT: {1 + 1} done")'
run --base main "$R"; lacks "the same with the word in a string it prints: not named" "$o" "later.py	is a new script that prints no"
mk; printf '%s\n' '#!/usr/bin/env python3' '"""raw.py: prints.' '' 'Usage: raw.py' 'Exit 0.' '"""' 'import sys' '' 'sys.stdout.buffer.write(b"VERDICT: ok\n")' > "$R/skills/alpha/raw.py"; chmod +x "$R/skills/alpha/raw.py"
run --base main "$R"; lacks "a new Python script that writes its verdict as bytes: not named" "$o" "raw.py	is a new script that prints no"
edit skills/alpha/raw.py 'b"VERDICT: ok\n"' 'b"done\n"'
run --base main "$R"; has "the same with other bytes: named" "$o" "^FAIL	skills/alpha/raw.py	is a new script that prints no \`VERDICT:\` line"
# A docstring is no place a script prints from, whatever holds it: a class and an async function too.
mk; printf '%s\n' '#!/usr/bin/env python3' '"""classy.py: a draft.' '' 'Usage: classy.py' 'Exit 0.' '"""' '' 'class Report:' '    """Prints a VERDICT: line one day."""' '' 'print("done")' > "$R/skills/alpha/classy.py"
run --base main "$R"; has "a new Python script whose class docstring alone holds the word: named" "$o" "^FAIL	skills/alpha/classy.py	is a new script that prints no \`VERDICT:\` line"
mk; printf '%s\n' '#!/usr/bin/env python3' '"""later.py: a draft.' '' 'Usage: later.py' 'Exit 0.' '"""' '' 'async def later():' '    """Prints a VERDICT: line one day."""' '' 'print("done")' > "$R/skills/alpha/later.py"
run --base main "$R"; has "a new Python script whose async function's docstring alone holds the word: named" "$o" "^FAIL	skills/alpha/later.py	is a new script that prints no \`VERDICT:\` line"
mk; printf '%s\n' '#!/usr/bin/env bash' '# helper: new.' '# Usage: helper' '# Exit 0.' 'echo done' > "$R/skills/alpha/helper"; chmod +x "$R/skills/alpha/helper"
printf '%s\n' 'Then run `helper`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' 'test -f skills/alpha/helper' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── helper' >> "$R/README.md"
g -C "$R" add -A; g -C "$R" commit -qm "a new script with no ending"
run --base main~1 "$R"; is "a new script with no ending and no verdict line: exit" "$rc" 1
has "a new script with no ending and no verdict line: named" "$o" "^FAIL	skills/alpha/helper	is a new script that prints no \`VERDICT:\` line"
mk; printf 'A line with a dash \xe2\x80\x94 here.\n' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "a dash"
for setting in diff.mnemonicPrefix diff.noPrefix; do
  g -C "$R" config "$setting" true
  run --base main~1 "$R"; has "added lines with dashes are counted with $setting set" "$o" "^note	skills/gamma/SKILL.md	1 line\(s\) added since main~1 hold an em or en dash$"
  g -C "$R" config --unset "$setting"
done
mk; printf '%s\n' 'UNVERIFIED: how long a token lasts.' 'Write UNVERIFIED beside a claim with no source.' >> "$R/skills/gamma/SKILL.md"
run "$R"; is "the word UNVERIFIED in a body: exit" "$rc" 0
has "the word UNVERIFIED in a body: a note with the count" "$o" "^note	skills/gamma	SKILL.md holds the word UNVERIFIED 2 time\(s\)"
has "the word UNVERIFIED in a body: the note says on which lines" "$o" "^note	skills/gamma	SKILL.md holds the word UNVERIFIED 2 time\(s\), on line\(s\) 7, 8: "
# The word is counted where it marks a claim, and not where the text names it: between backticks, and in a fenced block.
mk; printf '%s\n' 'UNVERIFIED: how long a token lasts.' 'Write `UNVERIFIED` beside a claim with no source, and `UNVERIFIED` in the report.' '```text' 'Claims: <its source, or UNVERIFIED>' '```' >> "$R/skills/gamma/SKILL.md"
run "$R"; has "the word UNVERIFIED once as a claim, twice between backticks, and once in a fenced block: counted once" "$o" "^note	skills/gamma	SKILL.md holds the word UNVERIFIED 1 time\(s\), on line\(s\) 7: "
mk; printf '%s\n' 'Write `UNVERIFIED` beside a claim with no source.' '```text' 'Claims: <its source, or UNVERIFIED>' '```' >> "$R/skills/gamma/SKILL.md"
run "$R"; is "the word UNVERIFIED only where the text names it: no note" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"
mk; printf '%s\n' 'UNVERIFIED twice on a line: UNVERIFIED.' >> "$R/skills/gamma/SKILL.md"
run "$R"; has "the word UNVERIFIED twice on one line: counted twice, and the line named once" "$o" "^note	skills/gamma	SKILL.md holds the word UNVERIFIED 2 time\(s\), on line\(s\) 7: "
# What is code is read as Markdown reads it, clause by clause.
# noted LABEL WANT LINE...: with the lines added to gamma's SKILL.md, whose own lines are six, the note says WANT, or
# there is no note where WANT is empty.
noted() {
  local label="$1" want="$2"; shift 2
  mk; printf '%s\n' "$@" >> "$R/skills/gamma/SKILL.md"; run "$R"
  if [[ -n "$want" ]]; then has "$label" "$o" "^note	skills/gamma	SKILL.md holds the word UNVERIFIED $want: "
  else is "$label" "$o" "VERDICT: no convention broken that a command can check, in 4 skill(s)"; fi
}
noted "a block fenced with tildes is code: the word in it is not counted" "" '~~~' 'Claims: <its source, or UNVERIFIED>' '~~~'
noted "a claim after a block fenced with tildes is counted" "1 time\(s\), on line\(s\) 10" '~~~' 'code' '~~~' 'UNVERIFIED: how long a token lasts.'
noted "a line that opens with three backticks and holds more of them is code within a line and opens no block: the claim after it is counted" "1 time\(s\), on line\(s\) 8" \
  '```gh pr view``` prints it.' 'UNVERIFIED: how long a token lasts.'
noted "a block fenced with four backticks is not closed by three: the word between is not counted, and the claim after the four that close it is" "1 time\(s\), on line\(s\) 12" \
  '````markdown' '```text' 'Claims: <its source, or UNVERIFIED>' '```' '````' 'UNVERIFIED: how long a token lasts.'
noted "a line of backticks with words after it closes no block: the word on it and below it is still in the block" "" '```text' '``` and UNVERIFIED on a line of the block' 'UNVERIFIED on the next' '```'
noted "a block that is never closed runs to the end, as it is rendered: nothing below its opening line is counted" "" '```bash' 'gh pr view' 'UNVERIFIED: how long a token lasts.'
noted "a block whose fences are indented under a list item is a block" "" '1. Say it in the report:' '' '     ```text' '     Claims: <its source, or UNVERIFIED>' '     ```'
noted "what stands between a run of two backticks and the next run of two is code" "" 'The span `` `UNVERIFIED` `` names the marker.'
noted "a run of backticks with no run of the same length after it hides nothing: the claim between a run of three and a single one is counted" "1 time\(s\), on line\(s\) 7" \
  'Three ``` in a row, then UNVERIFIED: how long a token lasts, then one ` more.'
noted "a single backtick with no partner hides nothing" "1 time\(s\), on line\(s\) 7" 'One ` alone, then UNVERIFIED: how long a token lasts.'
noted "the word as part of a longer word is not the word" "" 'Set CURRENCY_UNVERIFIED=1, or UNVERIFIED_CLAIMS, and go on.'
noted "the word with a colon, in bold, and in brackets is the word" "3 time\(s\), on line\(s\) 7" 'UNVERIFIED: one. **UNVERIFIED** two. (UNVERIFIED) three.'
noted "the word between single underscores, which is emphasis, is the word" "1 time\(s\), on line\(s\) 7" '_UNVERIFIED_: how long a token lasts.'
noted "the word between double underscores is the word, counted once" "1 time\(s\), on line\(s\) 7" '__UNVERIFIED__: how long a token lasts.'
noted "both on one line are counted once each, and a longer word beside them is not" "2 time\(s\), on line\(s\) 7" 'Say _UNVERIFIED_ or __UNVERIFIED__, and never MY_UNVERIFIED_.'
noted "a list item that opens with a fenced block: the word in the block is not counted, and the claim after the block is" "1 time\(s\), on line\(s\) 10" \
  '- ```text' '  Claims: <its source, or UNVERIFIED>' '  ```' 'UNVERIFIED: how long a token lasts.'
noted "a numbered item that opens with a block fenced with tildes: the same" "1 time\(s\), on line\(s\) 10" '1. ~~~' '   Claims: UNVERIFIED' '   ~~~' 'UNVERIFIED: how long a token lasts.'
noted "a list item whose text opens with code within a line opens no block: the claim after it is counted" "1 time\(s\), on line\(s\) 8" '- ```gh pr view``` prints it.' 'UNVERIFIED: how long a token lasts.'
# A SKILL.md git does not track yet changed since any base, and so did nothing else of a new skill.
mk; mkdir "$R/skills/eta"; printf '%s\n' '---' 'name: eta' 'description: Use when the seventh letter is wanted.' '---' 'UNVERIFIED: that there is a seventh letter.' > "$R/skills/eta/SKILL.md"
run --base main "$R"; has "with a base, a SKILL.md git does not track yet gets the note" "$o" "^note	skills/eta	SKILL.md holds the word UNVERIFIED 1 time\(s\)"
mk; printf '%s\n' '#!/bin/sh' 'echo hi' > "$R/tool.sh"; mkdir "$R/scripts"; printf '%s\n' '#!/bin/sh' 'echo hi' > "$R/scripts/tool.sh"
run --base main "$R"; is "with a base, a new script that is in no skill: exit" "$rc" 0
lacks "with a base, a new script that is in no skill is not asked for a verdict line" "$o" "is a new script"
mk; mkdir "$R/skills/alpha/.bin"; printf '%s\n' '#!/bin/sh' 'echo hi' > "$R/skills/alpha/.bin/tool.sh"
run --base main "$R"; is "with a base, a new script in a folder of a skill that is named with a dot: exit" "$rc" 0
lacks "with a base, a new script in such a folder is not asked for a verdict line, since nothing else of it is read" "$o" "is a new script"
has "with a base, a new script in such a folder: the note on the folder is the one line about it" "$o" "^note	skills/alpha	\.bin is named with a dot, so it was not read"
mk; for name in 'a"b.sh' ab.sh; do printf '%s\n' '#!/bin/sh' 'echo hi' > "$R/skills/alpha/$name"; done; g -C "$R" add -A; g -C "$R" commit -qm "two new scripts"
run --base main~1 "$R"; has "with a base, a new script with a quote in its name is asked for a verdict line" "$o" "^FAIL	skills/alpha/a\"b\.sh	is a new script that prints no \`VERDICT:\` line"
has "with a base, the new script beside it is asked too" "$o" "^FAIL	skills/alpha/ab\.sh	is a new script that prints no \`VERDICT:\` line"
mk; printf '++ a line that opens with two plus signs\nA dash \xe2\x80\x94 here.\n' > "$R/notes-a.md"; printf 'A dash \xe2\x80\x94 here.\n' > "$R/notes-b.md"; g -C "$R" add -A; g -C "$R" commit -qm "two files"
run --base main~1 "$R"; has "a new file whose first line opens with two plus signs: its dash is counted" "$o" "^note	notes-a\.md	1 line\(s\) added since main~1 hold an em or en dash$"
has "a new file whose first line opens with two plus signs: the file after it is counted under its own name" "$o" "^note	notes-b\.md	1 line\(s\) added since main~1 hold an em or en dash$"
mk; run --base no-such-ref "$R"; is "a base that is no commit: exit" "$rc" 3
has "a base that is no commit: said in one line" "$o" "^VERDICT: error \(git merge-base failed in "
is "a base that is no commit: one line" "$(wc -l <<<"$o" | tr -d ' ')" 1

mk; printf '%s\n' 'UNVERIFIED: how long a token lasts.' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "a claim with no source"
run --base main "$R"; lacks "with a base, a SKILL.md that did not change since it gets no note on the word UNVERIFIED" "$o" "UNVERIFIED"
run --base main~1 "$R"; has "with a base, a SKILL.md that changed since it gets the note" "$o" "^note	skills/gamma	SKILL.md holds the word UNVERIFIED 1 time\(s\)"
printf '%s\n' 'One more line.' >> "$R/skills/gamma/SKILL.md"
run --base main "$R"; has "with a base, a SKILL.md with a change that is not committed gets the note" "$o" "^note	skills/gamma	SKILL.md holds the word UNVERIFIED 1 time\(s\)"
mk; mkdir -p "$R/.claude/skills/zeta" "$R/tests/zeta"; printf '%s\n' '---' 'name: zeta' 'description: Use when working on this repository.' '---' 'Run `tool.sh`.' > "$R/.claude/skills/zeta/SKILL.md"
printf '%s\n' '#!/usr/bin/env bash' '# tool.sh: a tool.' '# Usage: tool.sh' '# Exit 0.' 'echo done' > "$R/.claude/skills/zeta/tool.sh"; chmod +x "$R/.claude/skills/zeta/tool.sh"
printf '%s\n' 'bash .claude/skills/zeta/tool.sh' > "$R/tests/zeta/test-tool.sh"; printf '%s\n' 'The project skill is in .claude/skills/zeta.' >> "$R/README.md"
g -C "$R" add -A; g -C "$R" commit -qm "a project skill with a script"
run --base main~1 "$R"; is "a new script of a project skill with no verdict line: exit" "$rc" 1
has "a new script of a project skill with no verdict line: named" "$o" "^FAIL	.claude/skills/zeta/tool.sh	is a new script that prints no \`VERDICT:\` line"
name="$(printf 'caf\xc3\xa9.md')"
mk; printf 'A dash \xe2\x80\x94 here.\n' > "$R/$name"; g -C "$R" add -A; g -C "$R" commit -qm "a file whose name is not ASCII"
run --base main~1 "$R"; has "added lines with dashes are counted in a file whose name git would write in quotes" "$o" "^note	$name	1 line\(s\) added since main~1 hold an em or en dash$"
mk; printf 'A dash \xe2\x80\x94 here.\n' > "$R/a\"b.md"; g -C "$R" add -A; g -C "$R" commit -qm "a file whose name holds a quote"
run --base main~1 "$R"; has "added lines with dashes are counted in a file whose name git writes in quotes whatever its settings" "$o" '^note	"a\\"b\.md"	1 line\(s\) added since main~1 hold an em or en dash$'
# The check changes nothing: git diff rewrites the index when a tracked file's time changed and its content did not.
mk; touch -t 202001010000 "$R/README.md"; index="$(cksum < "$R/.git/index")"
run --base main "$R"; is "a tracked file whose time changed and whose content did not: exit" "$rc" 0
is "a tracked file whose time changed: the index is as it was" "$(cksum < "$R/.git/index")" "$index"
is "a tracked file whose time changed: git status does rewrite that index, so the case above could fail" "$([[ "$(g -C "$R" status --porcelain; cksum < "$R/.git/index")" != "$index" ]] && echo rewritten)" rewritten

# --- arguments, and a folder that is no such repository
o="$(python3 "$C" 2>&1)"; is "no subcommand: exit" "$?" 3
has "no subcommand: usage, then the verdict" "$(tail -n 1 <<<"$o")" "^VERDICT: error \(usage\)$"
has "no subcommand: the usage text" "$o" "^  check-skills.py check \[--base REF\] \[REPO\]$"
mk; run "$R" extra; is "two repositories: exit" "$rc" 3
run --base; is "--base without a value: exit" "$rc" 3
run --nonsense; is "an option that is not one: exit" "$rc" 3
mkdir -p "$T/empty/.claude-plugin"; printf '%s\n' '{"name": "acme"}' > "$T/empty/.claude-plugin/plugin.json"
run "$T/empty"; is "a repository with no skill: exit" "$rc" 3
has "a repository with no skill: said" "$o" "^VERDICT: error \(no skill found under "
run "$T/nowhere"; is "a folder that is not there: exit" "$rc" 3

mk; run --base "" "$R"; is "--base with an empty value: exit 3, and not a check without the base" "$rc" 3
has "--base with an empty value: usage" "$(tail -n 1 <<<"$o")" "^VERDICT: error \(usage\)$"
o="$(cd "$R" && python3 "$C" check --base --independent 2>&1)"; is "--base with a value that git would take for an option: exit 3" "$?" 3
has "--base with a value that git would take for an option: usage" "$(tail -n 1 <<<"$o")" "^VERDICT: error \(usage\)$"
# What the checker cannot run is said, with exit 3: a traceback would exit 1, which reads as a broken convention.
mk; mkdir "$T/gitonly" "$T/bashonly"
printf '%s\n' '#!/bin/sh' "exec $(command -v git) \"\$@\"" > "$T/gitonly/git"; chmod +x "$T/gitonly/git"
printf '%s\n' '#!/bin/sh' "exec $BASH \"\$@\"" > "$T/bashonly/bash"; chmod +x "$T/bashonly/bash"
o="$(PATH="$T/gitonly" "$PY" "$C" check "$R" 2>&1)"; is "no bash to parse a shell script with: exit" "$?" 3
is "no bash to parse a shell script with: said in one line" "$o" "VERDICT: error (cannot run bash: No such file or directory)"
o="$(PATH="$T/bashonly" "$PY" "$C" check "$R" 2>&1)"; is "no git to list the tracked files with: exit" "$?" 3
is "no git to list the tracked files with: the last line says so" "$(tail -n 1 <<<"$o")" "VERDICT: error (cannot run git: No such file or directory)"
lacks "no git: no traceback" "$o" "Traceback"
mk; printf '%s\n' '#!/usr/bin/env bash' 'echo "could not look"; exit 1' > "$R/tests/skill-bodies/test-no-positional-tokens.sh"
broken "a test for positional tokens that fails and names no line" "tests/skill-bodies/test-no-positional-tokens.sh	failed without naming a line: could not look$"

# --- inventory
mk; o="$(python3 "$C" inventory "$R" 2>&1)"; is "inventory: exit" "$?" 0
has "inventory: a skill a person types" "$o" "^alpha	skills/alpha	typed as /acme:alpha$"
has "inventory: a skill only Claude invokes" "$o" "^beta	skills/beta	invoked by Claude only$"
has "inventory: the description, with the quotes that YAML needed taken off" "$o" "^  description: Use when: the third letter is wanted\.$"
has "inventory: a description continued on a second line, as one" "$o" "^  description: Use when the fourth letter is wanted\.$"
has "inventory: what a script's header says it does" "$o" "^      does: run\.sh: prints the first letter\.$"
has "inventory: how to run a script" "$o" "^      Usage: run.sh \[WORD\]$"
has "inventory: what it prints as its verdict" "$o" "^      verdicts: a$"
has "inventory: its last line counts both" "$(tail -n 1 <<<"$o")" "^VERDICT: 4 skill\(s\), 1 script\(s\)$"
edit skills/gamma/SKILL.md 'name: gamma' 'name: gamma
disable-model-invocation: true
context: fork'
o="$(python3 "$C" inventory "$R" 2>&1)"
has "inventory: a skill Claude never loads by itself, that runs in a subagent" "$o" "^gamma	skills/gamma	typed as /acme:gamma, never loaded by Claude without being typed, runs in a subagent$"
mk; printf '%s\n' '#!/usr/bin/env python3' '"""multi.py: does two things.' '' 'Usage:' '  multi.py first FILE' '      Does the first thing, at length,' '      over several lines.' '' '  python3 multi.py second [--flag]' '      Does the second, which is unlike what multi.py first does.' '      Exit 0, or 3.' '"""' 'word = "built"' 'print(f"VERDICT: {word}")' 'print("VERDICT: error (usage)")' > "$R/skills/alpha/multi.py"; chmod +x "$R/skills/alpha/multi.py"
o="$(python3 "$C" inventory "$R" 2>&1)"
has "inventory: a script with two subcommands has a line for the first" "$o" "^      multi.py first FILE$"
has "inventory: and a line for the second, below a blank line of the header" "$o" "^      python3 multi.py second \[--flag\]$"
lacks "inventory: the lines that describe a subcommand are left out" "$o" "Does the (first|second)"
has "inventory: a verdict as far as it is written out, and not one built from a variable" "$o" "^      verdicts: error$"
mk; printf '%s\n' '#!/usr/bin/env bash' '# quiet.sh: says nothing.' '# Usage: quiet.sh' '# Exit 0.' 'true' > "$R/skills/alpha/quiet.sh"; chmod +x "$R/skills/alpha/quiet.sh"
o="$(python3 "$C" inventory "$R" 2>&1)"; has "inventory: a script with no verdict in its text is listed as having none" "$o" "^      verdicts: none found in its text$"
has "inventory: its last line counts the new script" "$(tail -n 1 <<<"$o")" "^VERDICT: 4 skill\(s\), 2 script\(s\)$"
o="$(python3 "$C" inventory "$T/nowhere" 2>&1)"; is "inventory of a folder that is not there: exit" "$?" 3

# An error nobody foresaw ends in a verdict and exit 3 as well. Here: a header with a letter that stdout is told it cannot take.
mk; edit skills/alpha/run.sh "# run.sh: prints the first letter." "# run.sh: prints the first letter, na$(printf '\xc3\xaf')vely."
o="$(PYTHONIOENCODING=ascii python3 "$C" inventory "$R" 2>&1)"; is "inventory where stdout cannot take a letter of a header: exit 3" "$?" 3
has "inventory where stdout cannot take a letter: the last line is a verdict that names the error" "$(tail -n 1 <<<"$o")" "^VERDICT: error \(UnicodeEncodeError: "
lacks "inventory where stdout cannot take a letter: no traceback" "$o" "Traceback"
o="$(python3 "$C" inventory "$R" 2>&1)"; is "the same inventory where stdout takes it: exit 0" "$?" 0
# The verdict of an error is printed also where stdout cannot take a letter of it: here, of the folder's name.
o="$(PYTHONIOENCODING=ascii python3 "$C" check "$T/caf$(printf '\xc3\xa9')" 2>&1)"; is "an error that names a folder stdout cannot spell: exit 3" "$?" 3
has "an error that names a folder stdout cannot spell: the last line is the verdict, with the letter escaped" "$(tail -n 1 <<<"$o")" "^VERDICT: error \(cannot read .*/caf\\\\(xc3\\\\xa9|xe9|udcc3\\\\udca9)/"
lacks "an error that names a folder stdout cannot spell: no traceback" "$o" "Traceback"

# --- the pre-push hook, which runs the checker and then compares the versions
mkh() { mk; mkdir -p "$R/.githooks" "$R/.claude/skills/develop-skill" "$R/tests/develop-skill"; cp "$ROOT/.githooks/pre-push" "$R/.githooks/"; cp "$C" "$R/.claude/skills/develop-skill/"
        printf '%s\n' '---' 'name: develop-skill' 'description: Use when changing a skill of this repository.' '---' '' 'Run `check-skills.py check`.' > "$R/.claude/skills/develop-skill/SKILL.md"
        printf '%s\n' 'python3 .claude/skills/develop-skill/check-skills.py check' > "$R/tests/develop-skill/test-check.sh"
        printf '%s\n' 'The project skill is in .claude/skills/develop-skill.' >> "$R/README.md"
        g -C "$R" add -A; g -C "$R" commit -qm "the hook and the checker"; g -C "$R" switch -qc work; }
hook() { o="$(cd "$R" && "$BASH" .githooks/pre-push 2>&1 < /dev/null)"; rc=$?; }
mkh; hook; is "hook, nothing changed: exit" "$rc" 0
is "hook, nothing changed: silent" "$o" ""
mkh; edit README.md '| **gamma** | `/acme:gamma` |
' ''; g -C "$R" commit -qam "the table loses a row"
hook; is "hook, a convention broken: exit" "$rc" 1
has "hook, a convention broken: says it blocked" "$o" "pre-push blocked: a convention of this repository's skills is broken in HEAD"
has "hook, a convention broken: the checker's line" "$o" "^FAIL	skills/gamma	README.md has no row for it in the skills table"
has "hook, a convention broken: how to go on" "$o" "git push --no-verify"
mkh; printf '%s\n' 'One more line.' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "a skill changes"
hook; is "hook, a skill changed and the version did not: exit" "$rc" 1
has "hook, a skill changed and the version did not: said" "$o" "skills/ content changed but the plugin version is still 1.0.0"
edit .claude-plugin/plugin.json '"version": "1.0.0"' '"version": "1.0.1"'; edit .claude-plugin/marketplace.json '"version": "1.0.0"' '"version": "1.0.1"'; g -C "$R" commit -qam "bump"
hook; is "hook, a skill changed and both versions moved: exit" "$rc" 0
mkh; printf '%s\n' '#!/usr/bin/env bash' '# new.sh: new.' '# Usage: new.sh' '# Exit 0.' 'echo done' > "$R/skills/alpha/new.sh"; chmod +x "$R/skills/alpha/new.sh"
printf '%s\n' 'Then run `new.sh`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' 'test -f skills/alpha/new.sh' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── new.sh' >> "$R/README.md"
g -C "$R" add -A; g -C "$R" commit -qm "a new script"
hook; is "hook, a script added on the branch with no verdict line: exit" "$rc" 1
has "hook, a script added on the branch with no verdict line: the base is the branch's fork from main" "$o" "^FAIL	skills/alpha/new.sh	is a new script that prints no \`VERDICT:\` line"
mkh; printf 'A dash \xe2\x80\x94 here.\n' >> "$R/README.md"; g -C "$R" commit -qam "a dash"
hook; is "hook, a note and no finding: exit" "$rc" 0
has "hook, a note and no finding: the note is shown" "$o" "^note	README.md	1 line\(s\) added since [0-9a-f]{40} hold an em or en dash$"
mkh; g -C "$R" branch -qD main; hook; is "hook, no main to compare with, conventions kept: exit" "$rc" 0
edit README.md '| **gamma** | `/acme:gamma` |
' ''; g -C "$R" commit -qam "the table loses a row"
hook; is "hook, no main to compare with, a convention broken: exit" "$rc" 1
mkh; g -C "$R" rm -q .claude/skills/develop-skill/check-skills.py; edit README.md '| **gamma** | `/acme:gamma` |
' ''; g -C "$R" commit -qam "no checker"
hook; is "hook, in a checkout without the checker: only the versions are compared" "$rc" 0
is "hook, in a checkout without the checker: a line says the conventions were not checked" "$o" "pre-push: HEAD holds no .claude/skills/develop-skill/check-skills.py, so the conventions of the skills were not checked."
printf '%s\n' 'One more line.' >> "$R/skills/gamma/SKILL.md"; edit .claude-plugin/plugin.json '"version": "1.0.0"' '"version": "1.0.1"'; g -C "$R" commit -qam "a skill changes, and one version moves"
hook; is "hook, without the checker, a skill changed and one version of the two moved: exit" "$rc" 1
has "hook, without the checker, a skill changed and one version of the two moved: said" "$o" "version mismatch: plugin.json is 1.0.1 but marketplace.json metadata.version is 1.0.0"
mkh; printf '%s\n' 'not json' > "$R/.claude-plugin/plugin.json"; g -C "$R" commit -qam "a manifest that is no JSON"
hook; is "hook, a checker that could not tell: exit" "$rc" 1
has "hook, a checker that could not tell: its words" "$o" "^VERDICT: error \(cannot read the plugin's name"
has "hook, a checker that could not tell: called what it is" "$o" "pre-push blocked: the conventions check gave no answer \(exit 3\)"
lacks "hook, a checker that could not tell: not called a broken convention" "$o" "a convention of this repository's skills is broken"
mkh; printf '%s\n' 'import no_such_module_anywhere' > "$R/.claude/skills/develop-skill/check-skills.py"; g -C "$R" commit -qam "a checker that cannot start"
hook; is "hook, a checker that ends in a traceback: exit" "$rc" 1
has "hook, a checker that ends in a traceback: called what it is" "$o" "pre-push blocked: the conventions check gave no answer \(exit 1\)"
has "hook, a checker that ends in a traceback: its words are shown" "$o" "no_such_module_anywhere"
mkh; mkdir "$T/nopy$n"; for tool in git sed head grep mktemp rm; do printf '%s\n' '#!/bin/sh' "exec $(command -v "$tool") \"\$@\"" > "$T/nopy$n/$tool"; chmod +x "$T/nopy$n/$tool"; done
o="$(cd "$R" && PATH="$T/nopy$n" "$BASH" .githooks/pre-push 2>&1 < /dev/null)"; rc=$?
is "hook, no python3 to run the checker with: exit" "$rc" 1
has "hook, no python3 to run the checker with: said" "$o" "pre-push blocked: python3 is needed to run .claude/skills/develop-skill/check-skills.py"

# With a remote, the base is where the branch left origin/main, also when there is no local main.
mkh; g init -q --bare "$T/remote$n.git"; g -C "$R" remote add origin "$T/remote$n.git"; g -C "$R" push -q origin main 2>/dev/null; g -C "$R" branch -qD main
is "hook, a remote: origin/main is there and main is not" "$(g -C "$R" rev-parse --verify --quiet origin/main >/dev/null && echo yes; g -C "$R" rev-parse --verify --quiet main >/dev/null || echo no)" "yes
no"
hook; is "hook, origin/main as the base, nothing changed: exit" "$rc" 0
printf '%s\n' 'One more line.' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "a skill changes"
hook; is "hook, origin/main as the base, a skill changed and the version did not: exit" "$rc" 1
has "hook, origin/main as the base, a skill changed and the version did not: said" "$o" "skills/ content changed but the plugin version is still 1.0.0"

# What the hook judges is the commit HEAD names, and not the files in the checkout.
mkh; edit README.md '| **gamma** | `/acme:gamma` |
' ''; g -C "$R" commit -qam "the table loses a row"; g -C "$R" show HEAD~1:README.md > "$R/README.md"
hook; is "hook, a broken commit whose repair is not committed: exit" "$rc" 1
has "hook, a broken commit whose repair is not committed: the checker's line" "$o" "^FAIL	skills/gamma	README.md has no row for it in the skills table"
has "hook, a broken commit whose repair is not committed: says where it is broken" "$o" "is broken in HEAD"
mkh; mkdir "$R/skills/draft"; printf '%s\n' '---' 'name: draft' 'description: Use when.' '---' > "$R/skills/draft/SKILL.md"
hook; is "hook, commits that keep every convention, beside a draft git does not track: exit" "$rc" 0
is "hook, commits that keep every convention, beside a draft git does not track: silent" "$o" ""
mkh; edit README.md '| **gamma** | `/acme:gamma` |
' ''
hook; is "hook, commits that keep every convention, with an edit that is not committed: exit" "$rc" 0
mkh; printf '%s\n' '#!/usr/bin/env bash' '# new.sh: new.' '# Usage: new.sh' '# Exit 0.' 'echo "VERDICT: done"' > "$R/skills/alpha/new.sh"; chmod +x "$R/skills/alpha/new.sh"
printf '%s\n' 'Then run `new.sh`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' '│   │   └── new.sh' >> "$R/README.md"
edit .claude-plugin/plugin.json '"version": "1.0.0"' '"version": "1.0.1"'; edit .claude-plugin/marketplace.json '"version": "1.0.0"' '"version": "1.0.1"'
g -C "$R" add -A; g -C "$R" commit -qm "a new script"; printf '%s\n' 'bash "$(dirname "$0")/../../skills/alpha/new.sh"' > "$R/tests/alpha/test-new.sh"
hook; is "hook, a new script whose test git does not track: exit" "$rc" 1
has "hook, a new script whose test git does not track: named" "$o" "^FAIL	skills/alpha	new.sh has no test"
g -C "$R" add -A; g -C "$R" commit -qm "its test"; hook; is "hook, the same with the test committed: exit" "$rc" 0
mkh; printf '%s\n' 'One more line.' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "a skill changes"
edit .claude-plugin/plugin.json '"version": "1.0.0"' '"version": "1.0.1"'; edit .claude-plugin/marketplace.json '"version": "1.0.0"' '"version": "1.0.1"'
hook; is "hook, a skill changed and the versions moved only in the checkout: exit" "$rc" 1
has "hook, a skill changed and the versions moved only in the checkout: said" "$o" "skills/ content changed but the plugin version is still 1.0.0"

# The copy of HEAD the checker reads is removed, whichever way the hook ends.
mkh; mkdir "$T/tmp$n"; o="$(cd "$R" && TMPDIR="$T/tmp$n" "$BASH" .githooks/pre-push 2>&1 < /dev/null)"; is "hook, with a temporary folder of its own: exit" "$?" 0
is "hook: the copy of HEAD is gone after a push it lets through" "$(ls -A "$T/tmp$n")" ""
edit README.md '| **gamma** | `/acme:gamma` |
' ''; g -C "$R" commit -qam "the table loses a row"
o="$(cd "$R" && TMPDIR="$T/tmp$n" "$BASH" .githooks/pre-push 2>&1 < /dev/null)"; is "hook, with a temporary folder of its own, a convention broken: exit" "$?" 1
is "hook: the copy of HEAD is gone after a push it refuses" "$(ls -A "$T/tmp$n")" ""

# A push that only deletes sends no commit. hookin LINE...: the hook, given the lines git would write to it.
hookin() { o="$(cd "$R" && printf '%s\n' "$@" | "$BASH" .githooks/pre-push 2>&1)"; rc=$?; }
zeros=0000000000000000000000000000000000000000; ones=1111111111111111111111111111111111111111
hookin "(delete) $zeros refs/heads/old $ones"; is "hook, a push that only deletes a branch, from a HEAD that breaks a convention: exit" "$rc" 0
is "hook, a push that only deletes a branch: silent" "$o" ""
hookin "(delete) $zeros refs/heads/old $ones" "(delete) $zeros refs/heads/older $ones"; is "hook, a push that deletes two branches: exit" "$rc" 0
hookin "(delete) $zeros refs/heads/old $ones" "refs/heads/work $(g -C "$R" rev-parse HEAD) refs/heads/work $zeros"; is "hook, a push that deletes one branch and sends another: exit" "$rc" 1
hookin "refs/heads/work $(g -C "$R" rev-parse HEAD) refs/heads/work $zeros"; is "hook, a push that sends a branch: exit" "$rc" 1

# What is judged is the commit each pushed ref names, whichever branch is checked out.
breaks='| **gamma** | `/acme:gamma` |
'
mkh; good="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -qc bad; edit README.md "$breaks" ''; g -C "$R" commit -qam "the table loses a row"; bad="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
hookin "refs/heads/bad $bad refs/heads/bad $zeros"; is "hook, a push of another branch that breaks a convention, from a HEAD that keeps them: exit" "$rc" 1
has "hook, a push of another branch that breaks a convention: the commit is named" "$o" "pre-push blocked: a convention of this repository's skills is broken in the pushed commit $bad\.$"
has "hook, a push of another branch that breaks a convention: the checker's line" "$o" "^FAIL	skills/gamma	README.md has no row for it in the skills table"
hookin "refs/heads/work $good refs/heads/work $zeros" "refs/heads/bad $bad refs/heads/bad $zeros"; is "hook, a push of two branches, the second of which breaks a convention: exit" "$rc" 1
g -C "$R" tag -a -m "a tag with a message" v-bad "$bad"
hookin "refs/tags/v-bad $(g -C "$R" rev-parse refs/tags/v-bad) refs/tags/v-bad $zeros"; is "hook, a push of a tag with a message on that commit: exit" "$rc" 1
has "hook, a push of a tag with a message: the commit it names is the one judged" "$o" "is broken in the pushed commit $bad\.$"
hookin "refs/heads/nothing $ones refs/heads/nothing $zeros"; is "hook, a line whose id names no commit: exit" "$rc" 1
is "hook, a line whose id names no commit: said" "$o" "✗ pre-push blocked: $ones, which this push sends, names no commit here, so nothing says that it keeps the conventions."
g -C "$R" switch -q bad
hookin "refs/heads/work $good refs/heads/work $zeros"; is "hook, a push of a branch that keeps every convention, from a HEAD that breaks one: exit" "$rc" 0
is "hook, a push of a branch that keeps every convention, from a HEAD that breaks one: silent" "$o" ""
hookin "refs/heads/bad $bad refs/heads/bad $zeros"; has "hook, a push of the branch that is checked out: the commit is called HEAD" "$o" "is broken in HEAD\.$"
mkh; printf 'A dash \xe2\x80\x94 here.\n' >> "$R/README.md"; g -C "$R" commit -qam "a dash"; sent="$(g -C "$R" rev-parse HEAD)"
hookin "refs/heads/work $sent refs/heads/work $zeros" "refs/heads/again $sent refs/heads/again $zeros"; is "hook, one commit sent under two names: exit" "$rc" 0
is "hook, one commit sent under two names: it is judged once, so its note is printed once" "$(grep -c '^note' <<<"$o")" 1
mkh; g -C "$R" switch -qc other; printf '%s\n' 'One more line.' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "a skill changes"; other="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
hookin "refs/heads/other $other refs/heads/other $zeros"; is "hook, a push of another branch on which a skill changed and the version did not: exit" "$rc" 1
has "hook, a push of another branch on which a skill changed and the version did not: said, with the commit" "$o" "skills/ content changed but the plugin version is still 1\.0\.0 in the pushed commit $other\.$"

mkh; g -C "$R" switch -qc bare; g -C "$R" rm -q .claude/skills/develop-skill/check-skills.py; g -C "$R" commit -qm "no checker"; bare="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
hookin "refs/heads/bare $bare refs/heads/bare $zeros"; is "hook, a push of another branch that holds no checker: exit" "$rc" 0
is "hook, a push of another branch that holds no checker: a line says so, with the commit" "$o" "pre-push: the pushed commit $bare holds no .claude/skills/develop-skill/check-skills.py, so the conventions of the skills were not checked."
g -C "$R" switch -q bare; printf '%s\n' 'One more line.' >> "$R/skills/gamma/SKILL.md"; edit .claude-plugin/plugin.json '"version": "1.0.0"' '"version": "1.0.1"'
g -C "$R" commit -qam "a skill changes, and one version moves"; bare="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
hookin "refs/heads/bare $bare refs/heads/bare $zeros"; is "hook, a push of that branch after a skill changed and one version of the two moved: exit" "$rc" 1
has "hook, a push of that branch after a skill changed and one version of the two moved: said, with the commit" "$o" "version mismatch in the pushed commit $bare: plugin.json is 1.0.1 but marketplace.json metadata.version is 1.0.0"

# A commit that has no commit in common with main (a branch started with no history, git's notes) has no version to
# compare. Git's merge-base exits 1 for it, which must neither refuse the push nor end the hook without a word.
mkh; g -C "$R" switch -q --orphan pages; printf '%s\n' 'A page.' > "$R/index.html"; g -C "$R" add index.html; g -C "$R" commit -qm "a page"; pages="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
hookin "refs/heads/pages $pages refs/heads/pages $zeros"; is "hook, a push of a branch that has no commit in common with main: exit" "$rc" 0
has "hook, a push of a branch that has no commit in common with main: a line says there is no version to compare" "$o" "^pre-push: the pushed commit $pages and main have no commit in common in this clone, so there is no version to compare\.$"
has "hook, a push of a branch that has no commit in common with main: it holds no checker, and a line says so" "$o" "^pre-push: the pushed commit $pages holds no \.claude/skills/develop-skill/check-skills\.py, so the conventions of the skills were not checked\.$"
is "hook, a push of a branch that has no commit in common with main: those two lines and no other" "$(grep -c '' <<<"$o")" 2
hookin "refs/heads/work $(g -C "$R" rev-parse work) refs/heads/work $zeros" "refs/heads/pages $pages refs/heads/pages $zeros"; is "hook, such a branch pushed beside one that keeps every convention: exit" "$rc" 0
g -C "$R" switch -qc bad; edit README.md "$breaks" ''; g -C "$R" commit -qam "the table loses a row"; bad="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
hookin "refs/heads/pages $pages refs/heads/pages $zeros" "refs/heads/bad $bad refs/heads/bad $zeros"; is "hook, such a branch pushed beside one that breaks a convention: exit" "$rc" 1
has "hook, such a branch pushed beside one that breaks a convention: the commit that breaks it is named" "$o" "is broken in the pushed commit $bad\.$"
# Any other failure of merge-base is git failing, and blocks with its exit said.
mkdir "$T/nobase$n"; printf '%s\n' '#!/bin/sh' 'for word in "$@"; do if [ "$word" = merge-base ]; then echo "fatal: this stand-in finds no base" >&2; exit 128; fi; done' "exec $(command -v git) \"\$@\"" > "$T/nobase$n/git"; chmod +x "$T/nobase$n/git"
o="$(cd "$R" && PATH="$T/nobase$n:$PATH" "$BASH" .githooks/pre-push 2>&1 < /dev/null)"; is "hook, where git fails to say where HEAD and main part: exit" "$?" 1
has "hook, where git fails to say where HEAD and main part: said, with git's exit" "$o" "pre-push blocked: git could not say where HEAD and main part \(git merge-base exit 128\), so there is no base to judge it from\.$"
# A tag on a file or on a folder is an object that is there and leads to no commit: it breaks no convention.
mkh; file="$(g -C "$R" rev-parse HEAD:README.md)"; g -C "$R" tag on-a-file "$file"; g -C "$R" tag on-a-folder "$(g -C "$R" rev-parse 'HEAD^{tree}')"; g -C "$R" tag -a -m "a tag with a message, on a file" noted "$file"
edit README.md "$breaks" ''; g -C "$R" commit -qam "the table loses a row"
for tag in on-a-file on-a-folder noted; do
  hookin "refs/tags/$tag $(g -C "$R" rev-parse "refs/tags/$tag") refs/tags/$tag $zeros"; is "hook, a push of the tag $tag, which leads to no commit, from a HEAD that breaks a convention: exit" "$rc" 0
  is "hook, a push of the tag $tag: silent" "$o" ""
done
hookin "refs/tags/on-a-file $file refs/tags/on-a-file $zeros" "refs/heads/work $(g -C "$R" rev-parse HEAD) refs/heads/work $zeros"; is "hook, such a tag pushed beside a branch that breaks a convention: exit" "$rc" 1
# The checker and the hook under a locale the machine does not have, which bash 5 warns of on stderr.
mkh; o="$(cd "$R" && LC_ALL=xx_YY.UTF-8 "$BASH" .githooks/pre-push 2>&1 < /dev/null)"; is "hook, with LC_ALL naming a locale this machine does not have: exit" "$?" 0
lacks "hook, with LC_ALL naming a locale this machine does not have: the check is not said to have given no answer" "$o" "gave no answer|VERDICT: error"
# The checker that judges a commit is that commit's own, as the hook's header says: one that passes anything passes.
mkh; g -C "$R" switch -qc own; edit README.md "$breaks" ''; printf '%s\n' 'print("VERDICT: no convention broken that a command can check, in 0 skill(s)")' > "$R/.claude/skills/develop-skill/check-skills.py"
g -C "$R" commit -qam "the table loses a row, and the checker passes anything"; own="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
hookin "refs/heads/own $own refs/heads/own $zeros"; is "hook, a push of a branch that breaks a convention and brings a checker that passes anything: it is judged by its own checker, so exit" "$rc" 0
# A line that holds no id is no line of git's: it is no deletion, and with nothing else on stdin HEAD is judged.
mkh; edit README.md "$breaks" ''; g -C "$R" commit -qam "the table loses a row"
hookin ""; is "hook, one empty line on stdin, from a HEAD that breaks a convention: exit" "$rc" 1
has "hook, one empty line on stdin: HEAD is judged" "$o" "is broken in HEAD\.$"
# Git starts the hook with the remote's name and address. With those and no line, the push sends nothing.
o="$(cd "$R" && "$BASH" .githooks/pre-push origin "$T/remote$n.git" 2>&1 < /dev/null)"; is "hook, started as git starts it with nothing to send, from a HEAD that breaks a convention: exit" "$?" 0
is "hook, started as git starts it with nothing to send: silent" "$o" ""
o="$(cd "$R" && printf '%s\n' "refs/heads/work $(g -C "$R" rev-parse HEAD) refs/heads/work $zeros" | "$BASH" .githooks/pre-push origin "$T/remote$n.git" 2>&1)"; is "hook, started as git starts it with that HEAD to send: exit" "$?" 1
# The local ref is written as it was given to git, and may hold spaces: the id is the third word from the line's end,
# whatever words stand before it.
mkh; good="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -qc bad; edit README.md "$breaks" ''; g -C "$R" commit -qam "the table loses a row"; bad="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
hookin "work@{0 minutes ago} $good refs/heads/n1 $zeros"; is "hook, a line whose local ref holds spaces, for a commit that keeps every convention: exit" "$rc" 0
is "hook, a line whose local ref holds spaces, for a commit that keeps every convention: silent" "$o" ""
hookin "bad@{0 work ago} $bad refs/heads/n5 $zeros"; is "hook, a line whose local ref holds spaces and a word that names another commit: exit" "$rc" 1
has "hook, a line whose local ref holds spaces and a word that names another commit: the commit the id names is the one judged" "$o" "is broken in the pushed commit $bad\.$"
hookin "bad@{0 $zeros ago} $bad refs/heads/n6 $zeros"; is "hook, a line whose local ref holds a word of zeros: it is no deletion, so exit" "$rc" 1
hookin "work^{/the hook and} $good refs/heads/n3 $zeros"; is "hook, a line whose local ref is a search for a commit's message: exit" "$rc" 0
# A local ref that holds a newline is written by git over two lines, and each is read as a line of its own. The push is
# refused whatever its commit holds: that is the limit which the hook's comment states, pinned here.
hookin "work@{0 minutes" "ago} $good refs/heads/n7 $zeros"; is "hook, a local ref that holds a newline, for a commit that keeps every convention: the push is refused, so exit" "$rc" 1
is "hook, a local ref that holds a newline: the word read as its id is the one named" "$o" "✗ pre-push blocked: minutes, which this push sends, names no commit here, so nothing says that it keeps the conventions."
# A line shorter than git's is read as it was: one word is not counted, and of two or three the second is the id.
g -C "$R" switch -q bad
hookin "work"; is "hook, one word on stdin, from a HEAD that breaks a convention: it is no line of git's, so HEAD is judged" "$rc" 1
has "hook, one word on stdin: HEAD is judged" "$o" "is broken in HEAD\.$"
hookin "refs/heads/work $good"; is "hook, a line of two words: the second is read as the id, so the commit it names is judged and not HEAD" "$rc" 0
hookin "refs/heads/work $good refs/heads/work"; is "hook, a line of three words: the second is read as the id" "$rc" 0
g -C "$R" switch -q work
# A last line that nothing ends is read, which only a line written by hand is.
o="$(cd "$R" && printf '%s' "refs/heads/bad $bad refs/heads/bad $zeros" | "$BASH" .githooks/pre-push origin "$T/remote$n.git" 2>&1)"; is "hook, one line by hand that nothing ends, for a commit that breaks a convention: exit" "$?" 1
has "hook, one line by hand that nothing ends: the commit it names is judged" "$o" "is broken in the pushed commit $bad\.$"
# A tag that leads to a commit this clone does not hold is no tag on a file: it is refused, like an id of nothing.
printf 'object %s\ntype commit\ntag gone\ntagger t <t@example.invalid> 1 +0000\n\na tag on a commit that is not here\n' "$ones" > "$T/tag$n"
gone="$(g -C "$R" hash-object -t tag -w "$T/tag$n")"
is "a tag written by hand on a commit that is not here: git holds the tag, and nothing it leads to" "$(g -C "$R" cat-file -t "$gone" 2>&1; g -C "$R" cat-file -e "$ones" 2>/dev/null || echo missing)" "tag
missing"
hookin "refs/tags/gone $gone refs/tags/gone $zeros"; is "hook, a push of a tag whose commit this clone does not hold: exit" "$rc" 1
is "hook, a push of a tag whose commit this clone does not hold: said" "$o" "✗ pre-push blocked: $gone, which this push sends, names no commit here, so nothing says that it keeps the conventions."
g -C "$R" tag -a -m "a tag on a tag on a file" twice "$(g -C "$R" rev-parse HEAD:README.md)"; g -c advice.nestedTag=false -C "$R" tag -a -m "the second tag" thrice twice
hookin "refs/tags/thrice $(g -C "$R" rev-parse refs/tags/thrice) refs/tags/thrice $zeros"; is "hook, a push of a tag on a tag on a file: it leads to a file, so exit" "$rc" 0
# With more than one commit judged, a line says which commit the notes that follow are about.
mkh; printf 'A dash \xe2\x80\x94 here.\n' >> "$R/README.md"; g -C "$R" commit -qam "a dash"; one="$(g -C "$R" rev-parse HEAD)"
g -C "$R" switch -qc two main; printf 'Another \xe2\x80\x93 one.\n' >> "$R/README.md"; g -C "$R" commit -qam "another dash"; two="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
hookin "refs/heads/work $one refs/heads/work $zeros" "refs/heads/two $two refs/heads/two $zeros"; is "hook, two commits that each have a note: exit" "$rc" 0
is "hook, two commits that each have a note: each note stands under a line that names its commit" "$(grep -E '^(pre-push|note)' <<<"$o" | cut -c1-14 | tr '\n' ' ')" "pre-push: note note	README.md pre-push: note note	README.md "
has "hook, two commits that each have a note: the commit that is checked out is called HEAD" "$o" "^pre-push: notes on HEAD:$"
has "hook, two commits that each have a note: the other is named by its id" "$o" "^pre-push: notes on the pushed commit $two:$"
hookin "refs/heads/work $one refs/heads/work $zeros"; lacks "hook, one commit with a note: no line names the commit" "$o" "notes on"
# The base of a pushed commit is where that commit left main, and not where HEAD did.
mkh; g -C "$R" switch -qc feat; printf '%s\n' 'One more line.' >> "$R/skills/gamma/SKILL.md"
edit .claude-plugin/plugin.json '"version": "1.0.0"' '"version": "1.0.1"'; edit .claude-plugin/marketplace.json '"version": "1.0.0"' '"version": "1.0.1"'; g -C "$R" commit -qam "a skill changes, with its version"; feat="$(g -C "$R" rev-parse HEAD)"
g -C "$R" switch -q main; printf '%s\n' 'Another line.' >> "$R/skills/delta/SKILL.md"
edit .claude-plugin/plugin.json '"version": "1.0.0"' '"version": "1.0.1"'; edit .claude-plugin/marketplace.json '"version": "1.0.0"' '"version": "1.0.1"'; g -C "$R" commit -qam "main takes the same version"
hookin "refs/heads/feat $feat refs/heads/feat $zeros"; is "hook, a push of a branch whose version moved since it left main, from a main that has since taken that version: exit" "$rc" 0
# A HEAD that names no commit yet (a branch started with `git switch --orphan`), whose checkout holds no hook either.
mkh; kept="$(g -C "$R" rev-parse work)"; cp "$R/.githooks/pre-push" "$T/hook$n"; g -C "$R" switch -q --orphan empty
o="$(cd "$R" && printf '%s\n' "refs/heads/work $kept refs/heads/work $zeros" | "$BASH" "$T/hook$n" 2>&1)"; is "hook, from a HEAD that names no commit yet, a push of a branch that keeps every convention: exit" "$?" 0
is "hook, from a HEAD that names no commit yet, a push of a branch that keeps every convention: silent" "$o" ""
o="$(cd "$R" && "$BASH" "$T/hook$n" 2>&1 < /dev/null)"; is "hook, by hand from a HEAD that names no commit yet: exit" "$?" 1
is "hook, by hand from a HEAD that names no commit yet: said, and not by git" "$o" "✗ pre-push blocked: HEAD names no commit yet, and no line on stdin names one, so there is nothing to judge."
# A TERM to the hook does not stop the checker it started, which is a limit its header states. Bash 5.3 ends the hook at
# once and leaves the checker running, and bash 3.2 ends it when the checker has ended: so the checker is looked for a
# second after the TERM, and then stopped by this case.
mkh; printf '%s\n' 'import os, time' "open('$T/checker$n.pid', 'w').write(str(os.getpid()))" 'time.sleep(60)' > "$R/.claude/skills/develop-skill/check-skills.py"; g -C "$R" commit -qam "a checker that waits"
mkdir "$T/stopped$n"; (cd "$R" && TMPDIR="$T/stopped$n" exec "$BASH" .githooks/pre-push > "$T/stopped$n.out" 2>&1 < /dev/null) & stopped=$!
tries=0; while [[ ! -s "$T/checker$n.pid" && $tries -lt 300 ]]; do sleep 0.2; tries=$((tries + 1)); done
waits="$(cat "$T/checker$n.pid" 2>/dev/null)"
kill -s TERM "$stopped"; sleep 1
is "hook, sent TERM while the checker runs: the checker it started is still running" "$([[ -n "$waits" ]] && ps -o command= -p "$waits" 2>/dev/null | grep -c 'check-skills\.py check')" 1
# The checker this case started is stopped by its id, after reading that it is that checker.
if [[ -n "$waits" && "$(ps -o command= -p "$waits" 2>/dev/null)" == *"check-skills.py check"* ]]; then kill "$waits"; fi
wait "$stopped" 2>/dev/null; is "hook, sent TERM while the checker runs: exit" "$?" 143
is "hook, sent TERM while the checker runs: its copy is gone" "$(ls -A "$T/stopped$n")" ""
# What the hook cannot do is said, and blocks.
mkh; o="$(cd "$R" && TMPDIR="$T/no-such-folder" "$BASH" .githooks/pre-push 2>&1 < /dev/null)"; is "hook, where no temporary folder can be made: exit" "$?" 1
has "hook, where no temporary folder can be made: said" "$o" "pre-push blocked: could not make a temporary folder for a copy of HEAD to check\.$"
mkdir "$T/noclone$n"; printf '%s\n' '#!/bin/sh' 'for word in "$@"; do if [ "$word" = clone ]; then echo "warning: a first line" >&2; echo "fatal: this stand-in makes no copy" >&2; exit 1; fi; done' "exec $(command -v git) \"\$@\"" > "$T/noclone$n/git"; chmod +x "$T/noclone$n/git"
o="$(cd "$R" && PATH="$T/noclone$n:$PATH" "$BASH" .githooks/pre-push 2>&1 < /dev/null)"; is "hook, where git cannot make the copy: exit" "$?" 1
has "hook, where git cannot make the copy: said, with git's last words" "$o" "pre-push blocked: could not make a copy of HEAD to check: fatal: this stand-in makes no copy$"
# Git's own variables, where a hook is started with them, name the repository being pushed: the copy is made apart from them.
o="$(cd "$R" && GIT_DIR="$R/.git" GIT_WORK_TREE="$R" GIT_INDEX_FILE="$R/.git/index" "$BASH" .githooks/pre-push 2>&1 < /dev/null)"; is "hook, started with git's variables naming the repository: exit" "$?" 0
is "hook, started with git's variables naming the repository: silent" "$o" ""
is "hook, started with git's variables naming the repository: the checkout is still on its branch" "$(g -C "$R" symbolic-ref --short HEAD 2>&1)" work
is "hook, started with git's variables naming the repository: nothing changed in the checkout" "$(g -C "$R" status --porcelain)" ""

# The hook as git runs it, on a push to a bare repository in the scratch folder.
mkh; g init -q --bare "$T/remote$n.git"; g -C "$R" remote add origin "$T/remote$n.git"; g -C "$R" config core.hooksPath .githooks
o="$(g -C "$R" push origin work 2>&1)"; is "a push of commits that keep every convention: exit" "$?" 0
sent="$(g -C "$R" rev-parse HEAD)"
is "a push of commits that keep every convention: the branch is on the remote" "$(g -C "$T/remote$n.git" rev-parse refs/heads/work 2>&1)" "$sent"
is "a push leaves the checkout on its branch" "$(g -C "$R" symbolic-ref --short HEAD 2>&1)" work
is "a push leaves nothing changed in the checkout" "$(g -C "$R" status --porcelain)" ""
edit README.md '| **gamma** | `/acme:gamma` |
' ''; g -C "$R" commit -qam "the table loses a row"
o="$(g -C "$R" push origin work 2>&1)"; is "a push of a commit that breaks a convention: exit" "$?" 1
has "a push of a commit that breaks a convention: the hook's words" "$o" "pre-push blocked: a convention of this repository's skills is broken in HEAD"
is "a push of a commit that breaks a convention: the remote is where it was" "$(g -C "$T/remote$n.git" rev-parse refs/heads/work 2>&1)" "$sent"
is "a refused push leaves the checkout on its branch" "$(g -C "$R" symbolic-ref --short HEAD 2>&1)" work
o="$(g -C "$R" push origin --delete work 2>&1)"; is "a push that deletes the branch, from that HEAD: exit" "$?" 0
is "a push that deletes the branch: the branch is gone from the remote" "$(g -C "$T/remote$n.git" for-each-ref refs/heads/work)" ""
# A source that git is given with spaces in it is written to the hook as it was given, before the id.
mkh; g init -q --bare "$T/remote$n.git"; g -C "$R" remote add origin "$T/remote$n.git"; g -C "$R" config core.hooksPath .githooks
g -C "$R" switch -qc bad; edit README.md "$breaks" ''; g -C "$R" commit -qam "the table loses a row"; bad="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
o="$(g -C "$R" push origin 'work@{0 minutes ago}:refs/heads/n1' 2>&1)"; is "a push whose source is written with spaces, of a commit that keeps every convention: exit" "$?" 0
is "a push whose source is written with spaces, of a commit that keeps every convention: the branch is on the remote" "$(g -C "$T/remote$n.git" rev-parse refs/heads/n1 2>&1)" "$(g -C "$R" rev-parse work)"
o="$(g -C "$R" push origin 'bad@{0 work ago}:refs/heads/n5' 2>&1)"; is "a push whose source is written with spaces and a word that names a branch which keeps every convention, of a commit that breaks one: exit" "$?" 1
has "a push whose source is written with spaces, of a commit that breaks a convention: the hook names that commit" "$o" "pre-push blocked: a convention of this repository's skills is broken in the pushed commit $bad\.$"
is "a push whose source is written with spaces, of a commit that breaks a convention: the branch is not on the remote" "$(g -C "$T/remote$n.git" for-each-ref refs/heads/n5)" ""
mkh; g init -q --bare "$T/remote$n.git"; g -C "$R" remote add origin "$T/remote$n.git"; g -C "$R" config core.hooksPath .githooks
g -C "$R" switch -qc bad; edit README.md "$breaks" ''; g -C "$R" commit -qam "the table loses a row"; bad="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
o="$(g -C "$R" push origin bad 2>&1)"; is "a push of another branch that breaks a convention, from a checkout that keeps them: exit" "$?" 1
has "a push of another branch that breaks a convention: the hook's words" "$o" "pre-push blocked: a convention of this repository's skills is broken in the pushed commit $bad\.$"
is "a push of another branch that breaks a convention: the branch is not on the remote" "$(g -C "$T/remote$n.git" for-each-ref refs/heads/bad)" ""
o="$(g -C "$R" push origin work bad 2>&1)"; is "a push of two branches at once, one of which breaks a convention: exit" "$?" 1
is "a push of two branches at once, one of which breaks a convention: neither is on the remote" "$(g -C "$T/remote$n.git" for-each-ref refs/heads)" ""
g -C "$R" switch -q bad
o="$(g -C "$R" push origin work 2>&1)"; is "a push of a branch that keeps every convention, from a checkout that breaks one: exit" "$?" 0
is "a push of a branch that keeps every convention, from a checkout that breaks one: the branch is on the remote" "$(g -C "$T/remote$n.git" rev-parse refs/heads/work 2>&1)" "$(g -C "$R" rev-parse work)"
g -C "$R" tag v1 work; o="$(g -C "$R" push origin v1 2>&1)"; is "a push of a tag on a commit that keeps every convention, from that checkout: exit" "$?" 0
is "a push of a tag on a commit that keeps every convention: the tag is on the remote" "$(g -C "$T/remote$n.git" rev-parse refs/tags/v1 2>&1)" "$(g -C "$R" rev-parse work)"
# A linked worktree is where git starts the hook with GIT_DIR set, and the checkout there has to be left as it was.
g -C "$R" switch -q work; g -C "$R" worktree add -q "$T/linked$n" -b linked work
o="$(g -C "$T/linked$n" push origin linked 2>&1)"; is "a push from a linked worktree, of commits that keep every convention: exit" "$?" 0
is "a push from a linked worktree: the branch is on the remote" "$(g -C "$T/remote$n.git" rev-parse refs/heads/linked 2>&1)" "$(g -C "$R" rev-parse linked)"
is "a push from a linked worktree leaves it on its branch" "$(g -C "$T/linked$n" symbolic-ref --short HEAD 2>&1)" linked
is "a push from a linked worktree leaves nothing changed in it" "$(g -C "$T/linked$n" status --porcelain)" ""
# A branch that has no commit in common with origin/main, pushed from a checkout of another branch, and git's notes.
mkh; g init -q --bare "$T/remote$n.git"; g -C "$R" remote add origin "$T/remote$n.git"; g -C "$R" config core.hooksPath .githooks
g -C "$R" push -q origin main 2>/dev/null; is "a push of main: the clone now holds origin/main" "$(g -C "$R" rev-parse refs/remotes/origin/main 2>&1)" "$(g -C "$R" rev-parse main)"
g -C "$R" switch -q --orphan pages; printf '%s\n' 'A page.' > "$R/index.html"; g -C "$R" add index.html; g -C "$R" commit -qm "a page"; pages="$(g -C "$R" rev-parse HEAD)"; g -C "$R" switch -q work
o="$(g -C "$R" push origin pages 2>&1)"; is "a push of a branch that has no commit in common with origin/main: exit" "$?" 0
is "a push of a branch that has no commit in common with origin/main: the branch is on the remote" "$(g -C "$T/remote$n.git" rev-parse refs/heads/pages 2>&1)" "$pages"
has "a push of a branch that has no commit in common with origin/main: the hook says there is no version to compare" "$o" "pre-push: the pushed commit $pages and origin/main have no commit in common in this clone, so there is no version to compare\.$"
g -C "$R" notes add -m "a note" work
o="$(g -C "$R" push origin work refs/notes/commits 2>&1)"; is "a push of git's notes beside a branch that keeps every convention: exit" "$?" 0
is "a push of git's notes beside a branch that keeps every convention: both are on the remote" "$(g -C "$T/remote$n.git" for-each-ref --format='%(refname)' refs/heads/work refs/notes | tr '\n' ' ')" "refs/heads/work refs/notes/commits "
g -C "$R" tag on-a-file "$(g -C "$R" rev-parse work:README.md)"
o="$(g -C "$R" push origin on-a-file 2>&1)"; is "a push of a tag on a file: exit" "$?" 0
is "a push of a tag on a file: the tag is on the remote" "$(g -C "$T/remote$n.git" rev-parse refs/tags/on-a-file 2>&1)" "$(g -C "$R" rev-parse work:README.md)"
# A push that sends nothing gives the hook no line, and the hook judges nothing: not even a HEAD that breaks a convention.
g -C "$R" push -q origin work 2>/dev/null; is "the branch is on the remote, so a push of it sends nothing" "$(g -C "$T/remote$n.git" rev-parse refs/heads/work 2>&1)" "$(g -C "$R" rev-parse work)"
g -C "$R" switch -qc broken work; edit README.md "$breaks" ''; g -C "$R" commit -qam "the table loses a row"; broken="$(g -C "$R" rev-parse HEAD)"
o="$(g -C "$R" push origin work 2>&1)"; is "a push of a branch that is up to date, from a HEAD that breaks a convention: exit" "$?" 0
lacks "a push of a branch that is up to date, from a HEAD that breaks a convention: the hook refuses nothing" "$o" "pre-push blocked"
# "Whichever branch is checked out" holds where the checkout has the hook: git finds none in one that has no .githooks/pre-push.
g -C "$R" switch -q pages
o="$(g -C "$R" push origin broken 2>&1)"; is "a push from a checkout that holds no .githooks/pre-push, of a branch that breaks a convention: git runs no hook, so exit" "$?" 0
is "a push from a checkout that holds no .githooks/pre-push: the branch is on the remote, unjudged" "$(g -C "$T/remote$n.git" rev-parse refs/heads/broken 2>&1)" "$broken"
# A shallow clone that stops short of where a branch and origin/main part holds no commit in common with it either, as
# the hook's header says: a skill that changed with the version as it was is pushed from there, under a line that
# says there is no version to compare, and is refused from the whole clone.
mkh; g init -q --bare "$T/remote$n.git"; g -C "$R" remote add origin "$T/remote$n.git"; g -C "$R" config core.hooksPath .githooks
printf '%s\n' 'One more line.' >> "$R/README.md"; g -C "$R" commit -qam "a line more"; g -C "$R" push -q origin main work 2>/dev/null
g clone -q --depth 1 --no-single-branch --branch work "file://$T/remote$n.git" "$T/shallow$n" 2>/dev/null; g -C "$T/shallow$n" config core.hooksPath .githooks
is "a clone of depth 1 is shallow, and holds origin/main" "$(g -C "$T/shallow$n" rev-parse --is-shallow-repository 2>&1) $(g -C "$T/shallow$n" rev-parse refs/remotes/origin/main 2>&1)" "true $(g -C "$R" rev-parse main)"
for clone in "$T/shallow$n" "$R"; do g -C "$clone" switch -qc more work; printf '%s\n' 'One more line.' >> "$clone/skills/alpha/SKILL.md"; g -C "$clone" commit -qam "a skill changes and the version does not"; done
o="$(g -C "$T/shallow$n" push origin more 2>&1)"; is "a push from a shallow clone that stops short of where the branch and origin/main part: exit" "$?" 0
has "a push from a shallow clone that stops short of where the branch and origin/main part: the hook says there is no version to compare" "$o" "^pre-push: HEAD and origin/main have no commit in common in this clone, so there is no version to compare\.$"
is "a push from a shallow clone that stops short of where the branch and origin/main part: the branch is on the remote" "$(g -C "$T/remote$n.git" rev-parse refs/heads/more 2>&1)" "$(g -C "$T/shallow$n" rev-parse more)"
o="$(g -C "$R" push origin more:refs/heads/whole 2>&1)"; is "the same change pushed from the whole clone: exit" "$?" 1
has "the same change pushed from the whole clone: the version is compared" "$o" "skills/ content changed but the plugin version is still 1\.0\.0"

# --- this repository
o="$(python3 "$C" check 2>&1)"; rc=$?
is "this repository keeps its own conventions: exit" "$rc" 0
[[ "$rc" -eq 0 ]] || echo "$o" | sed 's/^/    /'
has "this repository: the checker's own skill is one of those read" "$(python3 "$C" inventory 2>&1)" "^develop-skill	\.claude/skills/develop-skill	typed as /develop-skill"

echo "$pass passed, $fail failed"
if [[ "$fail" -eq 0 ]]; then rm -rf "$T"; else echo "scratch folder left for reading: $T"; fi
[[ "$fail" -eq 0 ]]
