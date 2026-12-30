#!/usr/bin/env python3
"""probe-names-stated.py: does probe-processes-names.py call a listing stated exactly where the usage text of `processes` states it?

Usage: tests/wrap-up/probe-names-stated.py [--script PATH] [--probe PATH]

It starts no process, asks no lsof, and writes nothing. The names probe starts processes in
fifty oddly named folders, and counts a process that `processes` lists for another folder
than its own as stated or as unexpected, by its function `stated`. This asks that function
about every ordered pair of the fifty names, under four kinds of OUTDIR: an ordinary one,
and one with U+001C, with a caret and a backslash, and with an accented letter in its path.

For each pair it works out, with close-check.py's own `is_under`, `lsof_name`, and
`as_lsof`, whether `processes` asked for the first folder would list a process in the
second. `as_lsof` stands for what lsof prints, which the full run of the names probe
compares with lsof itself. For each such listing it compares what `stated` says with the
usage text, written out a second time here: the listing is stated when lsof prints the two
folders alike, or when the path lsof prints for the process holds a caret before a
backslash and the folder asked for is named exactly as that path is printed.

  UNSTATED  `processes` would list the process, and the usage text does not state it. The
            names probe, run in full, shows the same as an unexpected listing.
  EXCUSED   the names probe calls a listing stated that the usage text does not state: it
            would count a listing of the wrong folder as expected.
  FLAGGED   the names probe calls a listing unexpected that the usage text states: it
            would fail on a script that does what its usage text says.

Exit 0 when there is none of the three, 1 when there is one, and 3 when it could not run.
It took under a second on 2026-12-30.

One place where the names probe's rule is wider than the usage text shows only on a script
that lists more than it should. The names probe tells the second kind of stated listing by
the folder's own name, since lsof prints the path before it as the filesystem holds it,
which is not always as OUTDIR was given. Under an OUTDIR whose own path lsof prints
another way (the last three kinds here), `processes` makes no such listing, and the names
probe would excuse one: 27 pairs, on a script that lists every process for every folder.

Run it after changing `stated` or the names in probe-processes-names.py, or `is_under`,
`lsof_name`, or `as_lsof` in close-check.py. A change to `as_lsof` that prints two names
alike is not seen here, since both sides are worked out with it: the full run of the names
probe sees that one.
"""
import importlib.machinery
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
OUTDIRS = (("an ordinary OUTDIR", "/private/tmp/x/out"),
           ("an OUTDIR with U+001C in its path", "/private/tmp/x\x1cy/out"),
           ("an OUTDIR with a caret and a backslash in its path", "/private/tmp/x^\\y/out"),
           ("an OUTDIR with an accented letter in its path", "/private/tmp/x\u00e9y/out"))


class CouldNot(Exception):
    """The probe could not run."""


def load(path, name):
    if not os.path.isfile(path):
        raise CouldNot(f"no file at {path}")
    sys.dont_write_bytecode = True
    try:
        spec = importlib.util.spec_from_file_location(name, path, loader=importlib.machinery.SourceFileLoader(name, path))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
    except Exception as e:   # a file that is no Python, or one that fails as it is loaded
        raise CouldNot(f"cannot load {path}: {type(e).__name__}")
    return module


def main(argv):
    script = os.path.join(HERE, "..", "..", "skills", "wrap-up", "close-check.py")
    probe, args = os.path.join(HERE, "probe-processes-names.py"), argv[1:]
    while args:
        arg = args.pop(0)
        if arg == "--script" and args:
            script = args.pop(0)
        elif arg == "--probe" and args:
            probe = args.pop(0)
        else:
            sys.stderr.write(__doc__.split("\n\n")[1] + "\n")
            return 3
    names, check = load(probe, "names_probe"), load(script, "close_check")
    for needed, module, path in (("NAMES", names, probe), ("stated", names, probe), ("is_under", check, script),
                                 ("lsof_name", check, script), ("as_lsof", check, script)):
        if not hasattr(module, needed):
            raise CouldNot(f"{path} has no `{needed}`")
    wrong = 0
    for label, out in OUTDIRS:
        shown = {name: check.as_lsof(os.path.join(out, name)) for name in names.NAMES}
        listed = by_usage = 0
        for asked in names.NAMES:
            for holds in names.NAMES:
                printed = shown[holds]
                if asked == holds or not check.is_under(check.lsof_name(printed), printed, [os.path.join(out, asked)]):
                    continue
                listed += 1
                usage = printed == shown[asked] or ("^\\" in printed and printed == os.path.join(out, asked))
                says = bool(names.stated(shown, asked, holds))
                by_usage += usage
                for kind, found in (("UNSTATED", not usage), ("EXCUSED", says and not usage), ("FLAGGED", usage and not says)):
                    if found:
                        wrong += 1
                        print(f"{kind}\t{label}\tasked for {asked!a}, and the process is in {holds!a}")
        print(f"{label}: {listed} listings of a process in another folder, {by_usage} of them stated by the usage text")
    print(f"VERDICT: {'clean' if not wrong else f'{wrong} wrong'}")
    return 1 if wrong else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except CouldNot as e:
        print(f"VERDICT: error ({e})")
        sys.exit(3)
