#!/usr/bin/env python3
"""check-skills.py: the conventions of this repository's skills that a command can decide.

Usage:
  check-skills.py check [--base REF] [REPO]
      Reads every skill of REPO (default: the repository this file is in):
      the plugin's, under skills/, and the project's own, under
      .claude/skills/. Prints one line for each thing it found,
      `FAIL<tab>where<tab>what` or `note<tab>where<tab>what`, then a
      `VERDICT:` line. A FAIL is a convention that is broken. A note is
      something to read that a command cannot judge.
      What it checks, per skill: the frontmatter opens the file, parses,
      names only fields Claude Code knows, and has a `name` equal to the
      folder and a `description` that fits the listing; no positional token
      in a body; each bundled script is executable, parses, says in its
      header how to run it and what its exit codes mean, is named in the
      skill's SKILL.md, and has a test under tests/<skill>/ that names it;
      the README and the two manifests name the skill in every place they
      name the others. Per repository: the two version fields are equal,
      and no tracked file holds the home folder of whoever runs this.
      With --base REF it also reads what the checkout changed since it
      left REF: a script added since then must print a `VERDICT:` line, and
      lines added with an em or en dash are counted in a note.
      It reads the files as they are in the checkout, committed or not,
      and changes nothing. The part --base adds asks git, so it does not
      see a file git does not track yet.
      Exit 0 when nothing failed, 1 when something did, 3 when REPO could
      not be read or the arguments are wrong.
  check-skills.py inventory [REPO]
      Prints, for every skill, its name, how it is invoked, its
      description, and for each bundled script what its header says it
      does, the lines that say how to run it, and the verdicts it prints. Read it before designing a skill:
      it is the list of what a new skill can call or sit beside.
      Exit 0, or 3 when REPO could not be read.
"""
import ast
import json
import os
import re
import subprocess
import sys

# The frontmatter fields Claude Code acts on or accepts, from the table at
# https://code.claude.com/docs/en/skills ("Frontmatter reference"), read on 2026-12-28. The
# page says of any other: "Claude Code ignores a field it doesn't recognize without reporting
# an error", so a misspelt field is silent, and this list is what makes it loud. Re-read the
# table when a field is refused here that the page lists.
FIELDS = {"name", "description", "when_to_use", "argument-hint", "arguments", "disable-model-invocation",
          "user-invocable", "allowed-tools", "disallowed-tools", "model", "effort", "context", "agent",
          "background", "hooks", "paths", "shell", "metadata", "license", "compatibility"}
# The same page: "the combined `description` and `when_to_use` text is truncated at 1,536
# characters in the skill listing".
LISTING_LIMIT = 1536
FALSE = {"false", "no", "off", "0"}   # the page: booleans "accept `yes`, `no`, `on`, `off`, `1`, and `0` in any letter case"
NAME = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
FIELD = re.compile(r"^([A-Za-z_][A-Za-z0-9_-]*):(?:[ \t]+(.*))?$")
DASHES = ("\u2014", "\u2013")
TOKENS_TEST = "tests/skill-bodies/test-no-positional-tokens.sh"


class Failed(Exception):
    """The question could not be answered."""


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError as err:
        raise Failed(f"cannot read {path}: {err.strerror}")


def git(repo, *args):
    try:
        done = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, errors="replace")
    except OSError as err:
        raise Failed(f"cannot run git: {err.strerror}")
    if done.returncode:
        raise Failed(f"git {args[0]} failed in {repo}: {' '.join(done.stderr.split())}")
    return done.stdout


