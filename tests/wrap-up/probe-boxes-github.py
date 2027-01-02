#!/usr/bin/env python3
"""probe-boxes-github.py: does `boxes` list every box that GitHub shows as an open checkbox, where a byte-order mark stands before a box, a fence, or a comment?

Usage: tests/wrap-up/probe-boxes-github.py [--script PATH] [--rendered DIR] OUTDIR

It makes OUTDIR, which must not exist, and sends each of its texts to GitHub's Markdown API
(`POST /markdown` in gfm mode) through `gh api`, as the account gh is signed in to. The
texts are in this file and hold nothing of any repository, and nothing else is sent. What
GitHub rendered is kept in OUTDIR/rendered, with the time it was asked. The open checkboxes
are read from it, and `boxes` is asked for the same text through a stand-in `gh` in
OUTDIR/bin. With --rendered DIR nothing is contacted: the renderings an earlier run kept in
DIR are read. DIR/TEXTS holds, for each text, a hash of it as it was sent and a hash of the
rendering that came back. A rendering is refused when its text here is no longer that one,
since it would be compared with a text GitHub was never asked about, and when its file is
no longer that one, as when two renderings have changed names.
tests/wrap-up/rendered-by-github holds those of 2026-12-30.

  MISSED  GitHub shows an open checkbox that `boxes` did not list: a `clean` over a box that
          is owed.
  EXTRA   `boxes` listed a box that GitHub shows as no checkbox, and the usage text of
          `boxes` does not state it. What it states is counted and not printed: a box
          behind a byte-order mark on a line that GitHub reads as text.

Exit 0 when nothing was missed and nothing was extra, 1 when something was, and 3 when it
could not run: no gh, a gh that is not signed in, a GitHub that was not reached, a
rendering that is not there, is of another text, or is not the file that was kept, a TEXTS
file that cannot be read, or a `boxes` that prints a row of fewer than three columns. It
starts no process that outlives it and removes nothing: OUTDIR stays to be read. What the
API renders is not shown to be what the page of a pull request renders: the page was not
read. All of it took 12 seconds on 2026-12-30.

Run it after changing `unticked_boxes` in close-check.py, and again some months on: GitHub
may come to read a mark another way, and the comment on `BOM` there says what that API did
on the dates it was asked. After changing a text here, run it without --rendered and copy
OUTDIR/rendered over tests/wrap-up/rendered-by-github.
"""
import datetime
import hashlib
import html.parser
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
M = "\ufeff"
# {name: (a description, the boxes that `boxes` lists and GitHub shows as no checkbox, as the usage text states)}
TEXTS = {
    "no-mark-fence": ("```\n- [ ] in a fence\n```\n- [ ] after the fence\n", []),
    "no-mark-comment": ("<!--\n- [ ] in a comment\n-->\n- [ ] after the comment\n", []),
    "no-mark-ticked-and-open": ("- [x] done\n- [ ] owed\n", []),
    "mark-then-box-at-start": (M + "- [ ] first\n- [x] second\n", []),
    "mark-then-fence-at-start": (M + "```\n- [ ] inside\n```\n- [ ] after\n", []),
    "mark-then-comment-at-start": (M + "<!--\n- [ ] hidden\n-->\n- [ ] shown\n", []),
    "mark-then-box-later": ("- [x] a\n" + M + "- [ ] joined on\n", ["joined on"]),
    "mark-then-box-after-a-blank-line": ("para\n\n" + M + "- [ ] joined on\n", ["joined on"]),
    "two-marks-then-box-at-start": (M + M + "- [ ] behind two marks\n", ["behind two marks"]),
    "mark-then-fence-later": ("para\n\n" + M + "```\n- [ ] behind a marked fence line\n```\n- [ ] in what is then code\n", []),
    "mark-then-comment-later": ("para\n\n" + M + "<!--\n- [ ] behind a marked comment line\n-->\n- [ ] after it\n", []),
    "two-marks-then-fence-at-start": (M + M + "```\n- [ ] behind two marks and a fence line\n```\n- [ ] in what is then code\n", []),
    "fence-not-closed-by-a-marked-line": ("```\n- [ ] inside\n" + M + "```\n- [ ] still inside\n```\n- [ ] after the fence\n", []),
    "mark-then-tilde-fence-later": ("para\n\n" + M + "~~~\n- [ ] behind a marked tilde line\n~~~\n- [ ] in what is then code\n", []),
    "comment-closed-by-a-marked-line": ("<!--\n- [ ] in a comment\n" + M + "-->\n- [ ] after the comment\n", []),
    "mark-then-comment-on-one-line-later": ("para\n\n" + M + "<!-- note -->\n- [ ] after a marked comment on one line\n", []),
}


