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
      folder and a `description` that is text and fits the listing (as is
      `when_to_use`, where there is one), no field is given twice, and no
      sentence field holds ` #` outside quotes, where YAML would end the
      value; no positional token in a SKILL.md, nor in any other `.md`
      file of a skill; each bundled script is executable, parses, says in its
      header how to run it (a `Usage:` part that names it) and what its
      exit codes mean, is named in the skill's SKILL.md, and has a test
      under tests/<skill>/ that names it on a line that is no comment; the
      README and the two manifests name the skill in every place they name
      the others, and an `ln -s` line of the README links the skill under
      its own name, which is this repository's convention and no rule of
      Claude Code's. The README's skills table is the first table whose
      header row opens `| Skill | Command |`, however those two cells are
      spaced (`|Skill|Command|` too), with a row of dashes on the line
      after it, and outside a fenced block: a plugin skill has its row
      there, a row in another table does not count, and a README with no
      such table is a FAIL where the plugin has a skill. A bundled script
      is a file
      anywhere under the skill's
      folder that ends in .sh or .py or opens with `#!`. One whose `#!`
      line names neither Python nor sh, bash, or dash is not parsed, zsh
      and ksh among them, and is named in a note. Any other
      file that is executable is a FAIL, and one with no ending is named
      in a note, since nothing says whether it is a script. A file or a
      folder in a skill whose name starts with a dot is not read, and is
      named in a note, unless it is an empty file. A file git is told to
      ignore, a `.DS_Store` among them, is named all the same. A folder
      beside the skills that holds no SKILL.md, a link that leads nowhere,
      a link to a folder inside a skill, which is not followed, and a
      place that still names a plugin skill which is not there (a row of
      the README's skills table, a section, an `ln -s` line, a command in
      a manifest's description) are each a FAIL. Per repository: the two
      version fields are equal to each other, and no tracked file holds
      the home folder of whoever runs this. Whether the version moved
      when a skill changed is the pre-push hook's question, not this one's.
      With --base REF it also reads what the checkout changed since it
      left REF: a script added since then must print a `VERDICT:` line
      (a comment does not count, nor does a docstring in Python), lines
      added with an em or en dash are counted in a note, and the
      note on the word UNVERIFIED is printed only for a SKILL.md that
      changed. That note counts the word, as a word of its own
      (`CURRENCY_UNVERIFIED` is none), where Markdown shows it as text
      and not as code, with or without a base. One or two underscores
      on each side of the word are emphasis and no part of a word
      (`__UNVERIFIED__` is counted). Code is a fenced block, which
      opens on a line that starts with three or more backticks or
      tildes, at any indentation and after the markers of a list item
      (`- `, `* `, `+ `, `1. `, `1) `), with no backtick after a run of
      backticks, and closes on a line that holds only a run of the same
      character at least as long (one that is never closed runs to the
      end of the file, one in a list item too); and on a line outside
      such a block, what stands between a run of backticks and the next
      run of the same length. A backtick with no such partner hides
      nothing. A fence behind the `>` of a block quote is not read as
      one. The note miscounts these: a code span that runs over two
      lines, a span that closes at the start of a line before another
      span on that line, backticks written with a backslash, the word
      in an HTML comment, and the word between three or more
      underscores. So write the word bare where it marks a claim.
      A file git does not track yet, and is not told to ignore,
      counts as added. REF has to name a commit here and may not start
      with `-`: without one the answer is exit 3, and a REF that is behind
      counts more as new.
      The frontmatter is read by a small reader of this script's own.
      Where PyYAML is installed it decides whether the block parses and
      what the values are. Without PyYAML a note says so: the script's
      own reader knows the YAML these files use, not all of YAML. A
      tab is one place where it knows less: it names a tab in a value on
      the field's own line, and one on a later line that holds no quote
      and does not begin inside a quoted value. A quoted value is what
      this reader pairs as one: a quote opens it at the start of a line
      or after a blank or one of `[{,:`, in the middle of plain text too
      (`note: 6 " wide`, `note: get 'em`), and no line from there to the
      quote that closes it is judged. Nor is any line below one that
      opens a nested block of text (`note: |`, the same with a tag or an
      anchor before the bar, and a bar alone on the line under its key,
      indented further than the key), to the end of the field, a
      sibling key among them. A tab in a
      line's indentation, and one on a later line that holds a quote, it
      does not judge either, and PyYAML refuses both outside quotes.
      It reads the files as they are in the checkout, committed or not,
      and changes nothing.
      Exit 0 when nothing failed, 1 when something did, 3 when REPO could
      not be read, the arguments are wrong, or the check itself failed.
  check-skills.py inventory [REPO]
      Prints, for every skill, its name, how it is invoked, its
      description, and for each bundled script what its header says it
      does, each line of its usage that starts a way to run it, and the
      verdicts found in its text (a verdict the script builds from a
      variable is not found). Read it before designing a skill: it is the
      list of what a new skill can call or sit beside.
      Exit 0, or 3 when REPO could not be read.
"""
import ast
import json
import os
import re
import stat
import subprocess
import sys

try:
    import yaml
except ImportError:   # Python ships no YAML reader, and macOS's own python3 has none
    yaml = None

# The frontmatter fields Claude Code acts on or accepts, from the table at
# https://code.claude.com/docs/en/skills ("Frontmatter reference"), read on 2026-12-30. Every
# sentence quoted from Claude Code's documentation in this file is from that page on that day.
# It says of any other field: "Claude Code ignores a field it doesn't recognize without
# reporting an error", so a misspelt field is silent, and this list is what makes it loud.
# Re-read the table when a field is refused here that the page lists.
FIELDS = {"name", "description", "when_to_use", "argument-hint", "arguments", "disable-model-invocation",
          "user-invocable", "allowed-tools", "disallowed-tools", "model", "effort", "context", "agent",
          "background", "hooks", "paths", "shell", "metadata", "license", "compatibility"}
# The same page: "the combined `description` and `when_to_use` text is truncated at 1,536
# characters in the skill listing".
LISTING_LIMIT = 1536
# A value of these is a sentence, where ` #` is more likely part of the text than the start of a
# comment. In any other field (a switch, a name, a list of tools) what follows ` #` is a comment.
SENTENCES = {"description", "when_to_use", "argument-hint"}
NOTHING = {"", "~", "null", "Null", "NULL"}   # what YAML reads as no value
# The two fields the skill listing shows. Each has to be text. UNVERIFIED: what Claude Code does with one
# that YAML reads as a map, a list, a number, or true or false. This check refuses it whatever the answer is.
TEXT = ("description", "when_to_use")
SHAPES = {dict: "a map", list: "a list", bool: "true or false", int: "a number", float: "a number"}
# What YAML reads as true or false, and as a whole or decimal number, when it is the whole of a plain value. This
# script's own reader knows these and not the rest of what YAML reads as no text (a date, 0x1F, 1e3, .inf).
SWITCHES = {form for word in ("yes", "no", "true", "false", "on", "off") for form in (word, word.capitalize(), word.upper())}
# A whole number that opens with 0 is one only where the rest is octal: PyYAML 6.0.3 reads `010` as 8 and `08` as text.
NUMBER = re.compile(r"[-+]?(?:0[0-7_]+|0|[1-9][0-9_]*|[0-9][0-9_]*\.[0-9_]*)$")
# What may follow a backslash between double quotes: the keys of ESCAPE_REPLACEMENTS and ESCAPE_CODES in PyYAML's
# yaml/scanner.py, as PyYAML 6.0.3 has them. The test compares the two where PyYAML is installed.
ESCAPES = set('0abt\tnvfre "\\/N_LPxuU')
BLOCK = re.compile(r"[|>](?:[+-]?[1-9]?|[1-9][+-])(?:[ \t]+#.*)?$")   # what opens a block of text: `>`, `|-`, `>2`, `> # a comment`
# How a plain value cannot open: YAML keeps these for itself, or reads them as the start of something else.
RESERVED = re.compile(r"[`@%&*!|>,\]}]|[-?:](\s|$)")
FALSE = {"false", "no", "off", "0"}   # the page: booleans "accept `yes`, `no`, `on`, `off`, `1`, and `0` in any letter case"
NAME = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
FIELD = re.compile(r"""^(?:([A-Za-z_][A-Za-z0-9_-]*)|"([^"\\]+)"|'([^']+)')[ \t]*:(?:[ \t]+(.*))?$""")
DASHES = ("\u2014", "\u2013")
TOKENS_TEST = "tests/skill-bodies/test-no-positional-tokens.sh"
TABLE = re.compile(r"\|\s*Skill\s*\|\s*Command\s*\|")   # the header row of the README's skills table
UNDER_HEADER = re.compile(r"\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)+\|?\s*$")   # the row of dashes under a table's header row
FENCE = re.compile(r"^[ \t]*(`{3,}|~{3,})(.*)$")   # a line that may open or close a fenced block of a Markdown file
# A line that may open one: the fence may stand after the markers of a list item too, which a closing fence has none of.
OPENS = re.compile(r"^[ \t]*(?:(?:[-*+]|[0-9]{1,9}[.)])[ \t]+)*(`{3,}|~{3,})(.*)$")
# What opens a block of text after a key or a dash of a nested map, or alone on the line after a key: the bar, with
# a tag or an anchor before it (`!!str |`, `&n |`).
BAR = r"(?:[!&][^ \t]*[ \t]+)*[|>][-+0-9]*[ \t]*"