def frontmatter(text):
    """(fields, problems) of a SKILL.md. fields maps each top-level field to its value as one
    line of text. The reading is a small one of its own, since Python ships no YAML reader:
    a field starts a line, and indented lines after it continue its value. Where PyYAML is
    installed the block is parsed with it too, and what it refuses is a problem."""
    lines = text.split("\n")
    if lines[0] != "---":
        return {}, ["the file does not open with `---`, so Claude Code reads no frontmatter and takes the whole file as the body"]
    try:
        end = lines.index("---", 1)
    except ValueError:
        return {}, ["the frontmatter has no closing `---`"]
    fields, problems, key = {}, [], None
    for number, line in enumerate(lines[1:end], 2):
        found = FIELD.match(line)
        if found:
            key = found.group(1)
            if key in fields:
                problems.append(f"line {number}: the field `{key}` is given twice")
            fields[key] = [found.group(2) or ""]
        elif key and (not line.strip() or line[0] in " \t"):
            fields[key].append(line.strip())
        elif line.strip() and not line.startswith("#"):
            problems.append(f"line {number} of the frontmatter is neither a field nor the continuation of one")
    for key, parts in fields.items():
        value = " ".join(part for part in parts if part)
        block = parts[0] in (">", ">-", ">+", "|", "|-", "|+")
        if block:
            value = " ".join(part for part in parts[1:] if part)
        elif len(value) > 1 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        elif parts[0] and not value.startswith(("[", "{")) and " #" in value:
            problems.append(f"the value of `{key}` holds ` #` outside quotes: YAML takes the rest of the line for a comment, so the"
                            f" value ends at `{value[:value.index(' #')][-30:]}`. Put the value in quotes")
        elif parts[0] and not value.startswith(("[", "{")) and re.search(r":(\s|$)", value):
            problems.append(f"the value of `{key}` holds a colon followed by a space outside quotes: YAML does not read that as"
                            f" text, and a frontmatter that does not parse loads with no fields set. Put the value in quotes")
        fields[key] = value
    try:
        import yaml
    except ImportError:
        return fields, problems
    if problems:
        return fields, problems   # PyYAML would say the same again, in its own words
    try:
        parsed = yaml.safe_load("\n".join(lines[1:end]))
    except yaml.YAMLError as err:
        return fields, problems + [f"the frontmatter does not parse as YAML ({' '.join(str(err).split())[:160]}), and one that does not parse loads with no fields set"]
    if not isinstance(parsed, dict):
        return fields, problems + ["the frontmatter is not a list of fields"]
    for key, value in parsed.items():
        if isinstance(value, (str, bool, int, float)):
            fields[str(key)] = " ".join(str(value).split())
    return fields, problems


def header(path, text):
    """The part of a script that is written for whoever runs it: a Python file's docstring,
    and the comment lines that open a shell script."""
    if path.endswith(".py"):
        try:
            return ast.get_docstring(ast.parse(text)) or ""
        except SyntaxError:
            return ""
    kept = []
    for line in text.split("\n"):
        if line.startswith("#"):
            kept.append(line.lstrip("#").strip() if not line.startswith("#!") else "")
        elif line.strip():
            break
    return "\n".join(kept)


def purpose(head):
    """What a header says the script is for: its first paragraph, as one line, when that comes
    before the `Usage:` line. "" when the header opens with its usage."""
    kept = []
    for line in head.split("\n"):
        if re.match(r"\s*Usage:", line) or (kept and not line.strip()):
            break
        if line.strip():
            kept.append(line.strip())
    return " ".join(kept)


def usage_lines(head):
    """The lines of a header from its `Usage:` line to the next blank one, at most eight."""
    lines, kept = head.split("\n"), []
    for at, line in enumerate(lines):
        if re.match(r"\s*Usage:", line):
            for more in lines[at:at + 8]:
                if not more.strip() and kept:
                    break
                kept.append(more.rstrip())
            break
    return kept


class Skill:
    def __init__(self, repo, folder, plugin):
        self.repo, self.folder, self.plugin = repo, folder, plugin   # plugin: the plugin's name, or "" for a project skill
        self.name = os.path.basename(folder)
        self.where = os.path.relpath(folder, repo)
        self.text = read(os.path.join(folder, "SKILL.md"))
        self.fields, self.problems = frontmatter(self.text)
        self.files = sorted(name for name in os.listdir(folder)
                            if name != "SKILL.md" and not name.startswith(".") and os.path.isfile(os.path.join(folder, name)))
        self.scripts = [name for name in self.files if name.endswith((".sh", ".py"))]

    @property
    def typed(self):
        """Whether a person can type it as a command."""
        return self.fields.get("user-invocable", "true").lower() not in FALSE

    @property
    def command(self):
        return f"/{self.plugin}:{self.name}" if self.plugin else f"/{self.name}"


