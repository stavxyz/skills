#!/usr/bin/env bash
# test-check-skills.sh: tests .claude/skills/develop-skill/check-skills.py.
#
# Usage: tests/develop-skill/test-check-skills.sh
# Exit 0 if every case passes. It builds a small repository that keeps every
# convention (three skills a person can type, one that only Claude invokes,
# one script with its test), checks that it passes, and then breaks one
# convention at a time and checks that the break is named. Each frontmatter
# case is read twice, with PyYAML where this python3 has it and with the
# import made to fail, and has to get the same answer. The last cases run
# the checker on this repository itself, which has to pass, after the cases
# for .githooks/pre-push, which runs the checker on a copy of each commit a
# push sends: by hand, with the lines git would write to it, and as git runs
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
# What YAML does not read, this script's own reader does not read either.
mk; edit skills/alpha/SKILL.md "description: Use when" "description:$(printf '\t')Use when"
both "a tab between a field and its value" 1 "skills/alpha	line 3: a tab stands before the value of \`description\`, and YAML reads no tab there"
mk; edit skills/alpha/SKILL.md "Use when the first letter" "Use when$(printf '\t')the first letter"
both "a tab inside a value that is not in quotes" 1 "skills/alpha	the value of \`description\` holds a tab outside quotes"
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." "description: \"Use when$(printf '\t')the first letter is wanted.\""
both "a tab inside a value in quotes" 0
mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: "Use when \d, a digit, is wanted."'
both "an escape between double quotes that YAML does not know" 1 "skills/alpha	the value of \`description\` holds \`\\\\d\` between double quotes, which is no escape YAML knows"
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
# The test's exit 0 is no answer by itself: without grep it finds nothing and still exits 0.
mkdir "$T/nogrep"; for tool in git dirname; do printf '%s\n' '#!/bin/sh' "exec $(command -v "$tool") \"\$@\"" > "$T/nogrep/$tool"; done
printf '%s\n' '#!/bin/sh' "exec $BASH \"\$@\"" > "$T/nogrep/bash"; chmod +x "$T/nogrep/git" "$T/nogrep/dirname" "$T/nogrep/bash"
o="$(PATH="$T/nogrep" "$PY" "$C" check "$R" 2>&1)"; is "no grep for the test that looks for the tokens, over a body that holds one: exit 3, and not a pass" "$?" 3
has "no grep for the test that looks for the tokens: said in the verdict" "$(tail -n 1 <<<"$o")" "^VERDICT: error \(tests/skill-bodies/test-no-positional-tokens\.sh exited 0 without saying that it read 4 file\(s\): .*grep"
mk; printf '%s\n' '#!/usr/bin/env bash' 'echo "ok: no positional tokens in 0 skill bodies"' > "$R/tests/skill-bodies/test-no-positional-tokens.sh"
run "$R"; is "a test for the tokens that says it read another number of files: exit 3" "$rc" 3
has "a test for the tokens that says it read another number of files: said" "$o" "^VERDICT: error \(tests/skill-bodies/test-no-positional-tokens\.sh exited 0 without saying that it read 4 file\(s\): ok: no positional tokens in 0 skill bodies\)$"
mk; rm "$R/tests/skill-bodies/test-no-positional-tokens.sh"
broken "the test that looks for the tokens is gone" "tests/skill-bodies/test-no-positional-tokens.sh	is missing, so skill bodies were not searched"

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
mk; printf '%s\n' '#!/usr/bin/env bash' 'echo "could not look"; exit 2' > "$R/tests/skill-bodies/test-no-positional-tokens.sh"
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

# What is judged is each commit a push sends, whichever branch is checked out.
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

# --- this repository
o="$(python3 "$C" check 2>&1)"; rc=$?
is "this repository keeps its own conventions: exit" "$rc" 0
[[ "$rc" -eq 0 ]] || echo "$o" | sed 's/^/    /'
has "this repository: the checker's own skill is one of those read" "$(python3 "$C" inventory 2>&1)" "^develop-skill	\.claude/skills/develop-skill	typed as /develop-skill"

echo "$pass passed, $fail failed"
if [[ "$fail" -eq 0 ]]; then rm -rf "$T"; else echo "scratch folder left for reading: $T"; fi
[[ "$fail" -eq 0 ]]