class Failed(Exception):
    """The question could not be answered."""


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError as err:
        raise Failed(f"cannot read {path}: {err.strerror}")


def run(*argv):
    """Runs argv, and gives what it wrote as text. The bytes are decoded as they are: Python's text mode would turn
    a carriage return into a line end, and git writes a line that holds one as one line."""
    try:
        done = subprocess.run(argv, capture_output=True)
    except OSError as err:
        raise Failed(f"cannot run {argv[0]}: {err.strerror}")
    done.stdout, done.stderr = done.stdout.decode("utf-8", "replace"), done.stderr.decode("utf-8", "replace")
    return done


def listing(folder):
    try:
        return sorted(os.listdir(folder))
    except OSError as err:
        raise Failed(f"cannot read {folder}: {err.strerror}")


def status(path):
    """os.stat of path, or None where nothing is there, which is also the answer for a link that
    leads nowhere. What the file system would not say (a folder on the way that may not be
    searched, a loop of links) is no `not there`: it ends the check."""
    try:
        return os.stat(path)
    except (FileNotFoundError, NotADirectoryError):
        return None
    except OSError as err:
        raise Failed(f"cannot read {path}: {err.strerror}")


def is_file(path):
    found = status(path)
    return found is not None and stat.S_ISREG(found.st_mode)


def is_folder(path):
    found = status(path)
    return found is not None and stat.S_ISDIR(found.st_mode)


def git(repo, *args):
    # Names as they are, and not in quotes with escapes. And no refresh of the index, which `git diff`
    # writes when a tracked file's time changed and its content did not: this check changes nothing.
    done = run("git", "-C", repo, "-c", "core.quotePath=false", "-c", "diff.autoRefreshIndex=false", *args)
    if done.returncode:
        raise Failed(f"git {args[0]} failed in {repo}: {' '.join(done.stderr.split())}")
    return done.stdout


def names(text, word):
    """Whether text holds word as a whole name, and not as a part of a longer one: `check.sh`
    is not named by `pre-check.sh`, nor `/acme:wrap` by `/acme:wrap-up`."""
    return re.search(r"(?<![\w-])" + re.escape(word) + r"(?![\w-])", text) is not None


def closing(value):
    """Where the quote that opens value is closed, or -1. Inside double quotes a backslash
    escapes the next character; inside single quotes two of them are one."""
    quote, at = value[0], 1
    while at < len(value):
        if quote == '"' and value[at] == "\\":
            at += 2
            continue
        if value[at] == quote:
            if quote == "'" and value[at + 1:at + 2] == "'":
                at += 2
                continue
            return at
        at += 1
    return -1


def flow_end(value):
    """Where the list or map that opens value is closed, or -1."""
    depth, at = 0, 0
    while at < len(value):
        char = value[at]
        if char in "\"'":
            end = closing(value[at:])
            if end < 0:
                return -1
            at += end
        elif char in "[{":
            depth += 1
        elif char in "]}":
            depth -= 1
            if depth == 0:
                return at
        at += 1
    return -1


