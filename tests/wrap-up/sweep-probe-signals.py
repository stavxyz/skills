#!/usr/bin/env python3
"""sweep-probe-signals.py: does a probe that starts processes leave one running when a signal arrives before any line of it?

Usage: tests/wrap-up/sweep-probe-signals.py [--signal NAME] [--function NAME]... OUTDIR PROBE [ARG...]

It makes OUTDIR, which must not exist, and runs PROBE with ARG and, as its last argument, a
folder in OUTDIR. The first run is under a tracer that notes each line that runs in the
functions named (without --function: `main`, `probe`, `start`, and `stop`) of PROBE and of
any file beside it that PROBE loads. Then, for each line noted, it runs PROBE again in
another folder and sends that run the signal (TERM, or the one named) just before the line
runs for the first time. After each run it reads the PIDS file that the probe keeps in its
folder, and looks for a process that is still running.

  LEFT  a process the probe started was still running when the probe had ended. The sweep
        stops it, by the pid in PIDS, and only where ps shows that pid as `/bin/sleep 900`.
  ODD   the run ended with an exit that is none of: one of the probe's own (0, 1, and 3),
        128 and the signal's number, and a death by the signal itself, which is how a probe
        ends before it has set its handler.

Exit 0 when no run left a process and none ended oddly, 1 when one did, and 3 when it could
not run, which is also when the first run did not end with 0 or 1. It removes nothing:
OUTDIR stays to be read, with each run's output beside its folder. It was written for
probe-processes-names.py and probe-processes-links.py, which keep the pids of what they
start in OUTDIR/PIDS:

  tests/wrap-up/sweep-probe-signals.py OUTDIR tests/wrap-up/probe-processes-names.py --quick --only 1
  tests/wrap-up/sweep-probe-signals.py OUTDIR tests/wrap-up/probe-processes-links.py --quick

The first took 16 seconds for 75 lines, and the second 53 seconds for 74 lines, on
2026-12-30, on a 10-core Mac at a load average of 7 to 10.

Run it after changing how either probe starts or stops its processes, or handles a signal.
"""
import os
import signal
import subprocess
import sys

# Run in the child, before the probe: argv is MODE SPOT LOG PROBE ARG... FOLDER.
TRACER = r'''
import os, runpy, signal, sys
mode, spot, log = sys.argv[1:4]
sys.argv = sys.argv[4:]
beside = os.path.dirname(os.path.realpath(sys.argv[0]))
names, sig = set(os.environ["SWEEP_FUNCTIONS"].split(",")), getattr(signal, os.environ["SWEEP_SIGNAL"])
files, seen, sent = {}, set(), []
def ours(name):
    if name not in files:
        files[name] = os.path.dirname(os.path.realpath(name)) == beside
    return files[name]
def trace(frame, event, arg):
    code = frame.f_code
    if code.co_name not in names or not ours(code.co_filename):
        return None
    if event == "line":
        here = f"{os.path.basename(code.co_filename)}:{code.co_name}:{frame.f_lineno}"
        if mode == "note":
            if here not in seen:
                seen.add(here)
                with open(log, "a") as f:
                    f.write(here + "\n")
        elif here == spot and not sent:
            sent.append(1)
            os.kill(os.getpid(), sig)
    return trace
sys.settrace(trace)
runpy.run_path(sys.argv[0], run_name="__main__")
'''


class CouldNot(Exception):
    """The sweep could not run."""


def run(mode, spot, log, probe, args, folder, env):
    with open(folder + ".out", "wb") as out:   # a file, not a pipe: a process left running would hold a pipe open
        return subprocess.run([sys.executable, "-c", TRACER, mode, spot, log, probe, *args, folder], stdout=out, stderr=subprocess.STDOUT, env=env).returncode


def left_running(folder):
    """The pids in the run's PIDS file that are still a running `/bin/sleep 900`. Each is stopped."""
    try:
        with open(os.path.join(folder, "PIDS")) as f:
            pids = [int(line) for line in f.read().split()]
    except (OSError, ValueError):
        return []
    left = []
    for pid in pids:
        shown = subprocess.run(["ps", "-o", "stat=,command=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
        state, _, command = shown.partition(" ")
        if shown and not state.startswith("Z") and command.strip() == "/bin/sleep 900":
            left.append(pid)
            try:
                os.kill(pid, signal.SIGKILL)
            except OSError:
                pass
    return left


def main(argv):
    name, functions, rest, args = "SIGTERM", [], [], argv[1:]
    while args and len(rest) < 2:
        arg = args.pop(0)
        if arg == "--signal" and args:
            name = args.pop(0).upper()
            name = name if name.startswith("SIG") else "SIG" + name
        elif arg == "--function" and args:
            functions.append(args.pop(0))
        elif arg.startswith("-"):
            rest = []
            break
        else:
            rest.append(arg)
    if len(rest) != 2 or not isinstance(getattr(signal, name, None), signal.Signals):
        sys.stderr.write(__doc__.split("\n\n")[1] + "\n")
        return 3
    outdir, probe = rest
    if not os.path.isfile(probe):
        raise CouldNot(f"no probe at {probe}")
    try:
        os.makedirs(outdir)   # refuses a folder that is there: nothing of anyone else's is written into
    except OSError as e:
        raise CouldNot(f"cannot make {outdir}: {e.strerror}")
    out, probe = os.path.realpath(outdir), os.path.realpath(probe)
    env = {**os.environ, "PYTHONDONTWRITEBYTECODE": "1", "SWEEP_SIGNAL": name, "SWEEP_FUNCTIONS": ",".join(functions or ["main", "probe", "start", "stop"])}
    log = os.path.join(out, "LINES")
    code = run("note", "-", log, probe, args, os.path.join(out, "first"), env)
    stray = left_running(os.path.join(out, "first"))
    if code not in (0, 1) or stray:
        raise CouldNot(f"the first run, with no signal, ended with exit {code} and left {len(stray)} running: see {os.path.join(out, 'first.out')}")
    try:
        with open(log) as f:
            spots = f.read().split()
    except OSError:
        spots = []
    if not spots:
        raise CouldNot("no line of the functions named ran")
    number_of = int(getattr(signal, name))
    wanted, wrong = (0, 1, 3, 128 + number_of, -number_of), 0
    for number, spot in enumerate(spots, 1):
        folder = os.path.join(out, f"run{number}")
        code = run("send", spot, log, probe, args, folder, env)
        left = left_running(folder)
        if left:
            wrong += 1
            print(f"LEFT\t{spot}\texit {code}\t{len(left)} running, and stopped by the sweep: pids {', '.join(map(str, left))}")
        elif code not in wanted:
            wrong += 1
            print(f"ODD\t{spot}\texit {code}\tsee {folder}.out")
    print(f"{len(spots)} lines, {name} before each: {wrong} left a process running or ended oddly")
    print(f"VERDICT: {'clean' if not wrong else f'{wrong} wrong'}")
    return 1 if wrong else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except CouldNot as e:
        print(f"VERDICT: error ({e})")
        sys.exit(3)
