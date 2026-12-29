#!/usr/bin/env python3
"""probe-processes-names.py: does `close-check.py processes` find a live process in a folder with an odd name?

Usage: tests/wrap-up/probe-processes-names.py [--script PATH] [--quick] [--only N] [--list] OUTDIR

It makes OUTDIR, which must not exist, and in it a folder for each name in NAMES (control
characters, carets, backslashes, U+001C, the delete character, letters outside ASCII, and
mixtures), each with one folder inside it. It starts a `sleep` in every one of them, asks
`processes` for each named folder, with and without a slash at its end, and compares the
processes listed with the ones that are there. It asks under /usr/bin/python3 and under the
Python running it, in the C locale and in en_US.UTF-8; --quick asks only under the Python
running it and in the C locale. Last, it asks `processes` for `/`. --only N takes the first
N names. --list prints the names and makes nothing.

  MISSED      a process in the folder, or in the folder inside it, was not listed: a
              `clean` over a live process.
  UNEXPECTED  a process in another of the folders was listed, and the usage text of
              `processes` does not state the pair. The pairs it states are counted and not
              printed: two names that lsof prints alike, and a folder named exactly as lsof
              prints another whose printed name holds a caret before a backslash.

Exit 0 when nothing was missed and nothing was unexpected, 1 when something was, and 3 when
it could not run. It stops the processes it started, each by its pid, also when HUP, INT, or
TERM stops it. Their pids are in OUTDIR/PIDS, and each ends by itself after fifteen minutes.
It removes nothing: OUTDIR stays to be read. It was written for a system where `processes`
asks lsof, which is one with no /proc, and it was not run on Linux. All fifty names took
268 seconds on 2026-12-29, on a 10-core Mac at a load average of 34.

Run it after changing `as_lsof`, `lsof_name`, `is_under`, or `under` in close-check.py, and
after an update of the operating system or of lsof.
"""
import importlib.util
import os
import signal
import subprocess
import sys

sys.dont_write_bytecode = True   # close-check.py is imported for `as_lsof`: no cache file is left beside it
HERE = os.path.dirname(os.path.abspath(__file__))
STOPS = (signal.SIGHUP, signal.SIGINT, signal.SIGTERM)
FS = "\x1c"   # lsof prints it as a caret and a backslash
NAMES = ["k" + tail for tail in (
    FS, FS + "t", "^\t", FS + "n", "^\n", FS + "\\", "^\\", "^\\\\", "^\\t", "^\\x41", FS + "x41", "^A", "\x01", "A",
    FS + "x7f", "^\x7f", FS + "xc3xa9", "^\u00e9", FS + "xc3\\xa9", "\\x41", "\\x7f", "\\x7e", "\\x80", "\x7f",
    "\\xc3\\xa9", "\u00e9", "^^\\", "^" + FS, FS + FS, FS + "\t", FS + "\\t", "^\\\t", "^\b", "^\f", "^\r", FS + "b",
    FS + "f", FS + "r", FS + "x00", "^\\x00", "\\x00", "^@", "^?", "\u2028", FS + "\u2028", "^\u2028", "\\", "\\\\",
    "\t", "^")]


class CouldNot(Exception):
    """The probe could not run."""


def stopped(signum, _frame):
    raise SystemExit(128 + signum)


def listed(python, script, folder, locale):
    """The pids `processes` lists for folder."""
    done = subprocess.run([python, script, "processes", folder], capture_output=True,
                          env={**os.environ, "LC_ALL": locale, "PYTHONDONTWRITEBYTECODE": "1"})
    if done.returncode not in (0, 1):
        raise CouldNot(f"processes exited {done.returncode} for {ascii(folder)}: {done.stdout[-200:]!r} {done.stderr[-200:]!r}")
    return {int(line.split(b"\t")[0]) for line in done.stdout.split(b"\n") if line[:1].isdigit()}