def stray_tab(written):
    """Whether a line after a field's own holds a tab that this reader can place outside quotes. written is the
    value on the field's own line and then the lines after it, as they are written. A tab counts where it is not
    in the line's indentation and not in a comment, on a line that holds no quote character and does not begin
    inside a quoted value which a line before it opened: the lines after a field may be a map or a list, whose
    quotes this reader pairs no further than that. The lines below one that opens a block of text are not judged,
    since a tab there is text: `note: |`, the same with a tag or an anchor before the bar (`note: !!str |`,
    `note: &n |`), and a bar alone on the line under its key, indented further than the key."""
    quote, under = "", -1
    for at, line in enumerate(written):
        began, char_at, end = quote, 0, len(line)
        while char_at < len(line):
            char = line[char_at]
            if quote == '"' and char == "\\":
                char_at += 1   # the character after a backslash is no closing quote
            elif quote and char == quote:
                if quote == "'" and line[char_at + 1:char_at + 2] == "'":
                    char_at += 1   # a single quote written twice is one quote of the text
                else:
                    quote = ""
            elif not quote and char == "#" and (char_at == 0 or line[char_at - 1] in " \t"):
                end = char_at   # a comment, whose quotes open nothing and whose tabs are text
                break
            elif not quote and char in "\"'" and (char_at == 0 or line[char_at - 1] in " \t[{,:"):
                quote = char
            char_at += 1
        told = line[:end].lstrip(" \t")
        indent = len(line) - len(line.lstrip(" \t"))
        if at and not began:
            if "\t" in told and not re.search("[\"']", line):
                return True
            if re.search(r"[:-][ \t]+" + BAR + "$", told) or (-1 < under < indent and re.fullmatch(BAR, told)):
                return False
        # under is the indentation of the last line that is a key with nothing after it, or -1: the field's own line
        # where it holds no value, which is a key at no indentation, and a later `name:`. A blank line and a comment
        # between such a key and its bar change nothing.
        if not at:
            under = -1 if told.strip(" \t") else 0
        elif told.strip(" \t"):
            under = indent if not began and not quote and told.rstrip(" \t").endswith(":") else -1
    return False


def frontmatter(text):
    """(fields, problems) of a SKILL.md. fields maps each top-level field to its value as one
    line of text. The reading is a small one of its own, since Python ships no YAML reader:
    a field starts a line, and indented lines after it continue its value, as do the items of
    a list written at the field's own indentation. It finds two kinds of problem: what YAML
    does not read (`syntax`), and what YAML reads but a skill should not hold (`rules`: a field
    given twice, a sentence cut short at ` #`). Where PyYAML is installed it decides the first
    kind: a block it parses has no problem of that kind, whatever this reader made of it, and
    the values are the ones it read. So what this reader lets through that YAML refuses, and
    what it refuses that YAML reads, are each a difference between a machine with PyYAML and
    one without, and a bug here. The sentences behind the two first messages, from
    https://code.claude.com/docs/en/skills as read on 2026-12-30:
    "Claude Code reads the frontmatter only when the opening `---` is the file's first line.
    Otherwise it treats the whole file, `---` markers included, as skill content. If the YAML
    between the markers doesn't parse, the skill still loads with no fields set"."""
    lines = text.split("\n")
    if lines[0] != "---":
        return {}, ["the file does not open with `---`, so Claude Code reads no frontmatter and takes the whole file as the body"]
    try:
        end = lines.index("---", 1)
    except ValueError:
        return {}, ["the frontmatter has no closing `---`"]
    fields, written, syntax, rules, shapes, key = {}, {}, [], [], {}, None
    unread = "and a frontmatter that does not parse loads with no fields set"
    # A rule of this repository's: the readers of YAML differ on a tab, so what follows from one is not stated as
    # known. Seen on 2026-12-30 with PyYAML 6.0.3: `yaml.safe_load` refuses `description:<tab>text` and a tab inside
    # a plain value, and `yaml.CSafeLoader`, which is libyaml, reads both. Seen on 2027-01-01 with the same: on a
    # line after the field's own, `safe_load` refuses a tab wherever it stands outside quotes, a block of text, and
    # a comment, and libyaml reads one in most of those places, and not in a line's indentation nor after the dash
    # of a list item. So `tabbed` is said of a value on the field's own line, and `tabbed_later` of the rest.
    tabbed = "PyYAML's `safe_load` does not read a tab there, and libyaml does. UNVERIFIED: whether Claude Code does"
    tabbed_later = ("PyYAML's `safe_load` does not read a tab there, and libyaml reads one in some such places."
                    " UNVERIFIED: whether Claude Code does")
    for number, line in enumerate(lines[1:end], 2):
        found = FIELD.match(line)
        if found:
            key = found.group(1) or found.group(2) or found.group(3)
            if key in fields:
                rules.append(f"line {number}: the field `{key}` is given twice")
            value = found.group(4) or ""
            fields[key] = [value.rstrip(" ")]   # YAML reads a value without the spaces that end its line
            written[key] = [value]
            if "\t" in line[:len(line) - len(value)]:
                syntax.append(f"line {number}: a tab stands before the value of `{key}`. {tabbed}. Use a space")
            continue
        first = fields[key][0] if key else ""
        if key and not BLOCK.match(first) and line.strip().startswith("#"):
            continue   # a comment among a value's lines
        if key and (not line.strip() or line[0] in " \t"):
            fields[key].append(line.strip())
            written[key].append(line)
        elif key and (not first or first.startswith("#")) and (line == "-" or line.startswith(("- ", "-\t"))):
            fields[key].append(line.strip())   # YAML lets a list's items stand at the indentation of the field that holds them
            written[key].append(line)
        elif line.strip() and not line.startswith("#"):
            syntax.append(f"line {number} of the frontmatter is neither a field nor the continuation of one")
    for key, parts in fields.items():
        if BLOCK.match(parts[0]):
            fields[key] = " ".join(part for part in parts[1:] if part)
            continue
        value = " ".join(part for part in parts if part)
        inline = bool(parts[0]) and not parts[0].startswith("#")   # the value starts on the field's own line
        later = stray_tab(written[key])
        if value[:1] in ("\"", "'"):
            end_quote = closing(value)
            rest = value[end_quote + 1:].strip() if end_quote > 0 else ""
            if end_quote < 0:
                syntax.append(f"the value of `{key}` opens with a quote that is never closed, {unread}")
            elif rest.startswith(":") and not inline:
                shapes[key] = "a map"   # a map on the lines after the field, whose first key is in quotes: `"owner": someone`
            elif rest and not rest.startswith("#"):
                syntax.append(f"the value of `{key}` goes on after the quote that closes it (`{value[:end_quote + 1][-20:]}`): YAML does"
                              f" not read that, {unread}. A quote inside the"
                              f" value is written \\\" between double quotes and '' between single ones")
            else:
                unknown = sorted(set(re.findall(r"\\(.)", value[1:end_quote])) - ESCAPES) if value[0] == '"' else []
                if unknown:
                    syntax.append(f"the value of `{key}` holds `\\{unknown[0]}` between double quotes, which is no escape YAML knows,"
                                  f" {unread}. Write a backslash twice there, or use single quotes")
                value = value[1:end_quote].replace("''", "'") if value[0] == "'" else re.sub(r"\\(.)", r"\1", value[1:end_quote])
        elif value[:1] in ("[", "{"):
            shapes[key] = "a list" if value[0] == "[" else "a map"
            closed = flow_end(value)
            rest = value[closed + 1:].strip() if closed >= 0 else ""
            if closed < 0:
                syntax.append(f"the value of `{key}` opens a list or a map with `{value[0]}` that is never closed")
            elif rest and not rest.startswith("#"):
                syntax.append(f"the value of `{key}` opens a list or a map with `{value[0]}` and goes on after it closes: YAML does not"
                              f" read that, {unread}. Put the value in quotes")
        else:
            if value.startswith("#") or " #" in value:
                if key in SENTENCES and not value.startswith("#"):
                    rules.append(f"the value of `{key}` holds ` #` outside quotes: YAML takes the rest of the line for a comment, so"
                                 f" the value ends at `{value[:value.index(' #')][-30:]}`. Put the value in quotes")
                else:
                    value = "" if value.startswith("#") else value[:value.index(" #")].rstrip()
            if inline and re.search(r":(\s|$)", value):
                syntax.append(f"the value of `{key}` holds a colon followed by a space, or ends in one, outside quotes: YAML does not"
                              f" read that as text, {unread}. Put the value in quotes")
            if inline and RESERVED.match(value):
                syntax.append(f"the value of `{key}` opens with `{value.split()[0][:12]}`, which YAML does not read as the start of"
                              f" text, {unread}. Put the value in quotes")
            # A value that starts on the field's own line and is no list and no map is plain text to its end, so a
            # tab anywhere in it is outside quotes. Of any other value only `later` is known: see stray_tab.
            if inline and "\t" in value:
                syntax.append(f"the value of `{key}` holds a tab outside quotes. {tabbed}. Use a space, or put the value in quotes")
                later = False
            # A value that starts on a line after the field's own is a list where its lines open with `- `, and a map
            # where one holds a colon and a space.
            if not inline and (value == "-" or value.startswith("- ")):
                shapes[key] = "a list"
            elif not inline and re.search(r":(\s|$)", value):
                shapes[key] = "a map"
            elif value in SWITCHES:
                shapes[key] = "true or false"
            elif NUMBER.match(value):
                shapes[key] = "a number"
            if value in NOTHING:
                value = ""
        if later:
            syntax.append(f"the value of `{key}` holds a tab outside quotes, on a line after the field's own. {tabbed_later}."
                          f" Use a space, or put the value in quotes")
        fields[key] = value
    if not fields and not syntax:
        syntax.append("the frontmatter is not a list of fields: it holds none")
    shaped = "the value of `{}` is {} to YAML, and not text: write a sentence there, in quotes where YAML would read it as something else"
    if yaml is None:
        return fields, syntax + rules + [shaped.format(key, shapes[key]) for key in TEXT if key in shapes]
    try:
        parsed = yaml.safe_load("\n".join(lines[1:end]))
    except (yaml.YAMLError, ValueError) as err:   # ValueError: a value shaped like a date that is none, such as 2026-13-45
        said = f"the frontmatter does not parse as YAML ({' '.join(str(err).split())[:160]}), {unread}"
        # A tab that this script's own reader did not place (one in a line's indentation, or on a later line that
        # holds a quote) is still a tab: what follows from it is no more known here than in the places above.
        if "'\\t'" in str(getattr(err, "problem", "")):
            mark = getattr(err, "problem_mark", None)
            where = f"line {mark.line + 2} of the frontmatter" if mark else "the frontmatter"
            said = f"{where} holds a tab outside quotes. {tabbed_later}. Use spaces"
        return fields, (syntax or [said]) + rules
    if syntax and not isinstance(parsed, dict):
        return fields, syntax + rules   # YAML that is one value or a list, and no list of fields
    rules += [shaped.format(key, SHAPES.get(type(parsed[key]), f"a value of the kind `{type(parsed[key]).__name__}`"))
              for key in TEXT if parsed.get(key) is not None and not isinstance(parsed[key], str)]
    return {str(key): "" if value is None else " ".join(str(value).split()) for key, value in parsed.items()}, rules


