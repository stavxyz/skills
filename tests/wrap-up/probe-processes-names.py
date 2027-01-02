#!/usr/bin/env python3
"""probe-processes-names.py: does `close-check.py processes` find a live process in a folder with an odd name?

Usage: tests/wrap-up/probe-processes-names.py [--script PATH] [--quick] [--only N] OUTDIR
       tests/wrap-up/probe-processes-names.py --list [--only N]

It makes OUTDIR, which must not exist, and in it a folder for each name in NAMES (control
characters, carets, backslashes, U+001C, the delete character, letters outside ASCII, and
mixtures), each with one folder inside it. It starts a `sleep` in every one of them, asks
`processes` for each named folder, with and without a slash at its end, and compares the
processes listed with the ones that are there. It asks under /usr/bin/python3 and under the
Python running it, in the C locale and in en_US.UTF-8, and prints a `not asked` line for one
of those that the system does not have; --quick asks only under the Python running it and in
the C locale. Last, it asks `processes` for `/`. --only N takes the first N names. --list
prints the names and makes nothing, also when an OUTDIR is given.

  MISSED      a process in the folder, or in the folder inside it, was not listed: a
              `clean` over a live process.
  UNEXPECTED  a process in another of the folders was listed, and the usage text of
              `processes` does not state the pair. The pairs it states are counted and not
              printed: two names that lsof prints alike, and a folder named exactly as lsof
              prints another whose printed name holds a caret before a backslash. What lsof
              prints is asked of lsof, for the processes started here, and not of
              close-check.py: a change there cannot turn a listing into a stated one.

Exit 0 when nothing was missed and nothing was unexpected, 1 when something was, and 3 when
it could not run. It stops the processes it started, each by its pid, also when HUP, INT, or
TERM stops it; a signal the caller has ignored, as HUP is under `nohup`, stays ignored. Their
pids are in OUTDIR/PIDS, and each ends by itself after fifteen minutes. A run that outlasts
one of them says so and exits 3: a process that has ended would read as missed. It removes
nothing: OUTDIR stays to be read. It was written for a system where `processes` asks lsof,
which is one with no /proc, and it was not run on Linux. All fifty names took 162 seconds
on 2026-12-29, on a 10-core Mac at a load average of 26.

Run it after changing `as_lsof`, `lsof_name`, `is_under`, or `under` in close-check.py, and
after an update of the operating system or of lsof.
"""
import locale
import os
import signal
import subprocess
import sys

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


STARTED = []    # every process the probe has started
STARTING = []   # holds a mark while a process is being started, and from when the probe begins to stop them all
WAITING = []    # the signals that arrived meanwhile


def stopped(signum, _frame):
    """Ends the probe as an exit, with every process it started stopped first: the exit alone
    would leave them running where it is raised just as the probe is about to stop them on
    its way out. While a process is being started the signal waits: an exit raised between
    the start of a process and the note of its pid would leave that process running, on no
    list. It waits too once the probe has begun to stop its processes, and is then not acted
    on: the probe is at its end."""
    if STARTING:
        WAITING.append(signum)
    else:
        for process in STARTED:
            process.kill()
        raise SystemExit(128 + signum)


def handle_stops():
    """Has HUP, INT, and TERM end the probe as an exit. One the caller has ignored stays ignored."""
    for sig in STOPS:
        if signal.getsignal(sig) is not signal.SIG_IGN:
            signal.signal(sig, stopped)


def start(where, started, pids):
    """Starts a `sleep` in the folder where, and has it on the list started and its pid in the
    open file pids before a signal that arrived meanwhile ends the probe. Returns the process."""
    STARTING.append(where)
    try:
        process = subprocess.Popen(["/bin/sleep", "900"], cwd=where)
        STARTED.append(process)
        started.append(process)
        pids.write(f"{process.pid}\n")
        pids.flush()
    finally:
        STARTING.clear()
    if WAITING:
        raise SystemExit(128 + WAITING[0])
    return process


def stop(started):
    """Stops every process on the list, each by its pid. From its first statement a signal
    only waits, and the probe ends with the exit it had."""
    STARTING.append(None)
    for sig in STOPS:
        signal.signal(sig, signal.SIG_IGN)   # a second signal must not end this halfway
    for process in started:
        process.kill()
    for process in started:
        process.wait()


def listed(python, script, folder, lang):
    """The pids `processes` lists for folder."""
    done = subprocess.run([python, script, "processes", folder], capture_output=True,
                          env={**os.environ, "LC_ALL": lang, "PYTHONDONTWRITEBYTECODE": "1"})
    if done.returncode not in (0, 1):
        raise CouldNot(f"processes exited {done.returncode} for {ascii(folder)}: {done.stdout[-200:]!r} {done.stderr[-200:]!r}")
    return {int(line.split(b"\t")[0]) for line in done.stdout.split(b"\n") if line[:1].isdigit()}


def takes(name):
    """Whether the system has the locale. Where it has not, a process asked in it runs in the
    C locale, and a pass in it would be the C pass a second time."""
    held = locale.setlocale(locale.LC_CTYPE)
    try:
        locale.setlocale(locale.LC_CTYPE, name)
    except locale.Error:
        return False
    finally:
        locale.setlocale(locale.LC_CTYPE, held)
    return True


