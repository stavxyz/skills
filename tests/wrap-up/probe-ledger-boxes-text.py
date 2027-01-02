#!/usr/bin/env python3
"""probe-ledger-boxes-text.py: do `ledger` and `boxes` read every open item, whatever ends a line and however the text is stored?

Usage: tests/wrap-up/probe-ledger-boxes-text.py [--script PATH] OUTDIR

It makes OUTDIR, which must not exist, and in it files for `ledger` and pull request
descriptions for `boxes`: lines that end in each of the three ways and in mixtures, a
byte-order mark at the start of a file and of a later line, files saved as UTF-16 and UTF-32,
a stray NUL byte, every control character, and bytes that are not UTF-8. `ledger` is given
each file through a symbolic link in OUTDIR whose name holds five control characters, so that
the path it was given, the path it must print, and the file's own path are three. One file
it is given a second time, from OUTDIR, by a path through that link that is neither absolute
nor normalized, which must be printed as it was given. `boxes` reads the descriptions
through a stand-in `gh` in OUTDIR/bin, so no remote is contacted.
Each file and description is asked under /usr/bin/python3 and under the Python running the
probe, and a `not asked` line is printed where there is no /usr/bin/python3.

  WRONG  what was listed is not what the file or description holds open, which for `ledger`
         includes the number of the line it is on, as `grep -n` numbers the file, and before
         that number the path the file was given by, with a `?` for each control character
         in it; the count in the verdict is not the number of lines printed; a control
         character other than a tab was printed; the exit code is not the one the usage
         text gives; or a file that holds a NUL byte was read, or another file was refused.

Exit 0 when nothing was wrong, 1 when something was, and 3 when it could not run. It starts
no process that outlives it and removes nothing: OUTDIR stays to be read. All of it took
14 seconds on 2026-12-30, on a 10-core Mac at a load average of 91.

Run it after changing `cmd_ledger`, `unticked_boxes`, `printable`, or `plain` in
close-check.py.
"""
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MARK = "\ufeff"
ENDS = {"lf": "\n", "crlf": "\r\n", "cr": "\r"}
CONTROLS = "".join(chr(c) for c in [*range(1, 0x20), *range(0x7f, 0xa0)] if chr(c) not in "\n\r\t")
# The symbolic link to OUTDIR/led that `ledger` is given each file through. Its name holds one control character of each kind
# that a script could miss by itself: two of U+0000 to U+001F, so that one replaced alone is not all of them, a tab, which is
# kept in a line and not in a path, U+007F, and one of U+0080 to U+009F, which can start an escape sequence as the escape
# character does.
LINK = "by\x1b\x07\t\x7f\x9blink"
REFUSED = "refused"     # `ledger` must refuse the file, with exit 3
UNJUDGED = "unjudged"   # what is listed is not judged: the count, the exit code, and the control characters are


class CouldNot(Exception):
    """The probe could not run."""