def kind(name, text):
    """"python" or "shell" for a script this can parse, "other" for one it cannot, "" for a
    file that is no script."""
    first = text.split("\n", 1)[0]
    named = first.startswith("#!")   # the first line says what runs the file
    if name.endswith(".py") or (named and "python" in first):
        return "python"
    # `bash -n` is what parses a shell script here, and it does not read the syntax zsh and ksh add to sh.
    if re.search(r"\b(ba|da)?sh\b", first) if named else name.endswith(".sh"):
        return "shell"
    return "other" if named else ""


def says_verdict(name, text):
    """Whether a script holds `VERDICT:` where it can print it: on a line that is no comment and,
    in a Python file that parses, in a string or in bytes, and in no docstring."""
    if kind(name, text) == "python":
        try:
            tree = ast.parse(text)
        except (SyntaxError, ValueError):
            tree = None   # check_scripts says that it does not parse
        if tree is not None:
            holders = (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)
            docs = {id(node.body[0].value) for node in ast.walk(tree) if isinstance(node, holders) and ast.get_docstring(node, clean=False) is not None}
            return any(isinstance(node, ast.Constant) and id(node) not in docs
                       and (isinstance(node.value, str) and "VERDICT:" in node.value or isinstance(node.value, bytes) and b"VERDICT:" in node.value)
                       for node in ast.walk(tree))
    return any("VERDICT:" in one and not one.lstrip().startswith("#") for one in text.split("\n"))


def header(path, text):
    """The part of a script that is written for whoever runs it: a Python file's docstring,
    and the comment lines that open a shell script."""
    if kind(path, text) == "python":
        try:
            return ast.get_docstring(ast.parse(text)) or ""
        except (SyntaxError, ValueError):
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


def usage_part(head):
    """A header from its `Usage:` line on, as lines. [] when it has none."""
    lines = head.split("\n")
    for at, line in enumerate(lines):
        if re.match(r"\s*Usage:", line):
            return [more.rstrip() for more in lines[at:]]
    return []


def ways(head, name):
    """The lines of a header's usage that each start a way to run the script: the `Usage:` line,
    and every line after it that opens with the script's name, alone or after a path or an
    interpreter. A script with several subcommands has one such line for each."""
    part = usage_part(head)
    opens = re.compile(r"\s*(?:(?:python3|bash|sh|/bin/bash)\s+)?(?:[^\s|]*/)?" + re.escape(name) + r"(?![\w-])")
    return [line.strip() for at, line in enumerate(part) if at == 0 or opens.match(line)]