def stated(cc, asked, holds):
    """Whether the usage text of `processes` states that a process in the folder holds is also
    listed for the folder asked."""
    printed = cc.as_lsof(holds)
    return printed == cc.as_lsof(asked) or ("^\\" in printed and printed == asked)


def main(argv):
    script = os.path.normpath(os.path.join(HERE, "..", "..", "skills", "wrap-up", "close-check.py"))
    quick, only, listing, rest = False, len(NAMES), False, []
    args = argv[1:]
    while args:
        arg = args.pop(0)
        if arg == "--script" and args:
            script = args.pop(0)
        elif arg == "--only" and args and args[0].isdigit():
            only = int(args.pop(0))
        elif arg == "--quick":
            quick = True
        elif arg == "--list":
            listing = True
        elif arg.startswith("-"):
            rest = [None, None]
        else:
            rest.append(arg)
    names = NAMES[:only]
    if listing and not rest:
        for name in names:
            print(ascii(name))
        return 0
    if len(rest) != 1 or not names:
        sys.stderr.write(__doc__.split("\n\n")[1] + "\n")
        return 3
    try:
        spec = importlib.util.spec_from_file_location("close_check", script)
        cc = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cc)
    except (OSError, AttributeError, SyntaxError) as e:
        raise CouldNot(f"cannot load {script}: {e}")
    try:
        os.makedirs(rest[0])   # refuses a folder that is there: nothing of anyone else's is written into
    except OSError as e:
        raise CouldNot(f"cannot make {rest[0]}: {e.strerror}")
    out = os.path.realpath(rest[0])
    started, inside = [], {}
    for sig in STOPS:
        signal.signal(sig, stopped)
    try:
        with open(os.path.join(out, "PIDS"), "w") as pids:
            for number, name in enumerate(names):
                folder = os.path.join(out, name)
                for where in (folder, os.path.join(folder, f"in{number}")):
                    os.mkdir(where)
                    process = subprocess.Popen(["/bin/sleep", "900"], cwd=where)
                    started.append(process)
                    pids.write(f"{process.pid}\n")
                    pids.flush()
                    inside.setdefault(name, set()).add(process.pid)
        ours = {process.pid for process in started}
        owner = {pid: name for name, pids in inside.items() for pid in pids}
        pythons = [sys.executable] if quick else sorted({p for p in ("/usr/bin/python3", sys.executable) if os.path.exists(p)})
        wrong = 0
        for python in pythons:
            for locale in (("C",) if quick else ("C", "en_US.UTF-8")):
                missed = unexpected = known = 0
                for name in names:
                    for tail in ("", "/"):
                        got = listed(python, script, os.path.join(out, name) + tail, locale) & ours
                        for pid in sorted(inside[name] - got):
                            missed += 1
                            print(f"MISSED\t{python}\t{locale}\tasked for {ascii(name + tail)}: pid {pid} is in it and was not listed")
                        for holds in sorted({owner[pid] for pid in got - inside[name]}):
                            if stated(cc, os.path.join(out, name), os.path.join(out, holds)):
                                known += 1
                            else:
                                unexpected += 1
                                print(f"UNEXPECTED\t{python}\t{locale}\tasked for {ascii(name + tail)}: a process in {ascii(holds)} was listed")
                print(f"{python}\t{locale}\t{missed} missed, {unexpected} unexpected, {known} listed as the usage text states")
                wrong += missed + unexpected
        below = len(ours - listed(sys.executable, script, "/", "C"))
        print(f"asked for /: {below} of {len(ours)} missed")
        wrong += below
        print(f"VERDICT: {'clean' if not wrong else f'{wrong} wrong'}")
        return 1 if wrong else 0
    except OSError as e:
        raise CouldNot(f"{e.strerror}: {ascii(e.filename)}")
    finally:
        for sig in STOPS:
            signal.signal(sig, signal.SIG_IGN)   # a second signal must not end this halfway
        for process in started:
            process.kill()
        for process in started:
            process.wait()


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except CouldNot as e:
        print(f"VERDICT: error ({e})")
        sys.exit(3)