def ledger_files():
    """{name: (the file's bytes, and the open lines it holds in order, each with the number `grep -n` gives its
    line: one more than the line feeds before it, since a carriage return that stands alone starts no new number)}."""
    files = {}
    for a, first in ENDS.items():
        for b, second in ENDS.items():
            files[f"ticked-then-open-{a}-{b}"] = (
                f"- [x] built{first}- [ ] shipped{second}TODO rotate{first}- [X] done later{second}plain{first}".encode(),
                [(1 + first.count("\n"), "- [ ] shipped"), (1 + first.count("\n") + second.count("\n"), "TODO rotate")])
    in_utf16 = "- [x] built\n- [ ] shipped\nTODO rotate\n"
    files.update({
        "mark-first-box": ((MARK + "- [ ] first\n- [x] second\n").encode(), [(1, "- [ ] first")]),
        "mark-first-box-cr": ((MARK + "- [ ] first\r- [x] second\r").encode(), [(1, "- [ ] first")]),
        "mark-first-ticked-marked": ((MARK + "- [x] done, was blocked\n- [ ] open\n").encode(), [(2, "- [ ] open")]),
        "mark-later-after-lf": (("- [x] a\n" + MARK + "- [ ] after a mark on a later line\n").encode(), [(2, "- [ ] after a mark on a later line")]),
        "mark-later-after-cr": (("- [x] a\r" + MARK + "- [ ] after a mark on a later line\r").encode(), [(1, "- [ ] after a mark on a later line")]),
        "mark-later-ticked-marked": (("- [ ] a\n" + MARK + "- [x] done, was blocked\n").encode(), [(1, "- [ ] a")]),
        "mark-twice-at-start": ((MARK + MARK + "- [ ] first\n").encode(), [(1, "- [ ] first")]),
        "only-mark": (MARK.encode(), []),
        "empty": (b"", []),
        "only-newline": (b"\n", []),
        "utf16-le-mark": (b"\xff\xfe" + in_utf16.encode("utf-16-le"), REFUSED),
        "utf16-be-mark": (b"\xfe\xff" + in_utf16.encode("utf-16-be"), REFUSED),
        "utf16-le-no-mark": (in_utf16.encode("utf-16-le"), REFUSED),
        "utf16-be-no-mark": (in_utf16.encode("utf-16-be"), REFUSED),
        "utf16-le-mark-crlf": (b"\xff\xfe" + in_utf16.replace("\n", "\r\n").encode("utf-16-le"), REFUSED),
        "utf32-mark": (in_utf16.encode("utf-32"), REFUSED),
        "utf16-only-mark": (b"\xff\xfe", []),   # no NUL byte, and nothing open
        "utf8-one-nul": (b"- [ ] open\n- [x] a\x00b\n", REFUSED),
        "every-control-in-one-box": (("- [ ] a" + CONTROLS + "z\tkept\n").encode(), [(1, "- [ ] a" + "?" * len(CONTROLS) + "z\tkept")]),
        "escape-sequences": (b"- [ ] esc \x1b[2K\x1b[1Ghidden \xc2\x9b2K \x08\x08 end\n", [(1, "- [ ] esc ?[2K?[1Ghidden ?2K ?? end")]),
        "bytes-not-utf8": (b"- [ ] raw \x9b2K \x85 end\n", UNJUDGED),
        "latin1": ("- [ ] caf\u00e9 open\n".encode("latin-1"), UNJUDGED),
        "form-feed-and-vertical-tab-end-no-line": (
            b"- [x] a\x0c- [ ] after a form feed\n- [x] b\x0b- [ ] after a vertical tab\n- [ ] real\n", [(3, "- [ ] real")]),
        "u0085-and-u2028-end-no-line": ("- [x] a\u0085- [ ] after U+0085\n- [x] b\u2028- [ ] after U+2028\n- [ ] real\n".encode(), [(3, "- [ ] real")]),
        "open-then-cr-then-ticked": (b"- [ ] open\r- [x] ticked todo\r\n- [x] t\r\r\r- [ ] late\n", [(1, "- [ ] open"), (2, "- [ ] late")]),
        "lf-then-cr": (b"- [x] a\n\r- [ ] b\n\r", [(2, "- [ ] b")]),
        "no-end-after-the-last-line": (b"- [x] a\r- [ ] b", [(1, "- [ ] b")]),
        "space-around-a-line": (b"  - [ ] behind two spaces  \n\t- [ ] behind a tab\t\n", [(1, "- [ ] behind two spaces"), (2, "- [ ] behind a tab")]),
        "empty-line-before-a-box": (b"- [x] built\n\n- [ ] shipped\n", [(3, "- [ ] shipped")]),
    })
    return files