class Skill:
    def __init__(self, repo, folder, plugin):
        self.repo, self.folder, self.plugin = repo, folder, plugin   # plugin: the plugin's name, or "" for a project skill
        self.name = os.path.basename(folder)
        self.where = os.path.relpath(folder, repo)
        self.text = read(os.path.join(folder, "SKILL.md"))
        self.fields, self.problems = frontmatter(self.text)
        # Paths from the skill's folder, whatever folder of it they are in. linked: a link to a folder, which
        # os.walk does not go into. hidden: what is named with a dot, which is not read.
        self.files, self.dangling, self.linked, self.hidden = [], [], [], []
        def stop(err):
            raise Failed(f"cannot read {err.filename}: {err.strerror}")
        for top, folders, files in os.walk(folder, onerror=stop):
            inside = {name: os.path.relpath(os.path.join(top, name), folder) for name in folders + files}
            # An empty file named with a dot (a `.gitkeep`) holds no script, so there is nothing to say of it.
            self.hidden += [inside[name] for name in sorted(folders + files)
                            if name.startswith(".") and not (name in files and os.path.isfile(os.path.join(top, name)) and not os.path.getsize(os.path.join(top, name)))]
            self.linked += [inside[name] for name in sorted(folders) if not name.startswith(".") and os.path.islink(os.path.join(top, name))]
            folders[:] = sorted(name for name in folders if not name.startswith(".") and name != "__pycache__")
            for name in sorted(files):
                path = os.path.join(top, name)
                if name.startswith(".") or inside[name] == "SKILL.md":
                    continue
                found = status(path)
                if found is None and os.path.islink(path):
                    self.dangling.append(inside[name])
                elif found is not None and stat.S_ISREG(found.st_mode):
                    self.files.append(inside[name])
        self.kinds = {name: kind(name, read(os.path.join(folder, name))) for name in self.files}
        self.scripts = [name for name in self.files if self.kinds[name]]
        # What is left that may be a script all the same: nothing in the file says what would run it.
        others = [name for name in self.files if not self.kinds[name]]
        self.runnable = [name for name in others if os.access(os.path.join(folder, name), os.X_OK)]
        self.unnamed = [name for name in others if name not in self.runnable and "." not in os.path.basename(name)]

    @property
    def typed(self):
        """Whether a person can type it as a command."""
        return self.fields.get("user-invocable", "true").lower() not in FALSE

    @property
    def command(self):
        return f"/{self.plugin}:{self.name}" if self.plugin else f"/{self.name}"


def skills_of(repo):
    """(the plugin's name, the skills, and a (where, what) pair for each thing beside them that is
    no skill and should be one: a folder with no SKILL.md, a link that leads nowhere)"""
    try:
        plugin = json.loads(read(os.path.join(repo, ".claude-plugin", "plugin.json"))).get("name")
    except (ValueError, AttributeError) as err:
        raise Failed(f"cannot read the plugin's name from .claude-plugin/plugin.json: {err}")
    if not isinstance(plugin, str) or not plugin:
        raise Failed("cannot read the plugin's name from .claude-plugin/plugin.json: it has no `name` that is text")
    found, without = [], []
    for root, owner in (("skills", plugin), (os.path.join(".claude", "skills"), "")):
        top = os.path.join(repo, root)
        if os.path.islink(top) and status(top) is None:
            raise Failed(f"cannot read {top}: it is a link that leads nowhere")
        if is_folder(top):
            for name in listing(top):
                folder = os.path.join(top, name)
                if name.startswith("."):
                    continue
                if os.path.islink(folder) and status(folder) is None:
                    without.append((os.path.relpath(folder, repo), "is a link that leads nowhere"))
                if not is_folder(folder):
                    continue
                path = os.path.join(folder, "SKILL.md")
                # By the folder's own listing: a file system that ignores case would answer for `skill.md` too.
                if "SKILL.md" not in listing(folder) or is_folder(path):
                    # https://code.claude.com/docs/en/skills, read on 2026-12-30: "Every skill needs a `SKILL.md` file".
                    without.append((os.path.relpath(folder, repo), "holds no SKILL.md, spelt so, and Claude Code loads no skill from a folder without one"))
                elif not is_file(path):
                    raise Failed(f"cannot read {path}: it is a link that leads nowhere")
                else:
                    found.append(Skill(repo, folder, owner))
    if not found:
        raise Failed(f"no skill found under {repo}: is it this repository?")
    return plugin, found, without


def check_frontmatter(skill):
    out = list(skill.problems)
    fields = skill.fields
    # What Claude Code does with such a field is quoted above FIELDS, with the page and the day it was read.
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
    out = [f"{name} is a link that leads nowhere" for name in skill.dangling]
    out += [f"{name} is a link to a folder, and this check reads no file through such a link: put the folder itself in the skill"
            for name in skill.linked]
    out += [f"{name} is executable, and neither ends in .sh or .py nor opens with `#!`, so nothing says what runs it: take the"
            f" executable bit off, or give it a first line that says" for name in skill.runnable]
    tests = os.path.join(skill.repo, "tests", skill.name)
    test_lines = [line for name in (sorted(os.listdir(tests)) if os.path.isdir(tests) else [])
                  if name.startswith("test-") and name.endswith(".sh")
                  for line in read(os.path.join(tests, name)).split("\n") if not line.lstrip().startswith("#")]
    for name in skill.scripts:
        path = os.path.join(skill.folder, name)
        text, own = read(path), os.path.basename(name)
        if not os.access(path, os.X_OK):
            out.append(f"{name} is not executable")
        if skill.kinds[name] == "python":
            try:
                ast.parse(text)
            except SyntaxError as err:
                out.append(f"{name} does not parse: line {err.lineno}: {err.msg}")
                continue
            except ValueError as err:   # a NUL byte, under a Python that does not call that a SyntaxError
                out.append(f"{name} does not parse: {err}")
                continue
        elif skill.kinds[name] == "shell":
            done = run("bash", "-n", path)
            if done.returncode:
                out.append(f"{name} does not parse: {' '.join(done.stderr.split())[:200]}")
                continue
        head = header(name, text)
        if not usage_part(head):
            out.append(f"{name} has no `Usage:` line in its header (the comment that opens it, or its docstring)")
        elif not names("\n".join(usage_part(head)), own):
            out.append(f"{name} has a `Usage:` part in its header that does not name {own}, so it says how to run something else")
        lines = head.split("\n")
        if not any(re.search(r"\bexit", line, re.I) and re.search(r"\d", " ".join(lines[at:at + 3])) for at, line in enumerate(lines)):
            out.append(f"{name} does not say in its header what its exit codes mean (no line holds the word exit with a number on it"
                       f" or on the two lines after it)")
        if not names(skill.text, own):
            out.append(f"{name} is not named in SKILL.md, so no session is told to run it")
        if not any(names(line, own) for line in test_lines):
            out.append(f"{name} has no test: no tests/{skill.name}/test-*.sh names it on a line that is no comment")
    return out


