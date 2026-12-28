#!/usr/bin/env bash
# test-check-skills.sh: tests .claude/skills/develop-skill/check-skills.py.
#
# Usage: tests/develop-skill/test-check-skills.sh
# Exit 0 if every case passes. It builds a small repository that keeps every
# convention (three skills a person can type, one that only Claude invokes,
# one script with its test), checks that it passes, and then breaks one
# convention at a time and checks that the break is named. The last cases run
# the checker on this repository itself, which has to pass, after the cases
# for .githooks/pre-push, which runs the checker before a push. It reaches
# no network. Scratch directories are left under the system temp folder.

set -uo pipefail
# shellcheck disable=SC2046  # the names are git's own, one word each
unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
C="$ROOT/.claude/skills/develop-skill/check-skills.py"
export PYTHONDONTWRITEBYTECODE=1
T="$(mktemp -d "${TMPDIR:-/tmp}/check-skills-test.XXXXXX")"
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
broken "a value with a colon and a space outside quotes" "skills/alpha	the value of \`description\` holds a colon followed by a space outside quotes"
mk; edit skills/delta/SKILL.md "  is wanted." "  is wanted: now."
broken "the same on a continued line" "skills/delta	the value of \`description\` holds a colon followed by a space outside quotes"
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
if python3 -c 'import yaml' 2>/dev/null; then
  mk; edit skills/alpha/SKILL.md "description: Use when the first letter is wanted." 'description: "Use when the first letter is wanted.'
  broken "with PyYAML, a quote that is never closed" "skills/alpha	the frontmatter does not parse as YAML"
else
  echo "note: PyYAML is not installed, so the case that needs it was not run"
fi

# --- a body
mk; printf '%s\n' 'Print field two with `awk "{print $2}"`.' >> "$R/skills/gamma/SKILL.md"
broken "a positional token in a body" "skills/gamma/SKILL.md	line 7 holds a positional token"
mk; printf '%s\n' 'Print field two with `awk "{print \$2}"`.' >> "$R/skills/gamma/SKILL.md"
run "$R"; is "the token escaped with a backslash: exit" "$rc" 0
mk; printf '%s\n' 'A template that reads $ARGUMENTS[1].' > "$R/skills/gamma/template.md"; printf '%s\n' '│   │   └── template.md' >> "$R/README.md"
broken "a positional token in another Markdown file of the skill" "skills/gamma/template.md	line 1 holds a positional token"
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
printf '%s\n' 'Then run `tool.py`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' '# and tool.py' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── tool.py' >> "$R/README.md"
run "$R"; is "a Python script that keeps every convention: exit" "$rc" 0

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

# --- a project skill
mk; mkdir -p "$R/.claude/skills/zeta"; printf '%s\n' '---' 'name: zeta' 'description: Use when working on this repository.' '---' 'Z.' > "$R/.claude/skills/zeta/SKILL.md"
broken "a project skill the README does not mention" ".claude/skills/zeta	README.md does not mention .claude/skills/zeta"
lacks "a project skill owes no table row and no manifest entry" "$o" "zeta	(README.md has no row|the description in)"
printf '%s\n' 'The project skill is in .claude/skills/zeta.' >> "$R/README.md"
run "$R"; is "a project skill the README mentions: exit" "$rc" 0
has "a project skill is counted" "$o" "in 5 skill\(s\)$"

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

# --- the home folder of whoever runs it
mk; mkdir "$T/home$n"; printf '%s\n' "see $T/home$n/notes.txt" > "$R/skills/gamma/notes.md"; printf '%s\n' '│   │   └── notes.md' >> "$R/README.md"
o="$(HOME="$T/home$n" python3 "$C" check "$R" 2>&1)"; is "an untracked file with the home folder in it: exit" "$?" 0
g -C "$R" add -A
o="$(HOME="$T/home$n" python3 "$C" check "$R" 2>&1)"; is "a tracked file with the home folder in it: exit" "$?" 1
has "a tracked file with the home folder in it: named" "$o" "^FAIL	skills/gamma/notes.md	line 1 holds the home folder of whoever is running this check"
o="$(HOME="$T/home$n/" python3 "$C" check "$R" 2>&1)"; is "the same with HOME written with a slash at its end: exit" "$?" 1
o="$(HOME="$T/elsewhere" python3 "$C" check "$R" 2>&1)"; is "another person's home folder is not looked for: exit" "$?" 0

# --- what the checkout changed since a base
mk; printf '%s\n' '#!/usr/bin/env bash' '# new.sh: new.' '# Usage: new.sh' '# Exit 0.' 'echo done' > "$R/skills/alpha/new.sh"; chmod +x "$R/skills/alpha/new.sh"
printf '%s\n' 'Then run `new.sh`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' '# and new.sh' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── new.sh' >> "$R/README.md"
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
mk; printf '%s\n' 'UNVERIFIED: how long a token lasts.' 'Write UNVERIFIED beside a claim with no source.' >> "$R/skills/gamma/SKILL.md"
run "$R"; is "the word UNVERIFIED in a body: exit" "$rc" 0
has "the word UNVERIFIED in a body: a note with the count" "$o" "^note	skills/gamma	SKILL.md holds the word UNVERIFIED 2 time\(s\)"
mk; run --base no-such-ref "$R"; is "a base that is no commit: exit" "$rc" 3
has "a base that is no commit: said in one line" "$o" "^VERDICT: error \(git merge-base failed in "
is "a base that is no commit: one line" "$(wc -l <<<"$o" | tr -d ' ')" 1