def descriptions():
    """{name: (a pull request's description, the texts of its unticked boxes in order)}."""
    bodies = {}
    for a, first in ENDS.items():
        for b, second in ENDS.items():
            bodies[f"ticked-then-open-{a}-{b}"] = (f"- [x] built{first}- [ ] shipped{second}- [X] done{first}- [ ] second{second}", ["shipped", "second"])
    bodies.update({
        "fence-cr": ("- [x] built\r- [ ] shipped\r```\r- [ ] inside a fence\r```\r- [ ] after the fence\r", ["shipped", "after the fence"]),
        "fence-mixed-ends": ("```\r\n- [ ] in\r```\n- [ ] out\r~~~\n- [ ] in2\r\n~~~\r- [ ] out2", ["out", "out2"]),
        "comment-cr": ("<!--\r- [ ] hidden\r-->\r- [ ] shown\r", ["shown"]),
        "comment-on-one-line-cr": ("<!-- note -->\r- [ ] shown\r", ["shown"]),
        "no-end-after-the-last-line": ("- [x] a\r- [ ] b", ["b"]),
        "lf-then-cr": ("- [x] a\n\r- [ ] b\n\r", ["b"]),
        "cr-cr-lf": ("- [x] a\r\r\n- [ ] b\r\r\n", ["b"]),
        "form-feed-ends-no-line": ("- [x] a\f- [ ] after a form feed\n- [ ] real\n", ["real"]),
        "vertical-tab-u0085-u2028-end-no-line": ("- [x] a\v- [ ] x\n- [x] b\u0085- [ ] y\n- [x] c\u2028- [ ] z\n- [ ] real\n", ["real"]),
        "mark-at-start": (MARK + "- [ ] first\n- [x] second\n", ["first"]),
        "mark-on-a-later-line": ("- [x] a\n" + MARK + "- [ ] after a mark on a later line\n", ["after a mark on a later line"]),
        # A fence or a comment behind a mark is one only on the first line, as GitHub reads it (probe-boxes-github.py asks it).
        "mark-then-fence-at-start": (MARK + "```\n- [ ] inside\n```\n- [ ] after\n", ["after"]),
        "mark-then-comment-at-start": (MARK + "<!--\n- [ ] hidden\n-->\n- [ ] shown\n", ["shown"]),
        "mark-then-fence-later": ("para\n\n" + MARK + "```\n- [ ] shown\n```\n- [ ] in code\n", ["shown"]),
        "mark-then-comment-later": ("para\n\n" + MARK + "<!--\n- [ ] shown\n-->\n- [ ] after it\n", ["shown", "after it"]),
        "fence-not-closed-by-a-marked-line": ("```\n- [ ] inside\n" + MARK + "```\n- [ ] still inside\n```\n- [ ] after the fence\n", ["after the fence"]),
        "two-marks-then-fence-at-start": (MARK + MARK + "```\n- [ ] shown\n```\n- [ ] in code\n", ["shown"]),
        "every-control-in-one-box": ("- [ ] a" + CONTROLS + "z\tkept\n", ["a" + "?" * len(CONTROLS) + "z\tkept"]),
        "nul": ("- [ ] a\x00b\n", ["a?b"]),
        "escape-sequences": ("- [ ] ship \x1b[2K\x1b[1Git \x9b2K\n", ["ship ?[2K?[1Git ?2K"]),
        "empty": ("", []),
        "only-cr": ("\r\r\r", []),
        "half-a-surrogate-pair": ("- [ ] a\ud800b\n", UNJUDGED),
    })
    return bodies


def ask(python, script, out, args, cwd=None):
    """One run of the script, with the stand-in gh first on PATH, in the folder cwd where one is given."""
    env = {**os.environ, "PYTHONDONTWRITEBYTECODE": "1", "GH_CANNED": os.path.join(out, "pr"),
           "PATH": os.path.join(out, "bin") + os.pathsep + os.environ.get("PATH", "")}
    return subprocess.run([python, os.path.abspath(script), *args], capture_output=True, env=env, cwd=cwd)


def faults(done, want, column, exits, named=None):
    """What is wrong with one answer, each as a few words. column is the tab-separated column
    at which a row's text starts, and exits maps a number of rows to the exit code wanted.
    named is the path `ledger` was given the file by: each row is then read as a path, a
    colon, a number, a tab, and the line, and that path must be the one given, with a `?`
    for each control character in it, as the script prints a path. The path is read up to
    the first colon, number, and tab, so one that was printed with a tab of its own in it is
    named whole."""
    lines = done.stdout.decode("utf-8", "replace").split("\n")[:-1]
    verdict, rows = (lines[-1] if lines else ""), lines[:-1]
    if want is REFUSED:
        return [] if done.returncode == 3 and "NUL byte" in verdict else [f"not refused: exit {done.returncode}, {verdict!r}"]
    found = []
    if done.returncode == 3:
        return [f"refused: {verdict!r}"]
    listed = [row.split("\t", column)[-1] for row in rows]
    if named is not None:
        firsts = [(re.match(r"(?s)(.*?):(\d+)\t", row), row) for row in rows]
        firsts = [(found.group(1), found.group(2)) if found else row.split("\t")[0].rpartition(":")[::2] for found, row in firsts]
        listed = [(int(number) if number.isdigit() else number, row[len(name) + len(number) + 2:] if row.startswith(f"{name}:{number}\t") else text)
                  for (name, number), row, text in zip(firsts, rows, listed)]
        shown = re.sub(r"[\x00-\x1f\x7f-\x9f]", "?", named)
        others = sorted({name for name, _ in firsts if name != shown})
        if others:
            found.append(f"its lines are named {others!r}, and the file is {shown!r}")
    if want is not UNJUDGED and listed != want:
        found.append(f"listed {listed!r}, and it holds {want!r}")
    number = re.search(r"\d+", verdict)
    count = int(number.group()) if number else 0 if verdict == "VERDICT: clean" else None
    if count != len(rows):
        found.append(f"the verdict is {verdict!r}, and {len(rows)} line(s) were printed")
    if done.returncode != exits(len(rows)):
        found.append(f"exit {done.returncode} with {len(rows)} line(s) printed")
    controls = sorted({hex(ord(c)) for c in "\n".join(lines) if (ord(c) < 0x20 and c not in "\t\n") or 0x7f <= ord(c) <= 0x9f})
    if controls:
        found.append(f"control characters printed: {', '.join(controls)}")
    return found