def fenced(text):
    """(number, line, opened) for each line of a Markdown text: opened is 0 for a line in no fenced block, and for a
    line of one, its fences among them, the number of the line that opened it. A block opens on a line that
    starts with three or more backticks or tildes, at any indentation, since a block inside a list item is
    indented by the item's own (so a line indented four spaces at the top level, which Markdown takes for code of
    another kind, opens one here too), and after the markers of a list item, where the item opens with the block
    (`- ```text`). A line with a backtick after its run of backticks is no opener: it is code
    within a line. The block closes on a line that holds only a run of the same character, at least as long, and
    one that is never closed runs to the end of the text here, one that a list item holds too. A fence behind the
    `>` of a block quote is not read."""
    fence, opened = "", 0
    for number, line in enumerate(text.split("\n"), 1):
        found = (FENCE if fence else OPENS).match(line)
        if fence:
            yield number, line, opened
            if found and found.group(1).startswith(fence) and not found.group(2).strip():
                fence = ""
        elif found and not (found.group(1)[0] == "`" and "`" in found.group(2)):
            fence, opened = found.group(1), number
            yield number, line, opened
        else:
            yield number, line, 0


def prose_lines(text):
    """(number, line) for each line of a Markdown text that is in no fenced block, as fenced reads them."""
    return [(number, line) for number, line, opened in fenced(text) if not opened]


def outside_code(line):
    """A line of Markdown without the code in it: what stands between a run of backticks and the next run of the
    same length is code, and a run that has no such partner on the line is text and hides nothing."""
    runs = [(found.start(), found.end()) for found in re.finditer("`+", line)]
    out, at, first = [], 0, 0
    while first < len(runs):
        start, end = runs[first]
        partner = next((later for later in range(first + 1, len(runs)) if runs[later][1] - runs[later][0] == end - start), None)
        if partner is None:
            first += 1
            continue
        out.append(line[at:start])
        at, first = runs[partner][1], partner + 1
    return " ".join(out + [line[at:]])


def skills_table(readme):
    """The name in the bold first cell of each row of the README's skills table, or None where the README has no such
    table. The table is the first one whose header row opens `| Skill | Command |`: a table of another kind may name
    a skill in a bold first cell, and a row for a skill in such a table is no row of this one. A header row has a
    row of dashes under it and is in no fenced block: those words in an example, or at the start of a sentence, are
    no table."""
    lines = readme.split("\n")
    shown = {number for number, _ in prose_lines(readme)}
    for at, line in enumerate(lines):
        if at + 1 in shown and TABLE.match(line) and UNDER_HEADER.match("".join(lines[at + 1:at + 2])):
            rows = []
            for row in lines[at + 2:]:   # from under the row of dashes, which Markdown lets open with no bar
                if not row.startswith("|"):
                    break
                found = re.match(r"\| \*\*([^*|]+)\*\* \|", row)
                if found:
                    rows.append(found.group(1))
            return rows
    return None


def check_readme(skill, everyone, readme, table):
    out = []
    if not skill.plugin:
        if not names(readme, f".claude/skills/{skill.name}"):
            out.append(f"README.md does not mention .claude/skills/{skill.name}")
        return out
    lines = readme.split("\n")
    # With no skills table at all, check_strays says so once, and not once for each skill.
    if table is not None and skill.name not in table:
        out.append(f"README.md has no row for it in the skills table (a line that starts `| **{skill.name}** |`, in the table"
                   f" whose header row opens `| Skill | Command |`)")
    tree = [line for line in lines if re.search(rf"[├└]── {re.escape(skill.name)}/", line)]
    if not tree:
        out.append(f"README.md does not show {skill.name}/ in its layout tree")
    elif len(tree) < 2 and os.path.isdir(os.path.join(skill.repo, "tests", skill.name)):
        out.append(f"README.md shows {skill.name}/ once in its layout tree, and it has a folder under skills/ and one under tests/")
    for name in skill.files + skill.dangling:
        if not any(re.search(rf"[├└]── {re.escape(os.path.basename(name))}(\s|$)", line) for line in lines):
            out.append(f"README.md does not show {name} in its layout tree")
    links = [re.match(r'ln -s "\$PWD/skills/skills/([^"]*)"\s+(\S+)', line) for line in lines]
    mine = [found for found in links if found and found.group(1) == skill.name]
    if any(links) and not mine:
        out.append("README.md has no `ln -s` line for it among the symlink install's")
    for found in mine:
        if os.path.basename(found.group(2)) != skill.name:
            # A rule of this repository's own, and no statement of how Claude Code names a command.
            out.append(f"README.md links it to {found.group(2)}: this repository's install links each skill under its own name")
    if skill.typed:
        if not any(re.match(rf"#+ `{re.escape(skill.command)}`", line) for line in lines):
            out.append(f"README.md has no section headed `{skill.command}`")
        typed = [other for other in everyone if other.plugin and other.typed]
        for form, one, spell in (("as a plugin command", "`/" + re.escape(skill.plugin) + r":[\w-]+`", lambda s: f"`{s.command}`"),
                                 ("by its bare name", r"`/[\w-]+`", lambda s: f"`/{s.name}`")):
            # A list is commands with only commas, `and`, or `or` between them, three or more of which are skills
            # here: a sentence that names three skills with other words between them says something else.
            listed = re.compile(one + r"(?:(?:,\s*(?:(?:and|or)\s+)?|\s+(?:and|or)\s+)" + one + "){2,}")
            for number, line in enumerate(lines, 1):
                for found in listed.finditer("" if line.startswith("|") else line):
                    items = re.findall(one, found.group(0))
                    if sum(spell(other) in items for other in typed) >= 3 and spell(skill) not in items:
                        out.append(f"README.md line {number} lists the skills {form} and leaves it out")
    return out


