#!/usr/bin/env python3
"""sweep-probe-signals.py: does a probe that starts processes leave one running when a signal arrives before a line of it?

Usage: tests/wrap-up/sweep-probe-signals.py [--signal NAME] [--function NAME]... [--limit SECONDS] OUTDIR PROBE [ARG...]

It makes OUTDIR, which must not exist, and runs PROBE with ARG and, as its last argument, a
folder in OUTDIR. The first run is under a tracer that notes each line that runs in the
functions named (without --function: `main`, `probe`, `start`, and `stop`) of PROBE and of
any file beside it that PROBE loads. Then, for each line noted, it runs PROBE again in
another folder and sends that run the signal (TERM, or the one named) just before the line
runs for the first time. So it covers the lines that ran in that first run, with the ARG
given, of the functions named, and no other: a line of another function, and a branch that
the first run did not take (a refused argument, a `MISSED` line, what --quick leaves out),
has no signal sent before it. A signal that the sweep's caller ignores, as HUP is under
nohup, is set back to its default in the run first, so that what is sent arrives. After
each run it looks for a process that is still running: by the pids in the PIDS file that
the probe keeps in its folder, and by asking the system (/proc, or lsof where there is
none) for every process whose working directory is in the run's folder, since a process
that was started and not yet noted is in no file.

  LEFT    a process the probe started was still running when the probe had ended. The sweep
          stops it, by its pid, and only where ps shows that pid as `/bin/sleep 900`.
  ODD     the run ended with an exit that is none of: one of the probe's own (0, 1, and 3),
          128 and the signal's number, and a death by the signal itself, which is how a
          probe ends before it has set its handler.
  HUNG    the run had not ended after the limit (600 seconds, or the --limit given). The
          sweep stops the probe and what it left running, and goes on with the next line.
  UNSENT  the line did not run this time, so no signal was sent and the run says nothing
          about it. The count is in the last two lines.

Exit 0 when no run left a process, ended oddly, or did not end, 1 when one did, and 3 when
it could not run, which is also when the first run did not end with 0 or 1, or not within
the limit, and when no signal was sent in any run. Sent HUP, INT, or TERM itself, it sends
the probe that is running TERM, waits for it as long as the limit allows, stops what that
run left, and exits with 128 and the signal's number, without a verdict. It removes
nothing: OUTDIR stays to be read, with each run's output beside its folder. On a system
with neither /proc nor lsof it reads PIDS alone, and says so. It was written for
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

STOPS = (signal.SIGHUP, signal.SIGINT, signal.SIGTERM)
CHILD = []     # the probe that is running, while one is
STOPPED = []   # the signals that reached the sweep itself

# Run in the child, before the probe: argv is MODE SPOT LOG PROBE ARG... FOLDER. LOG is where the lines are noted,
# and in a run that sends the signal, where the line is written just before it is sent.
TRACER = r'''
import os, runpy, signal, sys
mode, spot, log = sys.argv[1:4]
sys.argv = sys.argv[4:]
beside = os.path.dirname(os.path.realpath(sys.argv[0]))
names, sig = set(os.environ["SWEEP_FUNCTIONS"].split(",")), getattr(signal, os.environ["SWEEP_SIGNAL"])
if signal.getsignal(sig) is signal.SIG_IGN:   # ignored by the sweep's caller: a probe may leave it so, and nothing sent would arrive
    signal.signal(sig, signal.SIG_DFL)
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
            with open(log, "w") as f:
                f.write(here + "\n")
            os.kill(os.getpid(), sig)
    return trace
sys.settrace(trace)
runpy.run_path(sys.argv[0], run_name="__main__")
'''


class CouldNot(Exception):
    """The sweep could not run."""


class Stopped(Exception):
    """A signal reached the sweep."""


def passed_on(signum, _frame):
    """Notes a signal that reached the sweep, and sends the probe that is running TERM, which a probe that starts
    processes answers by stopping them. The sweep goes on waiting for that probe, and ends once it has looked for
    what the run left."""
    STOPPED.append(signum)
    for child in CHILD:
        try:
            child.send_signal(signal.SIGTERM)
        except OSError:
            pass


def run(mode, spot, log, probe, args, folder, env, limit):
    """The exit of one run of the probe, or None when it had not ended after limit seconds and was stopped."""
    with open(folder + ".out", "wb") as out:   # a file, not a pipe: a process left running would hold a pipe open
        child = subprocess.Popen([sys.executable, "-c", TRACER, mode, spot, log, probe, *args, folder], stdout=out, stderr=subprocess.STDOUT, env=env)
        CHILD.append(child)
        if STOPPED:   # one that arrived as the probe was being started found no probe to send it to
            try:
                child.send_signal(signal.SIGTERM)
            except OSError:
                pass
        try:
            return child.wait(timeout=limit)
        except subprocess.TimeoutExpired:
            child.kill()   # it may hold a handler for every signal it can: this one it cannot
            child.wait()
            return None
        finally:
            CHILD.clear()


def in_folder(folder):
    """The pids of the processes whose working directory is folder or under it, or None where the system cannot be
    asked. Only `sleep` processes are asked for where lsof is what answers."""
    under, found = os.path.realpath(folder), []
    if os.path.isdir("/proc/self"):
        for name in os.listdir("/proc"):
            if name.isdigit():
                try:
                    cwd = os.readlink(f"/proc/{name}/cwd")
                except OSError:
                    continue
                if cwd == under or cwd.startswith(under + os.sep):
                    found.append(int(name))
        return found
    try:
        shown = subprocess.run(["lsof", "-a", "-c", "sleep", "-d", "cwd", "-Fpn"], capture_output=True, text=True, errors="replace").stdout
    except OSError:
        return None
    pid = None
    for line in shown.split("\n"):
        if line[:1] == "p" and line[1:].isdigit():
            pid = int(line[1:])
        elif line[:1] == "n" and pid is not None and (line[1:] == under or line[1:].startswith(under + os.sep)):
            found.append(pid)
    return found


def left_running(folder):
    """The pids that are still a running `/bin/sleep 900`, of those in the run's PIDS file and those the system
    shows with a working directory in the run's folder. Each is stopped."""
    pids = []
    try:
        with open(os.path.join(folder, "PIDS")) as f:
            pids = [int(line) for line in f.read().split()]
    except (OSError, ValueError):
        pass
    pids += [pid for pid in in_folder(folder) or [] if pid not in pids]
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
    name, functions, limit, rest, args = "SIGTERM", [], 600.0, [], argv[1:]
    while args and len(rest) < 2:
        arg = args.pop(0)
        if arg == "--signal" and args:
            name = args.pop(0).upper()
            name = name if name.startswith("SIG") else "SIG" + name
        elif arg == "--function" and args:
            functions.append(args.pop(0))
        elif arg == "--limit" and args:
            try:
                limit = float(args.pop(0))
            except ValueError:
                limit = 0.0
        elif arg.startswith("-"):
            rest = []
            break
        else:
            rest.append(arg)
    if len(rest) != 2 or not isinstance(getattr(signal, name, None), signal.Signals) or not 0 < limit < float("inf"):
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
    for sig in STOPS:
        if signal.getsignal(sig) is not signal.SIG_IGN:
            signal.signal(sig, passed_on)
    if in_folder(out) is None:
        print("note: this system has neither /proc nor lsof, so only the pids a probe wrote in PIDS are looked at")
    log = os.path.join(out, "LINES")
    code = run("note", "-", log, probe, args, os.path.join(out, "first"), env, limit)
    stray = left_running(os.path.join(out, "first"))
    if STOPPED:
        raise Stopped
    if code is None:
        raise CouldNot(f"the first run, with no signal, had not ended after {limit:g} seconds and was stopped, with {len(stray)} that it left running: "
                       f"see {os.path.join(out, 'first.out')}")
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
    wanted, wrong, unsent = (0, 1, 3, 128 + number_of, -number_of), 0, 0
    for number, spot in enumerate(spots, 1):
        folder = os.path.join(out, f"run{number}")
        code = run("send", spot, folder + ".sent", probe, args, folder, env, limit)
        left = left_running(folder)
        if STOPPED:
            raise Stopped
        was_sent = os.path.exists(folder + ".sent")
        unsent += not was_sent
        pids = f": pids {', '.join(map(str, left))}" if left else ""
        if code is None:
            wrong += 1
            print(f"HUNG\t{spot}\tno exit after {limit:g} seconds{'' if was_sent else ', and no signal was sent'}\t"
                  f"stopped by the sweep, with {len(left)} that it left running{pids}")
        elif left:
            wrong += 1
            print(f"LEFT\t{spot}\texit {code}\t{len(left)} running, and stopped by the sweep{pids}")
        elif not was_sent:
            print(f"UNSENT\t{spot}\texit {code}\tthe line did not run this time, so no signal was sent")
        elif code not in wanted:
            wrong += 1
            print(f"ODD\t{spot}\texit {code}\tsee {folder}.out")
    if unsent == len(spots):
        raise CouldNot(f"no signal was sent: none of the {len(spots)} lines of the first run ran again")
    print(f"{len(spots)} lines, {name} before each: {wrong} left a process running, ended oddly, or did not end")
    print(f"{len(spots) - unsent} of them had the signal sent, and {unsent} did not run again")
    print(f"VERDICT: {'clean' if not wrong else f'{wrong} wrong'}")
    return 1 if wrong else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except Stopped:
        sys.exit(128 + STOPPED[0])
    except CouldNot as e:
        print(f"VERDICT: error ({e})")
        sys.exit(3)
    except OSError as e:   # a folder that cannot be written in, a full disk
        print(f"VERDICT: error ({e.strerror or e}{f': {e.filename}' if e.filename else ''})")
        sys.exit(3)