# --- arguments, and a folder that is no such repository
run; o="$(python3 "$C" 2>&1)"; is "no subcommand: exit" "$?" 3
has "no subcommand: usage, then the verdict" "$(tail -n 1 <<<"$o")" "^VERDICT: error \(usage\)$"
has "no subcommand: the usage text" "$o" "^  check-skills.py check \[--base REF\] \[REPO\]$"
mk; run "$R" extra; is "two repositories: exit" "$rc" 3
run --base; is "--base without a value: exit" "$rc" 3
run --nonsense; is "an option that is not one: exit" "$rc" 3
mkdir -p "$T/empty/.claude-plugin"; printf '%s\n' '{"name": "acme"}' > "$T/empty/.claude-plugin/plugin.json"
run "$T/empty"; is "a repository with no skill: exit" "$rc" 3
has "a repository with no skill: said" "$o" "^VERDICT: error \(no skill found under "
run "$T/nowhere"; is "a folder that is not there: exit" "$rc" 3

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
o="$(python3 "$C" inventory "$T/nowhere" 2>&1)"; is "inventory of a folder that is not there: exit" "$?" 3

# --- the pre-push hook, which runs the checker and then compares the versions
mkh() { mk; mkdir -p "$R/.githooks" "$R/.claude/skills/develop-skill"; cp "$ROOT/.githooks/pre-push" "$R/.githooks/"; cp "$C" "$R/.claude/skills/develop-skill/"
        g -C "$R" add -A; g -C "$R" commit -qm "the hook and the checker"; g -C "$R" switch -qc work; }
hook() { o="$(cd "$R" && bash .githooks/pre-push 2>&1 < /dev/null)"; rc=$?; }
mkh; hook; is "hook, nothing changed: exit" "$rc" 0
is "hook, nothing changed: silent" "$o" ""
mkh; edit README.md '| **gamma** | `/acme:gamma` |
' ''; g -C "$R" commit -qam "the table loses a row"
hook; is "hook, a convention broken: exit" "$rc" 1
has "hook, a convention broken: says it blocked" "$o" "pre-push blocked: a convention of this repository's skills is broken"
has "hook, a convention broken: the checker's line" "$o" "^FAIL	skills/gamma	README.md has no row for it in the skills table"
has "hook, a convention broken: how to go on" "$o" "git push --no-verify"
mkh; printf '%s\n' 'One more line.' >> "$R/skills/gamma/SKILL.md"; g -C "$R" commit -qam "a skill changes"
hook; is "hook, a skill changed and the version did not: exit" "$rc" 1
has "hook, a skill changed and the version did not: said" "$o" "skills/ content changed but the plugin version is still 1.0.0"
edit .claude-plugin/plugin.json '"version": "1.0.0"' '"version": "1.0.1"'; edit .claude-plugin/marketplace.json '"version": "1.0.0"' '"version": "1.0.1"'; g -C "$R" commit -qam "bump"
hook; is "hook, a skill changed and both versions moved: exit" "$rc" 0
mkh; printf '%s\n' '#!/usr/bin/env bash' '# new.sh: new.' '# Usage: new.sh' '# Exit 0.' 'echo done' > "$R/skills/alpha/new.sh"; chmod +x "$R/skills/alpha/new.sh"
printf '%s\n' 'Then run `new.sh`.' >> "$R/skills/alpha/SKILL.md"; printf '%s\n' '# and new.sh' >> "$R/tests/alpha/test-run.sh"; printf '%s\n' '│   │   └── new.sh' >> "$R/README.md"
g -C "$R" add -A; g -C "$R" commit -qm "a new script"
hook; is "hook, a script added on the branch with no verdict line: exit" "$rc" 1
has "hook, a script added on the branch with no verdict line: the base is the branch's fork from main" "$o" "^FAIL	skills/alpha/new.sh	is a new script that prints no \`VERDICT:\` line"
mkh; printf 'A dash \xe2\x80\x94 here.\n' >> "$R/README.md"; g -C "$R" commit -qam "a dash"
hook; is "hook, a note and no finding: exit" "$rc" 0
has "hook, a note and no finding: the note is shown" "$o" "^note	README.md	1 line\(s\) added since [0-9a-f]{40} hold an em or en dash$"
mkh; g -C "$R" branch -qD main; hook; is "hook, no main to compare with, conventions kept: exit" "$rc" 0
edit README.md '| **gamma** | `/acme:gamma` |
' ''; hook; is "hook, no main to compare with, a convention broken: exit" "$rc" 1
mkh; g -C "$R" rm -q .claude/skills/develop-skill/check-skills.py; edit README.md '| **gamma** | `/acme:gamma` |
' ''; g -C "$R" commit -qam "no checker"
hook; is "hook, in a checkout without the checker: only the versions are compared" "$rc" 0
mkh; printf '%s\n' 'not json' > "$R/.claude-plugin/plugin.json"
hook; is "hook, a checker that could not tell: exit" "$rc" 1
has "hook, a checker that could not tell: its words" "$o" "^VERDICT: error \(cannot read the plugin's name"

# --- this repository
o="$(python3 "$C" check 2>&1)"; rc=$?
is "this repository keeps its own conventions: exit" "$rc" 0
[[ "$rc" -eq 0 ]] || echo "$o" | sed 's/^/    /'
has "this repository: the checker's own skill is one of those read" "$(python3 "$C" inventory 2>&1)" "^develop-skill	\.claude/skills/develop-skill	typed as /develop-skill"

echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