def check_strays(plugin, skills, readme, table):
    """What is left in the README when a skill's folder is removed: a place that names a plugin skill which is not
    there. And a README that has no skills table, where the plugin has a skill to put in one."""
    there, known = {skill.name for skill in skills if skill.plugin}, {skill.name for skill in skills}
    places = (("a section headed `/" + plugin + ":{}`", "#+ `/" + re.escape(plugin) + r":([\w-]+)"),
              ("an `ln -s` line for `{}`", r'ln -s "\$PWD/skills/skills/([^"/]+)"'))
    out = []
    for line in readme.split("\n"):
        for what, pattern in places:
            found = re.match(pattern, line)
            if found and found.group(1) not in there:
                out.append(("README.md", f"has {what.format(found.group(1))}, and skills/{found.group(1)} holds no skill"))
    if table is None:
        if there:
            # For the message only: the first header row that a fenced block holds, and the line that opened the block.
            lines = readme.split("\n")
            hidden = next(((number, opened) for number, line, opened in fenced(readme) if opened and TABLE.match(line)
                           and UNDER_HEADER.match("".join(lines[number:number + 1]))), None)
            where = f". Line {hidden[0]} holds such a header row inside the fenced block that opens on line {hidden[1]}" if hidden else ""
            out.append(("README.md", "has no skills table: no line opens `| Skill | Command |` with a row of dashes under it,"
                                     " outside a fenced block. That is the header row under which each plugin skill has its row"
                                     + where))
        return out
    # A row for a project skill is no stray. A bold first cell in a table of another kind is not read at all.
    return out + [("README.md", f"has a row for `{name}` in its skills table, and skills/{name} holds no skill") for name in table if name not in known]


def check_manifests(repo, plugin_name, skills):
    out = []
    try:
        plugin = json.loads(read(os.path.join(repo, ".claude-plugin", "plugin.json")))
        market = json.loads(read(os.path.join(repo, ".claude-plugin", "marketplace.json")))
        listed = market["plugins"][0]["description"]
        versions = plugin["version"], market["metadata"]["version"]
        described = plugin["description"]
        if not all(isinstance(value, str) for value in (listed, described, *versions)):
            raise TypeError("a description or a version is not text")
    except (ValueError, KeyError, IndexError, TypeError) as err:
        return [(".claude-plugin", f"a manifest could not be read: {type(err).__name__}: {err}")]
    if versions[0] != versions[1]:
        out.append((".claude-plugin", f"plugin.json is at version {versions[0]} and marketplace.json at {versions[1]}: they must be equal"))
    there = {skill.name for skill in skills if skill.plugin}
    for file, text in (("plugin.json", described), ("marketplace.json", listed)):
        for skill in skills:
            if skill.plugin and skill.typed and not names(text, skill.command):
                out.append((skill.where, f"the description in .claude-plugin/{file} does not name {skill.command}"))
        for name in sorted(set(re.findall("/" + re.escape(plugin_name) + r":([\w-]+)", text)) - there):
            out.append((".claude-plugin", f"the description in {file} names /{plugin_name}:{name}, and skills/{name} holds no skill"))
    return out


def unverified(text):
    """The number of each line that holds the word UNVERIFIED outside code, once for each time it does. In code,
    which is a fenced block or a stretch between backticks as prose_lines and outside_code read them, a text names
    the word (an instruction to write it, a template of a report). Part of a longer word is not the word. One or
    two underscores on each side of it are emphasis as Markdown writes it, and no part of a word."""
    on = []
    for number, line in prose_lines(text):
        on += [number] * len(re.findall(r"(?<!\w)_{0,2}UNVERIFIED_{0,2}(?!\w)", outside_code(line)))
    return on


def check_tokens(repo, skills):
    """Positional tokens, by the test that already looks for them: one pattern, in one place."""
    test = os.path.join(repo, TOKENS_TEST)
    files = [os.path.join(skill.folder, name) for skill in skills for name in ["SKILL.md", *skill.files] if name.endswith(".md")]
    if not os.path.isfile(test):
        return [(TOKENS_TEST, "is missing, so skill bodies were not searched for positional tokens")]
    done = run("bash", test, *files)
    if done.returncode == 0:
        # Its last line says how many files it read. What it wrote to stderr is not asked about: a shell may write
        # there as it starts (a locale the machine does not have, a startup file), and the test exits 2 by itself
        # where its grep did not read every file. It runs that grep with LC_ALL=C and without the caller's
        # GREP_OPTIONS: with either left as it was, a BSD grep found nothing in a file that holds a token, and the
        # test said `ok` (see the test's own comment for what was seen).
        if done.stdout.strip().split("\n")[-1] != f"ok: no positional tokens in {len(files)} skill bodies":
            raise Failed(f"{TOKENS_TEST} exited 0 without saying that it read {len(files)} file(s):"
                         f" {' '.join((done.stdout + done.stderr).split())[:200]}")
        return []
    if done.returncode != 1:
        raise Failed(f"{TOKENS_TEST} could not tell (exit {done.returncode}): {' '.join((done.stdout + done.stderr).split())[:200]}")
    hits = [line for line in done.stdout.split("\n") if re.match(r".+:\d+:", line)]
    # https://code.claude.com/docs/en/skills, read on 2026-12-30: `$N` is "Shorthand for `$ARGUMENTS[N]`", and "To
    # include a literal `$` before a digit, `ARGUMENTS`, or a declared argument name [...] escape it with a backslash".
    # The page says this of "the skill content". It does not say whether a file the skill reads gets the same.
    said = {True: "holds a positional token, which Claude Code replaces with an argument of the call: escape it with a backslash",
            False: "holds a positional token. Claude Code replaces one in a SKILL.md with an argument of the call. UNVERIFIED:"
                   " whether it does so in a file a skill reads. This repository escapes it there too, with a backslash"}
    return [(os.path.relpath(hit.split(":", 1)[0], repo), f"line {hit.split(':', 2)[1]} {said[hit.split(':', 1)[0].endswith('/SKILL.md')]}")
            for hit in hits] or \
           [(TOKENS_TEST, f"failed without naming a line: {' '.join((done.stdout + done.stderr).split())[:200]}")]


def check_home(repo):
    home = os.path.expanduser("~").rstrip("/")
    if not home:   # a home folder of `/` is in every path
        return []
    out = []
    for name in git(repo, "ls-files", "-z").split("\0"):
        path = os.path.join(repo, name)
        if name and not os.path.islink(path) and is_file(path):
            for number, line in enumerate(read(path).split("\n"), 1):
                if re.search(re.escape(home) + r"(?![\w.-])", line):
                    out.append((name, f"line {number} holds the home folder of whoever is running this check, and the repository is public"))
                    break
    return out