def lsof_prints(pids):
    """{pid: what lsof prints, in the C locale, for the working directory of the process}."""
    try:
        done = subprocess.run(["lsof", "-a", "-d", "cwd", "-Fpn", "-p", ",".join(map(str, pids))], capture_output=True,
                              env={**os.environ, "LC_ALL": "C"})
    except FileNotFoundError:
        raise CouldNot("lsof is not installed, and the probe is for a system where `processes` asks it")
    shown, pid = {}, None
    for line in done.stdout.decode("ascii", "replace").split("\n"):
        if line[:1] == "p" and line[1:].isdigit():
            pid = int(line[1:])
        elif line[:1] == "n" and pid is not None:
            shown[pid] = line[1:]
    if set(shown) != set(pids):
        raise CouldNot(f"lsof printed a working directory for {len(set(shown) & set(pids))} of the {len(pids)} processes asked for: {done.stderr[-200:]!r}")
    return shown


def same_folder(one, other):
    """Whether two paths name one folder. The filesystem is asked only where they differ as
    text, and a path that names nothing is no folder."""
    if one == other:
        return True
    try:
        return os.path.samefile(one, other)
    except OSError:
        return False


def stated(shown, asked, holds, out):
    """Whether the usage text of `processes` states that a process in the folder named holds
    is also listed for the folder named asked. shown is what lsof itself printed for each of
    the named folders, and out is OUTDIR. Judged by close-check.py's own `as_lsof`, a change
    there that spells two names alike would have its extra listings counted as stated. The
    second pair is told by the folder's own name, where the path lsof prints before that name
    is OUTDIR: lsof prints that path as the filesystem holds it, which is not always as OUTDIR
    was given, so the filesystem is asked whether the two are one folder. Under an OUTDIR
    whose own path lsof prints another way, the path before the name is OUTDIR only where
    someone has made a link to it under that printed name: with none, no listing is stated
    by a folder's name there (probe-names-stated.py asks, under paths that can hold none)."""
    before, name = os.path.split(shown[holds])
    return shown[holds] == shown[asked] or ("^\\" in shown[holds] and name == asked and same_folder(before, out))


def running(process):
    """Raises when a process the probe started has ended. It is in no folder then, and would
    read as missed."""
    if process.poll() is not None:
        raise CouldNot(f"pid {process.pid}, which the probe started, has ended, as each does after fifteen minutes: "
                       "start the probe again, and with --only or --quick if it cannot finish in that time")


def main(argv):
    script = os.path.normpath(os.path.join(HERE, "..", "..", "skills", "wrap-up", "close-check.py"))
    quick, only, listing, unknown, rest = False, len(NAMES), False, False, []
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
            unknown = True
        else:
            rest.append(arg)
    names = NAMES[:only]
    if unknown or not names or (len(rest) != 1 and not listing):
        sys.stderr.write(__doc__.split("\n\n")[1] + "\n")
        return 3
    if listing:   # before anything is made, whatever else was given
        for name in names:
            print(ascii(name))
        return 0
    if not os.path.isfile(script):
        raise CouldNot(f"no script at {script}")
    try:
        os.makedirs(rest[0])   # refuses a folder that is there: nothing of anyone else's is written into
    except OSError as e:
        raise CouldNot(f"cannot make {rest[0]}: {e.strerror}")
    out = os.path.realpath(rest[0])
    started, inside, direct = [], {}, {}
    handle_stops()
    try:
        with open(os.path.join(out, "PIDS"), "w") as pids:
            for number, name in enumerate(names):
                folder = os.path.join(out, name)
                for where in (folder, os.path.join(folder, f"in{number}")):
                    os.mkdir(where)
                    process = start(where, started, pids)
                    inside.setdefault(name, set()).add(process.pid)
                    direct.setdefault(name, process.pid)   # the first of the two is in the named folder itself
        by_pid = {process.pid: process for process in started}
        ours = set(by_pid)
        owner = {pid: name for name, pids in inside.items() for pid in pids}
        printed = lsof_prints(list(direct.values()))
        shown = {name: printed[pid] for name, pid in direct.items()}
        pythons, langs = [sys.executable], ["C"]
        if not quick:
            if os.path.exists("/usr/bin/python3"):
                pythons = sorted({"/usr/bin/python3", sys.executable})
            else:
                print("not asked\t/usr/bin/python3\tthere is none")
            if takes("en_US.UTF-8"):
                langs.append("en_US.UTF-8")
            else:
                print("not asked\ten_US.UTF-8\tthe system has no such locale")
        wrong = 0
        for python in pythons:
            for lang in langs:
                missed = unexpected = known = 0
                for name in names:
                    for tail in ("", "/"):
                        got = listed(python, script, os.path.join(out, name) + tail, lang) & ours
                        gone = sorted(inside[name] - got)
                        for pid in gone:
                            running(by_pid[pid])
                        for pid in gone:
                            missed += 1
                            print(f"MISSED\t{python}\t{lang}\tasked for {ascii(name + tail)}: pid {pid} is in it and was not listed")
                        for holds in sorted({owner[pid] for pid in got - inside[name]}):
                            if stated(shown, name, holds, out):
                                known += 1
                            else:
                                unexpected += 1
                                print(f"UNEXPECTED\t{python}\t{lang}\tasked for {ascii(name + tail)}: a process in {ascii(holds)} was listed")
                print(f"{python}\t{lang}\t{missed} missed, {unexpected} unexpected, {known} listed as the usage text states")
                wrong += missed + unexpected
        below = sorted(ours - listed(sys.executable, script, "/", "C"))
        for pid in below:
            running(by_pid[pid])
        print(f"asked for /: {len(below)} of {len(ours)} missed")
        wrong += len(below)
        print(f"VERDICT: {'clean' if not wrong else f'{wrong} wrong'}")
        return 1 if wrong else 0
    except OSError as e:
        raise CouldNot(f"{e.strerror}: {ascii(e.filename)}")
    finally:
        stop(started)


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except CouldNot as e:
        print(f"VERDICT: error ({e})")
        sys.exit(3)