def skills_of(repo):
    try:
        plugin = json.loads(read(os.path.join(repo, ".claude-plugin", "plugin.json"))).get("name", "")
    except (ValueError, AttributeError) as err:
        raise Failed(f"cannot read the plugin's name from .claude-plugin/plugin.json: {err}")
    found = []
    for root, owner in (("skills", plugin), (os.path.join(".claude", "skills"), "")):
        top = os.path.join(repo, root)
        if os.path.isdir(top):
            for name in sorted(os.listdir(top)):
                if os.path.isfile(os.path.join(top, name, "SKILL.md")):
                    found.append(Skill(repo, os.path.join(top, name), owner))
    if not found:
        raise Failed(f"no skill found under {repo}: is it this repository?")
    return found


def check_frontmatter(skill):
    out = list(skill.problems)
    fields = skill.fields
    for key in sorted(set(fields) - FIELDS):
        out.append(f"the frontmatter field `{key}` is not one Claude Code knows, and it ignores such a field without an error:"
                   f" check the spelling against the frontmatter reference (hyphens, except in `when_to_use`)")
    if fields.get("name", "") != skill.name:
        out.append(f"the frontmatter `name` is `{fields.get('name', '')}` and the folder is `{skill.name}`: they must be the same")
    if not NAME.match(skill.name):
        out.append("the folder's name must be lower-case words of letters and digits joined by single hyphens")
    listed = " ".join(part for part in (fields.get("description", ""), fields.get("when_to_use", "")) if part)
    if not fields.get("description"):
        out.append("the frontmatter has no `description`, which is what Claude reads to decide when to use the skill")
    elif len(listed) > LISTING_LIMIT:
        out.append(f"`description` and `when_to_use` are {len(listed)} characters together, and the skill listing cuts them at {LISTING_LIMIT}")
    return out


def check_scripts(skill):
    out = []
    tests = os.path.join(skill.repo, "tests", skill.name)
    test_texts = [read(os.path.join(tests, name)) for name in sorted(os.listdir(tests))
                  if name.startswith("test-") and name.endswith(".sh")] if os.path.isdir(tests) else []
    for name in skill.scripts:
        path = os.path.join(skill.folder, name)
        text = read(path)
        if not os.access(path, os.X_OK):
            out.append(f"{name} is not executable")
        if name.endswith(".py"):
            try:
                ast.parse(text)
            except SyntaxError as err:
                out.append(f"{name} does not parse: line {err.lineno}: {err.msg}")
                continue
        else:
            done = subprocess.run(["bash", "-n", path], capture_output=True, text=True, errors="replace")
            if done.returncode:
                out.append(f"{name} does not parse: {' '.join(done.stderr.split())[:200]}")
                continue
        head = header(name, text)
        if not usage_lines(head):
            out.append(f"{name} has no `Usage:` line in its header (the comment that opens it, or its docstring)")
        if not re.search(r"\bexit", head, re.I):
            out.append(f"{name} does not say in its header what its exit codes mean")
        if name not in skill.text:
            out.append(f"{name} is not named in SKILL.md, so no session is told to run it")
        if not any(name in text for text in test_texts):
            out.append(f"{name} has no test: no tests/{skill.name}/test-*.sh names it")
    return out