def check_changes(repo, ref):
    """(fails, notes, every file changed since the checkout left ref or not tracked yet)"""
    fails, notes = [], []
    base = git(repo, "merge-base", ref, "HEAD").strip()
    # A file git does not track yet is as new as one it does: the check is run before the first commit too.
    new = [name for name in git(repo, "ls-files", "-z", "--others", "--exclude-standard").split("\0") if name]
    # With -z the output is a status and a name by turns, and a name is written as it is, whatever characters it holds.
    added = git(repo, "diff", "--name-status", "-z", "--diff-filter=A", "--no-renames", base, "--", "skills", ".claude/skills").split("\0")[1::2]
    for name in added + [name for name in new if name.startswith(("skills/", ".claude/skills/"))]:
        # What is named with a dot below the first folder is not read as part of a skill, so nothing is asked of it here either.
        if not name or not os.path.isfile(os.path.join(repo, name)) or any(part.startswith(".") for part in name.split("/")[1:]):
            continue
        text = read(os.path.join(repo, name))
        if kind(name, text) and not says_verdict(name, text):
            fails.append((name, "is a new script that prints no `VERDICT:` line: a caller that has lost the exit code has nothing to read"))
    counts, name = {}, ""
    for name in new:
        if os.path.isfile(os.path.join(repo, name)) and not os.path.islink(os.path.join(repo, name)):
            count = sum(1 for one in read(os.path.join(repo, name)).split("\n") if any(dash in one for dash in DASHES))
            if count:
                counts[name] = count
    name, left = "", 0
    # The prefixes are named, since diff.mnemonicPrefix and diff.noPrefix change what the `+++` line holds. A name
    # with a quote, a backslash, or a control character is written there as "b/..." whatever core.quotePath says, and
    # its note names it as git wrote it, in quotes. The lines of a hunk are counted off by the numbers in its `@@`
    # line, so that an added line which itself opens with `++ ` is not taken for the `+++` line of a new file.
    for line in git(repo, "diff", "--no-color", "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "-U0", base, "--").split("\n"):
        hunk = re.match(r"@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@", line) if not left else None
        if hunk:
            left = int(hunk.group(1) or 1) + int(hunk.group(2) or 1)
        elif left and not line.startswith("\\"):   # `\ No newline at end of file` is no line of the hunk
            left -= 1
            if line.startswith("+") and name and any(dash in line for dash in DASHES):
                counts[name] = counts.get(name, 0) + 1
        elif line.startswith("+++ "):
            name = line[6:] if line.startswith("+++ b/") else '"' + line[7:] if line.startswith('+++ "b/') else ""
    for name, count in sorted(counts.items()):
        notes.append((name, f"{count} line(s) added since {ref} hold an em or en dash"))
    return fails, notes, set(new) | set(git(repo, "diff", "--name-only", "--no-renames", "-z", base, "--").split("\0"))


def cmd_check(args):
    ref = None
    if args[:1] == ["--base"]:
        if len(args) < 2 or not args[1] or args[1].startswith("-"):   # git would take such a REF for an option of its own
            raise Failed("usage")
        ref, args = args[1], args[2:]
    if len(args) > 1 or (args and args[0].startswith("-")):
        raise Failed("usage")
    repo = os.path.abspath(args[0]) if args else os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
    plugin, skills, without = skills_of(repo)
    readme = read(os.path.join(repo, "README.md"))
    table = skills_table(readme)
    fails, notes, more_fails, more_notes, touched = list(without), [], [], [], None
    if ref is not None:
        more_fails, more_notes, touched = check_changes(repo, ref)
    if yaml is None:
        notes.append(("check-skills.py", "PyYAML is not installed for this python3, so each frontmatter was read by this script's own"
                                         " reader alone, which knows the YAML these files use and not all of YAML"))
    for skill in skills:
        for what in check_frontmatter(skill) + check_scripts(skill) + check_readme(skill, skills, readme, table):
            fails.append((skill.where, what))
        # Said, since neither `bash -n` nor Python's parser was asked about such a script.
        for name in skill.scripts:
            if skill.kinds[name] == "other":
                notes.append((skill.where, f"{name} opens with a `#!` line that names neither Python nor sh, bash, or dash, so it"
                                           f" was not parsed: the other script checks were run on it"))
        for name in skill.unnamed:
            notes.append((skill.where, f"{name} has no ending and no `#!` line, so it was not read as a script: if it is one, none"
                                       f" of the script checks were run on it"))
        for name in skill.hidden:
            notes.append((skill.where, f"{name} is named with a dot, so it was not read: if it is a script, or holds one, none of"
                                       f" the script checks were run on it"))
        # With a base, only where the file changed: the same note on every push is one nobody reads.
        marked = unverified(skill.text)
        if marked and (touched is None or f"{skill.where}/SKILL.md" in touched):
            on = ", ".join(str(number) for number in sorted(set(marked)))
            notes.append((skill.where, f"SKILL.md holds the word UNVERIFIED {len(marked)} time(s), on line(s) {on}:"
                                       f" each is either an instruction to write that word or a claim a session will act on that has"
                                       f" no source yet (counted as a word of its own, where Markdown shows it as text: not in a"
                                       f" fenced block, and not between a run of backticks and the next run of the same length)"))
    fails += check_strays(plugin, skills, readme, table) + check_manifests(repo, plugin, skills) + check_home(repo) + check_tokens(repo, skills)
    fails, notes = fails + more_fails, notes + more_notes
    for mark, found in (("FAIL", fails), ("note", notes)):
        for where, what in found:
            print(f"{mark}\t{where}\t{what}")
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
    skills = skills_of(repo)[1]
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
            print(f"  {name}:")
            if purpose(head):
                print(f"      does: {purpose(head)}")
            for line in ways(head, os.path.basename(name)) or ["(no Usage: line)"]:
                print(f"      {line}")
            # The words a verdict opens with, as far as they are written out: one built from a variable is not found.
            verdicts = sorted({" ".join(found.split()) for found in re.findall(r"VERDICT: ?([A-Za-z](?:[A-Za-z -]*[A-Za-z])?)", text)})
            print(f"      verdicts: {'; '.join(verdicts) if verdicts else 'none found in its text'}")
    print(f"VERDICT: {len(skills)} skill(s), {sum(len(skill.scripts) for skill in skills)} script(s)")
    return 0


def last(line):
    """Prints the last line, also where stdout cannot take every character of it."""
    try:
        print(line)
    except UnicodeEncodeError:
        print(line.encode("ascii", "backslashreplace").decode("ascii"))


def main(argv):
    commands = {"check": cmd_check, "inventory": cmd_inventory}
    try:
        if len(argv) < 2 or argv[1] not in commands:
            raise Failed("usage")
        return commands[argv[1]](argv[2:])
    except Failed as err:
        if str(err) == "usage":
            print(__doc__.split("\n\n", 1)[1].rstrip(), file=sys.stderr)
        last(f"VERDICT: error ({err})")
        return 3
    except Exception as err:   # a traceback exits 1, which a caller reads as a broken convention
        last(f"VERDICT: error ({' '.join(f'{type(err).__name__}: {err}'.split())})")
        return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv))