class CouldNot(Exception):
    """The probe could not run."""


class OpenBoxes(html.parser.HTMLParser):
    """The text of each checkbox that is not checked, up to the end of its line."""

    def __init__(self):
        super().__init__()
        self.found, self.taking = [], False

    def handle_starttag(self, tag, attrs):
        names = dict(attrs)
        if tag == "input" and names.get("type") == "checkbox":
            self.taking = "checked" not in names
            if self.taking:
                self.found.append("")
        elif tag in ("br", "ul", "ol", "li", "p", "pre"):
            self.taking = False

    def handle_endtag(self, tag):
        if tag in ("li", "ul", "ol", "p"):
            self.taking = False

    def handle_data(self, data):
        if self.taking:
            self.found[-1] += data


def sent(text):
    """The hash kept for a text beside its rendering: of the bytes that were sent."""
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def noted(kept):
    """{name: (the hash of the text that was sent, the hash of the rendering's file)} as the TEXTS file of the
    folder kept holds them, one `TEXT-HASH  RENDERING-HASH  NAME` to a line. None when the folder holds no TEXTS
    file."""
    try:
        with open(os.path.join(kept, "TEXTS"), "rb") as f:
            lines = f.read().decode("utf-8").split("\n")
    except FileNotFoundError:   # a TEXTS that is there and cannot be read is another fault, and reaches main with its reason
        return None
    except UnicodeDecodeError:
        raise CouldNot(f"the TEXTS file in {kept} is not UTF-8")
    return {parts[2]: (parts[0], parts[1]) for parts in (line.split("  ", 2) for line in lines) if len(parts) == 3}


def refusal(kept):
    """Why the renderings in the folder kept cannot be compared with the texts here, or None when they can be:
    each must be noted in TEXTS with the hash of the text here and the hash of the file as it is."""
    notes = noted(kept)
    if notes is None:
        return f"{kept} holds no TEXTS file, which says what text each rendering is of"
    missing = [name for name in TEXTS if name not in notes]
    if missing:
        return f"the TEXTS file in {kept} has no line for {', '.join(missing)}"
    others = [name for name, (text, _) in TEXTS.items() if notes[name][0] != sent(text)]
    if others:
        return f"{kept} holds a rendering of another text than the one here for {', '.join(others)}: ask GitHub again, without --rendered"
    moved = []
    for name in TEXTS:
        with open(os.path.join(kept, name + ".html"), "rb") as f:
            if hashlib.sha256(f.read()).hexdigest() != notes[name][1]:
                moved.append(name)
    if moved:
        return f"{kept} holds a file for {', '.join(moved)} that is not the rendering its TEXTS file notes: ask GitHub again, without --rendered"
    return None


def shown_open(rendered):
    parser = OpenBoxes()
    parser.feed(rendered)
    return [text.strip() for text in parser.found]


def render(gh, text):
    """What GitHub's Markdown API renders for text."""
    try:
        done = subprocess.run([gh, "api", "-X", "POST", "/markdown", "--input", "-"], capture_output=True, text=True, timeout=60,
                              input=json.dumps({"text": text, "mode": "gfm"}))
    except (OSError, subprocess.TimeoutExpired) as e:
        raise CouldNot(f"gh did not answer: {e}")
    if done.returncode != 0:
        raise CouldNot(f"gh api exited {done.returncode}: {(done.stderr.strip().splitlines() or ['it said nothing'])[0]}")
    return done.stdout


def listed(script, out, number):
    """The boxes `boxes` lists for the description kept under number, with the stand-in gh first on PATH."""
    env = {**os.environ, "PYTHONDONTWRITEBYTECODE": "1", "GH_CANNED": os.path.join(out, "pr"),
           "PATH": os.path.join(out, "bin") + os.pathsep + os.environ.get("PATH", "")}
    done = subprocess.run([sys.executable, script, "boxes", "o/r", str(number)], capture_output=True, text=True, env=env)
    rows = done.stdout.split("\n")[:-1]
    if done.returncode not in (0, 1) or not rows or not rows[-1].startswith("VERDICT: "):
        raise CouldNot(f"`boxes` exited {done.returncode} and gave no verdict for description {number}: {done.stderr.strip()[:200]}")
    boxes = []
    for row in rows[:-1]:
        columns = row.split("\t", 2)
        if len(columns) < 3:
            raise CouldNot(f"`boxes` printed a row of fewer than three columns for description {number}: {row[:200]!r}")
        boxes.append(columns[2])
    return boxes