def check_readme(skill, everyone, readme):
    out = []
    if not skill.plugin:
        if f".claude/skills/{skill.name}" not in readme:
            out.append(f"README.md does not mention .claude/skills/{skill.name}")
        return out
    lines = readme.split("\n")
    if not any(line.startswith(f"| **{skill.name}** |") for line in lines):
        out.append(f"README.md has no row for it in the skills table (a line that starts `| **{skill.name}** |`)")
    tree = [line for line in lines if re.search(rf"[├└]── {re.escape(skill.name)}/", line)]
    if not tree:
        out.append(f"README.md does not show {skill.name}/ in its layout tree")
    elif len(tree) < 2 and os.path.isdir(os.path.join(skill.repo, "tests", skill.name)):
        out.append(f"README.md shows {skill.name}/ once in its layout tree, and it has a folder under skills/ and one under tests/")
    for name in skill.files:
        if not any(re.search(rf"[├└]── {re.escape(name)}(\s|$)", line) for line in lines):
            out.append(f"README.md does not show {name} in its layout tree")
    links = [line for line in lines if re.match(r'ln -s "\$PWD/skills/skills/', line)]
    if links and not any(f'skills/skills/{skill.name}"' in line for line in links):
        out.append(f"README.md has no `ln -s` line for it among the symlink install's")
    if skill.typed:
        if not any(re.match(rf"#+ `{re.escape(skill.command)}`", line) for line in lines):
            out.append(f"README.md has no section headed `{skill.command}`")
        typed = [other for other in everyone if other.plugin and other.typed]
        for form, spell in (("as a plugin command", lambda s: f"`{s.command}`"), ("by its bare name", lambda s: f"`/{s.name}`")):
            for number, line in enumerate(lines, 1):
                if line.startswith("|"):
                    continue
                named = [other for other in typed if spell(other) in line]
                if len(named) >= 3 and skill not in named:
                    out.append(f"README.md line {number} lists the skills {form} and leaves it out")
    return out


def check_manifests(repo, skills):
    out = []
    try:
        plugin = json.loads(read(os.path.join(repo, ".claude-plugin", "plugin.json")))
        market = json.loads(read(os.path.join(repo, ".claude-plugin", "marketplace.json")))
        listed = market["plugins"][0]["description"]
        versions = plugin["version"], market["metadata"]["version"]
        described = plugin["description"]
    except (ValueError, KeyError, IndexError, TypeError) as err:
        return [(".claude-plugin", f"a manifest could not be read: {type(err).__name__}: {err}")]
    if versions[0] != versions[1]:
        out.append((".claude-plugin", f"plugin.json is at version {versions[0]} and marketplace.json at {versions[1]}: they must be equal"))
    for skill in skills:
        if skill.plugin and skill.typed:
            for file, text in (("plugin.json", described), ("marketplace.json", listed)):
                if skill.command not in text:
                    out.append((skill.where, f"the description in .claude-plugin/{file} does not name {skill.command}"))
    return out


def check_tokens(repo, skills):
    """Positional tokens, by the test that already looks for them: one pattern, in one place."""
    test = os.path.join(repo, TOKENS_TEST)
    files = [os.path.join(skill.folder, name) for skill in skills for name in ["SKILL.md", *skill.files] if name.endswith(".md")]
    if not os.path.isfile(test):
        return [(TOKENS_TEST, "is missing, so skill bodies were not searched for positional tokens")]
    done = subprocess.run(["bash", test, *files], capture_output=True, text=True, errors="replace")
    if done.returncode == 0:
        return []
    hits = [line for line in done.stdout.split("\n") if re.match(r".+:\d+:", line)]
    return [(os.path.relpath(hit.split(":", 1)[0], repo), f"line {hit.split(':', 2)[1]} holds a positional token, which Claude Code"
             f" replaces with an argument of the call: escape it with a backslash") for hit in hits] or \
           [(TOKENS_TEST, f"failed without naming a line: {' '.join((done.stdout + done.stderr).split())[:200]}")]


def check_home(repo):
    home = os.path.expanduser("~").rstrip("/")
    if not home or home == "/":
        return []
    out = []
    for name in git(repo, "ls-files", "-z").split("\0"):
        path = os.path.join(repo, name)
        if name and os.path.isfile(path) and not os.path.islink(path):
            for number, line in enumerate(read(path).split("\n"), 1):
                if home + "/" in line:
                    out.append((name, f"line {number} holds the home folder of whoever is running this check, and the repository is public"))
                    break
    return out