def main(argv):
    script = os.path.normpath(os.path.join(HERE, "..", "..", "skills", "wrap-up", "close-check.py"))
    rest, args = [], argv[1:]
    while args:
        arg = args.pop(0)
        if arg == "--script" and args:
            script = args.pop(0)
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
    try:
        os.makedirs(rest[0])   # refuses a folder that is there: nothing of anyone else's is written into
    except OSError as e:
        raise CouldNot(f"cannot make {rest[0]}: {e.strerror}")
    out = os.path.realpath(rest[0])
    files, bodies = ledger_files(), descriptions()
    for folder in ("bin", "led", "pr"):
        os.mkdir(os.path.join(out, folder))
    with open(os.path.join(out, "bin", "gh"), "w") as f:
        f.write('#!/bin/sh\n# A stand-in for `gh pr view N --json body,state`: it prints the answer kept for N.\ncat "$GH_CANNED/$3.json"\n')
    os.chmod(os.path.join(out, "bin", "gh"), 0o755)
    os.symlink("led", os.path.join(out, LINK))
    for name, (data, _) in files.items():
        with open(os.path.join(out, "led", name + ".md"), "wb") as f:
            f.write(data)
    for number, (body, _) in enumerate(bodies.values(), 1):
        with open(os.path.join(out, "pr", f"{number}.json"), "w") as f:
            json.dump({"state": "OPEN", "body": body}, f)
    pythons = [sys.executable]
    if os.path.exists("/usr/bin/python3"):
        pythons = sorted({"/usr/bin/python3", sys.executable})
    else:
        print("not asked\t/usr/bin/python3\tthere is none")
    wrong = 0
    for python in pythons:
        good = 0
        for name, (_, want) in files.items():
            path = os.path.join(out, LINK, name + ".md")
            found = faults(ask(python, script, out, ["ledger", path]), want, 1, lambda rows: 0, named=path)
            if found:
                print(f"WRONG\t{python}\tledger {name}\t{'; '.join(found)}")
            good += not found
        print(f"{python}\tledger\t{good} of {len(files)} files as wanted")
        wrong += len(files) - good
        good = 0
        for number, (name, (_, want)) in enumerate(bodies.items(), 1):
            found = faults(ask(python, script, out, ["boxes", "o/r", str(number)]), want, 2, lambda rows: 1 if rows else 0)
            if found:
                print(f"WRONG\t{python}\tboxes {name}\t{'; '.join(found)}")
            good += not found
        print(f"{python}\tboxes\t{good} of {len(bodies)} descriptions as wanted")
        wrong += len(bodies) - good
        # A refused file ends the command: the lines of the files before it are printed, and the file after it is not read.
        named = [os.path.join(out, "led", name + ".md") for name in ("ticked-then-open-cr-cr", "utf16-le-mark", "mark-first-box")]
        done = ask(python, script, out, ["ledger", *named])
        lines = done.stdout.decode("utf-8", "replace").split("\n")[:-1]
        if done.returncode != 3 or len(lines) != 3 or named[1] not in lines[-1] or any(named[2] in line for line in lines):
            wrong += 1
            print(f"WRONG\t{python}\tledger, three files with a refused one between\texit {done.returncode}, {lines!r}")
        # One file asked from OUTDIR by a path that is neither absolute nor normalized: its lines are named by the path as
        # it was given. A script that makes the path absolute, or normalizes it, prints the absolute paths above as they are.
        name = "empty-line-before-a-box"
        given = os.path.join(".", LINK, name + ".md")
        found = faults(ask(python, script, out, ["ledger", given], cwd=out), files[name][1], 1, lambda rows: 0, named=given)
        if found:
            wrong += 1
            print(f"WRONG\t{python}\tledger, a file asked by a relative path\t{'; '.join(found)}")
    print(f"VERDICT: {'clean' if not wrong else f'{wrong} wrong'}")
    return 1 if wrong else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except CouldNot as e:
        print(f"VERDICT: error ({e})")
        sys.exit(3)
    except OSError as e:   # a folder that cannot be written in, a full disk
        print(f"VERDICT: error ({e.strerror or e}{f': {e.filename}' if e.filename else ''})")
        sys.exit(3)