def main(argv):
    script = os.path.normpath(os.path.join(HERE, "..", "..", "skills", "wrap-up", "close-check.py"))
    kept, rest, args = None, [], argv[1:]
    while args:
        arg = args.pop(0)
        if arg == "--script" and args:
            script = args.pop(0)
        elif arg == "--rendered" and args:
            kept = args.pop(0)
        elif arg.startswith("-"):
            rest = [None, None]
            break
        else:
            rest.append(arg)
    if len(rest) != 1:
        sys.stderr.write(__doc__.split("\n\n")[1] + "\n")
        return 3
    if not os.path.isfile(script):
        raise CouldNot(f"no script at {script}")
    gh = None
    if kept is None:
        gh = shutil.which("gh")
        if not gh:
            raise CouldNot("there is no gh to ask GitHub with; --rendered DIR reads what an earlier run kept")
    elif not all(os.path.isfile(os.path.join(kept, name + ".html")) for name in TEXTS):
        raise CouldNot(f"{kept} does not hold a rendering of each text")
    else:
        why = refusal(kept)
        if why:
            raise CouldNot(why)
    try:
        os.makedirs(rest[0])   # refuses a folder that is there: nothing of anyone else's is written into
    except OSError as e:
        raise CouldNot(f"cannot make {rest[0]}: {e.strerror}")
    out = os.path.realpath(rest[0])
    for folder in ("bin", "pr", "rendered"):
        os.mkdir(os.path.join(out, folder))
    with open(os.path.join(out, "bin", "gh"), "w") as f:
        f.write('#!/bin/sh\n# A stand-in for `gh pr view N --json body,state`: it prints the answer kept for N.\ncat "$GH_CANNED/$3.json"\n')
    os.chmod(os.path.join(out, "bin", "gh"), 0o755)
    missed = extra = stated = 0
    notes = []
    for number, (name, (text, states)) in enumerate(TEXTS.items(), 1):
        with open(os.path.join(out, "pr", f"{number}.json"), "w") as f:
            json.dump({"state": "OPEN", "body": text}, f)
        if kept is None:
            data = render(gh, text).encode("utf-8")
        else:
            with open(os.path.join(kept, name + ".html"), "rb") as f:
                data = f.read()
        with open(os.path.join(out, "rendered", name + ".html"), "wb") as f:
            f.write(data)
        notes.append(f"{sent(text)}  {hashlib.sha256(data).hexdigest()}  {name}\n")
        rendered = data.decode("utf-8", "replace")
        if "<" not in rendered:
            raise CouldNot(f"the rendering of {name} holds no HTML")
        shown, got = shown_open(rendered), listed(script, out, number)
        for box in shown:
            if box not in got:
                missed += 1
                print(f"MISSED\t{name}\tGitHub shows an open checkbox {box!r}, and `boxes` listed {got!r}")
        for box in got:
            if box in shown:
                continue
            if box in states:
                stated += 1
            else:
                extra += 1
                print(f"EXTRA\t{name}\t`boxes` listed {box!r}, and GitHub shows the open checkboxes {shown!r}")
    with open(os.path.join(out, "rendered", "TEXTS"), "w", encoding="utf-8") as f:
        f.write("".join(notes))
    with open(os.path.join(out, "rendered", "ASKED"), "w") as f:
        when = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ")
        f.write(f"copied from {kept}\n" if kept is not None else f"GitHub's Markdown API, POST /markdown in gfm mode, asked at {when}\n")
    print(f"{len(TEXTS)} descriptions, {'as kept in ' + kept if kept is not None else 'as GitHub renders them now'}: "
          f"{missed} missed, {extra} extra, {stated} listed as the usage text states")
    print(f"VERDICT: {'clean' if not missed + extra else f'{missed + extra} wrong'}")
    return 1 if missed + extra else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except CouldNot as e:
        print(f"VERDICT: error ({e})")
        sys.exit(3)
    except OSError as e:   # a folder that cannot be written in, a full disk
        print(f"VERDICT: error ({e.strerror or e}{f': {e.filename}' if e.filename else ''})")
        sys.exit(3)