def check_changes(repo, ref):
    fails, notes = [], []
    base = git(repo, "merge-base", ref, "HEAD").strip()
    for line in git(repo, "diff", "--name-status", "--diff-filter=A", "--no-renames", base, "--", "skills", ".claude/skills").split("\n"):
        name = line.split("\t")[-1]
        if name.endswith((".sh", ".py")) and os.path.isfile(os.path.join(repo, name)) and "VERDICT:" not in read(os.path.join(repo, name)):
            fails.append((name, "is a new script that prints no `VERDICT:` line: a caller that has lost the exit code has nothing to read"))
    counts, name = {}, ""
    for line in git(repo, "diff", "--no-color", "--no-ext-diff", "-U0", base, "--").split("\n"):
        if line.startswith("+++ "):
            name = line[6:] if line.startswith("+++ b/") else ""
        elif line.startswith("+") and name and any(dash in line for dash in DASHES):
            counts[name] = counts.get(name, 0) + 1
    for name, count in sorted(counts.items()):
        notes.append((name, f"{count} line(s) added since {ref} hold an em or en dash"))
    return fails, notes


def cmd_check(args):
    ref = None
    if args[:1] == ["--base"]:
        if len(args) < 2:
            raise Failed("usage")
        ref, args = args[1], args[2:]
    if len(args) > 1 or (args and args[0].startswith("-")):
        raise Failed("usage")
    repo = os.path.abspath(args[0]) if args else os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
    skills = skills_of(repo)
    readme = read(os.path.join(repo, "README.md"))
    fails, notes = [], []
    for skill in skills:
        for what in check_frontmatter(skill) + check_scripts(skill) + check_readme(skill, skills, readme):
            fails.append((skill.where, what))
        if "UNVERIFIED" in skill.text:
            notes.append((skill.where, f"SKILL.md holds the word UNVERIFIED {skill.text.count('UNVERIFIED')} time(s): each is either an"
                                       f" instruction to write that word or a claim a session will act on that has no source yet"))
    fails += check_manifests(repo, skills) + check_tokens(repo, skills) + check_home(repo)
    if ref:
        more_fails, more_notes = check_changes(repo, ref)
        fails, notes = fails + more_fails, notes + more_notes
    for kind, found in (("FAIL", fails), ("note", notes)):
        for where, what in found:
            print(f"{kind}\t{where}\t{what}")
    said = f", and {len(notes)} note(s) to read" if notes else ""
    if fails:
        print(f"VERDICT: {len(fails)} convention(s) broken across {len(skills)} skill(s){said}")
        return 1
    print(f"VERDICT: no convention broken that a command can check, in {len(skills)} skill(s){said}")
    return 0


def cmd_inventory(args):
    if len(args) > 1 or (args and args[0].startswith("-")):
        raise Failed("usage")
    repo = os.path.abspath(args[0]) if args else os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
    skills = skills_of(repo)
    for skill in skills:
        how = f"typed as {skill.command}" if skill.typed else "invoked by Claude only"
        if skill.fields.get("disable-model-invocation", "false").lower() not in FALSE:
            how += ", never loaded by Claude without being typed"
        if skill.fields.get("context") == "fork":
            how += ", runs in a subagent"
        print(f"{skill.name}\t{skill.where}\t{how}")
        print(f"  description: {skill.fields.get('description', '(none)')}")
        for name in skill.files:
            if name not in skill.scripts:
                print(f"  {name}: a file the skill reads")
                continue
            text = read(os.path.join(skill.folder, name))
            head = header(name, text)
            lines = usage_lines(head)
            print(f"  {name}:")
            if purpose(head):
                print(f"      does: {purpose(head)}")
            for line in lines or ["(no Usage: line)"]:
                print(f"      {line.strip()}")
            verdicts = sorted({" ".join(found.split()) for found in re.findall(r"VERDICT: ?([A-Za-z][^\"'\\$%{}<>\n]*)", text)})
            if verdicts:
                print(f"      verdicts: {'; '.join(verdicts)}")
    print(f"VERDICT: {len(skills)} skill(s), {sum(len(skill.scripts) for skill in skills)} script(s)")
    return 0


def main(argv):
    commands = {"check": cmd_check, "inventory": cmd_inventory}
    try:
        if len(argv) < 2 or argv[1] not in commands:
            raise Failed("usage")
        return commands[argv[1]](argv[2:])
    except Failed as err:
        if str(err) == "usage":
            print(__doc__.split("\n\n", 1)[1].rstrip(), file=sys.stderr)
            print("VERDICT: error (usage)")
        else:
            print(f"VERDICT: error ({err})")
        return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv))
