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
nohup, is set back to its default in the run first, so that what is sent arrives.

After each run it asks the system (/proc, or lsof where there is none) for every process
whose working directory is the run's folder or under it: a process that was started and not
yet noted is in no file of the probe's. The system does not always spell OUTDIR as it was
given (a folder above it in another case, /System/Volumes/Data before it, a character that
lsof prints another way), so for each asking the sweep starts a `/bin/sleep 300` of its own
in OUTDIR and reads OUTDIR's spelling from what the same answer shows for that one. An
answer that does not show it is believed for no other process either, and the sweep asks
once more. It asks ps for that process too, and believes no ps that does not show it. That
process, lsof, and ps each run in a session of their own, so a signal sent to the sweep's
process group, as a terminal sends INT, ends none of them and spoils no answer. The sweep
also reads the PIDS file that a probe keeps in its folder: a process which the probe noted
there may be running in another folder.

  LEFT    a process was still running when the probe had ended: one in the run's folder,
          or one in another folder whose pid the probe had noted in PIDS and that ps shows
          as `/bin/sleep 900`, which is what both probes start. The sweep stops one in the
          run's folder, by its pid, where ps shows it as `/bin/sleep 900`. Any other there
          is counted, named with its command, and left running: the sweep cannot tell whose
          it is. One in another folder is counted, named with that folder, and left running
          as well: nothing is stopped on the word of a file, and the system may have given
          the pid to another process since, which the folder tells.
  ODD     the run ended with an exit that is none of the probe's own (0, 1, and 3) and,
          where the signal was sent, neither 128 and the signal's number nor a death by the
          signal itself, which is how a probe ends before it has set its handler.
  HUNG    the run had not ended after the limit (600 seconds, or the --limit given). The
          sweep sends the probe TERM, which a probe that starts processes answers by
          stopping them and the script it is waiting for, and KILL ten seconds later if it
          is still there. What ps showed the probe to have started, its children and
          theirs, is then stopped too, and named where it was in no run's folder. The sweep
          goes on with the next line.
  UNSENT  the line did not run this time, so no signal was sent and the run says nothing
          about it. It ended with 0, 1, or 3 and left nothing: a run that did otherwise is
          one of the three above. The count is in the last two lines.

Exit 0 when no run left a process, ended oddly, or did not end, 1 when one did, and 3 when
it could not run, which is also when the first run did not end with 0 or 1, or not within
the limit, or left a process, when no signal was sent in any run, and when the system could
not be asked what a run left: lsof showed no working directory for the sweep's own process
in two askings, or could not be started, or ps did not show that process. Before that last
exit the sweep stops what a probe that did not end was seen to have started, and names the
pids of the run's PIDS file that ps shows as `/bin/sleep 900`. Those it does not stop:
each ends by itself within 900 seconds. Where it was ps that could not be believed, it
stops nothing, and names every pid that file holds. The verdict is `clean` only where the
signal was sent before every line: with lines it was not sent before, the verdict is
`clean, with N line(s) not sent to`, and the exit is still 0. Sent HUP, INT, or TERM
itself, it sends the probe that is running TERM, waits for it as long as the limit allows,
looks for what that run left as it does after any run, and exits with 128 and the signal's
number, without a verdict: what the run left is printed first, on a `LEFT` line, and an
error that would have ended the sweep on a `note:` line. It removes nothing: OUTDIR stays
to be read, with each run's output beside its folder. On a system with neither /proc nor
lsof it says so, and counts and stops the pids in a run's PIDS file that ps shows as
`/bin/sleep 900`. It was written for probe-processes-names.py and
probe-processes-links.py:

  tests/wrap-up/sweep-probe-signals.py OUTDIR tests/wrap-up/probe-processes-names.py --quick --only 1
  tests/wrap-up/sweep-probe-signals.py OUTDIR tests/wrap-up/probe-processes-links.py --quick

The first took 106 seconds for 75 lines, and the second 289 seconds for 74 lines, on
2026-12-30, on a 10-core Mac at a load average of 70. Each run asks the system about every
process once, so a sweep takes longer where more are running.

Run it after changing how either probe starts or stops its processes, or handles a signal.
"""
import os
import re
import signal
import subprocess
import sys
import time

STOPS = (signal.SIGHUP, signal.SIGINT, signal.SIGTERM)
GRACE = 10.0                # seconds a probe that did not end has to answer TERM, before KILL
THEIRS = "/bin/sleep 900"   # what both probes start, and the one command the sweep stops a process for being
OURS = "/bin/sleep 300"     # what the sweep starts in OUTDIR for each asking, to read OUTDIR's spelling from the answer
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


class Unseen(CouldNot):
    """The system could not be asked what a run left, or its answer could not be believed. by_ps is whether it was
    ps that could not be believed: a pid cannot then be told by its command either."""

    def __init__(self, why, by_ps=False):
        super().__init__(why)
        self.by_ps = by_ps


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


def answer(command, **more):
    """What a command that the sweep asks the system with printed. It runs in a session of its own: a signal sent to
    the sweep's process group, as a terminal sends INT, would otherwise end it too, and leave half an answer."""
    return subprocess.run(command, capture_output=True, text=True, errors="replace", start_new_session=True, **more).stdout


def command_of(pid):
    """The command ps shows for a running process, or "" where no process has that pid, or the one that has it
    has ended and is only not yet waited for."""
    shown = answer(["ps", "-ww", "-o", "stat=,command=", "-p", str(pid)]).strip()
    state, _, command = shown.partition(" ")
    return "" if state.startswith("Z") else command.strip()


def started_by(pid):
    """[(pid, command)] of the processes that pid started, and theirs in turn, as ps shows them now."""
    shown = answer(["ps", "-ww", "-A", "-o", "pid=,ppid=,stat=,command="])
    children, commands = {}, {}
    for line in shown.split("\n"):
        parts = line.split(None, 3)
        if len(parts) == 4 and parts[0].isdigit() and parts[1].isdigit() and not parts[2].startswith("Z"):
            children.setdefault(int(parts[1]), []).append(int(parts[0]))
            commands[int(parts[0])] = parts[3].strip()
    found, todo = [], [pid]
    while todo:
        for child in children.get(todo.pop(), []):
            found.append((child, commands[child]))
            todo.append(child)
    return found


def halted(child):
    """Stops a probe that did not end, and returns [(pid, command)] of what it had started, as ps showed that
    before each signal. TERM comes first: a probe that starts processes answers it by stopping them, and with them
    the script it is waiting for, which a KILL would leave running with no parent. KILL follows GRACE seconds
    later: a probe may hold a handler for every signal it can, and that one it cannot."""
    started = started_by(child.pid)
    try:
        child.send_signal(signal.SIGTERM)
    except OSError:
        pass
    try:
        child.wait(timeout=GRACE)
    except subprocess.TimeoutExpired:
        started += [one for one in started_by(child.pid) if one not in started]
        child.kill()
        child.wait()
    return started


def run(mode, spot, log, probe, args, folder, env, limit):
    """(the exit of one run of the probe, []), or (None, what the probe had started) when it had not ended after
    limit seconds and was stopped."""
    with open(folder + ".out", "wb") as out:   # a file, not a pipe: a process left running would hold a pipe open
        child = subprocess.Popen([sys.executable, "-c", TRACER, mode, spot, log, probe, *args, folder], stdout=out, stderr=subprocess.STDOUT, env=env)
        CHILD.append(child)
        if STOPPED:   # one that arrived as the probe was being started found no probe to send it to
            try:
                child.send_signal(signal.SIGTERM)
            except OSError:
                pass
        try:
            return child.wait(timeout=limit), []
        except subprocess.TimeoutExpired:
            return None, halted(child)
        finally:
            CHILD.clear()


def working_dirs():
    """{pid: its working directory, as the system prints it} of every process the system shows one for, or None
    where the system has neither /proc nor lsof. lsof is asked in the C locale: how it prints a character outside
    ASCII goes by the locale, and a path it prints is compared here only with another of the same answer. An lsof
    that is there and could not be started is no system without one: the system was not asked."""
    found = {}
    if os.path.isdir("/proc/self"):
        for name in os.listdir("/proc"):
            if name.isdigit():
                try:
                    found[int(name)] = os.readlink(f"/proc/{name}/cwd")
                except OSError:
                    continue
        return found
    try:
        shown = answer(["lsof", "-a", "-d", "cwd", "-Fpn"], env={**os.environ, "LC_ALL": "C"})
    except FileNotFoundError:
        return None
    except OSError as e:   # the limit on processes, or a file named lsof that cannot be run
        raise Unseen(f"lsof could not be started ({e.strerror or e}), so the system was not asked what a run left")
    pid = None
    for line in shown.split("\n"):
        if line[:1] == "p" and line[1:].isdigit():
            pid = int(line[1:])
        elif line[:1] == "n" and pid is not None:
            found[pid] = line[1:]
    return found


def in_folder(out, name):
    """(the pids of the processes whose working directory is the folder name of OUTDIR or under it, and {pid: its
    working directory} of every process), or None where the system has neither /proc nor lsof. OUTDIR is compared
    as the system spells it, which is read from the answer itself: a process of the sweep's own is started in
    OUTDIR for the asking, and stopped after it. ps is asked for that process first: a ps that does not show it
    would show a probe's process as gone, and is believed for none. Where the system's answer does not show it (an
    lsof that fails, or one that cannot read this user's processes), it shows nothing that could be believed of a
    probe's either, and the system is asked once more, with another such process. That process holds none of the
    sweep's files: a caller that reads the sweep through a pipe would otherwise wait for it, were the sweep killed
    during an asking."""
    marks = []
    for _ in range(2):
        mark = subprocess.Popen(OURS.split(), cwd=out, start_new_session=True,
                                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            shown = command_of(mark.pid)
            dirs = working_dirs() if shown == OURS else None
        finally:
            mark.kill()
            mark.wait()
        if shown != OURS:
            raise Unseen(f"ps showed {shown!r} for a process that the sweep started as `{OURS}` (pid {mark.pid}), "
                         "so what it shows of a probe's processes cannot be believed", by_ps=True)
        if dirs is None:
            return None
        if mark.pid in dirs:
            under = f"{dirs[mark.pid]}/{name}"
            return [pid for pid, cwd in dirs.items() if cwd == under or cwd.startswith(under + "/")], dirs
        marks.append(str(mark.pid))
    raise Unseen(f"the system showed no working directory for a process that the sweep started in {out}, asked twice "
                 f"(pids {' and '.join(marks)}), so what it shows of a probe's processes cannot be believed")


def held_in(out, name):
    """The pids in the PIDS file that a probe keeps in its folder, name of OUTDIR. [] where there is no such file,
    or it holds a word that is no number."""
    try:
        with open(os.path.join(out, name, "PIDS")) as f:
            return [int(word) for word in f.read().split()]
    except (OSError, ValueError):
        return []


def left_running(out, name, own=()):
    """[(pid, command, whether the sweep stopped it, None or the folder it is in)] of what is still running of the
    run in the folder name of OUTDIR. First, every process the system shows with a working directory in that
    folder: one is stopped where ps shows it as `/bin/sleep 900`, or where it is in own, the pids the probe was
    seen to have started. Then every pid of the run's PIDS file that ps shows as `/bin/sleep 900` in another
    folder, with that folder as the system prints it: such a one is counted and not stopped, since the probe has
    waited for its processes and the system may have given the pid to another process since. One that is in own is
    left to rest_of. Where the system cannot be asked, the pids of that file that ps shows as `/bin/sleep 900` are
    all there is to go by, and each is stopped."""
    asked = in_folder(out, name)
    noted = [pid for pid in held_in(out, name) if command_of(pid) == THEIRS]
    found, dirs = (noted, None) if asked is None else asked
    apart = [] if dirs is None else [pid for pid in noted if pid not in found and pid not in own]
    if found or apart:
        time.sleep(0.3)   # one that the probe sent KILL as it ended may be a moment in going
    left = []
    for pid in found:
        command = command_of(pid)
        if not command:
            continue
        stop = command == THEIRS or pid in own
        if stop:
            try:
                os.kill(pid, signal.SIGKILL)
            except OSError:
                pass
        left.append((pid, command, stop, None))
    for pid in apart:
        if command_of(pid) == THEIRS:
            left.append((pid, THEIRS, False, dirs.get(pid) or "a folder the system did not show"))
    return left


def rest_of(started, left):
    """[(pid, command, whether it is gone now)] of what a probe that did not end was seen to have started and that
    is still running, outside the run's folder: left holds what was found in it. Each is sent KILL, by its pid,
    where ps still shows the command it was seen with."""
    rest, known = [], {one[0] for one in left}
    for pid, command in started:
        if pid in known or command_of(pid) != command:
            continue
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError:
            pass
        for _ in range(30):
            if not command_of(pid):
                break
            time.sleep(0.1)
        rest.append((pid, command, not command_of(pid)))
    return rest


def plain(text):
    """text with a `?` for each character that is no printable ASCII, as it is put on a line of the sweep's own."""
    return re.sub(r"[^ -~]", "?", text)


def named(some):
    """`pid N (its command)` for each of [(pid, command)], with at most 200 characters of a command."""
    return ", ".join(f"pid {pid} ({plain(command)[:200]})" for pid, command in some)


def told(left, rest=()):
    """What is said of the processes a run left: the pids the sweep stopped, with its command each one in the run's
    folder that it did not stop, with its folder each one in another folder that the run's PIDS file names, and
    each one outside the run's folder that a probe which did not end had started. "" for none."""
    stopped = [str(pid) for pid, _, was, _ in left if was]
    parts = [f"pids {', '.join(stopped)}"] if stopped else []
    apart = ", ".join(f"pid {pid} ({command}, in {plain(where)})" for pid, command, _, where in left if where is not None)
    for words, some in ((f"not stopped, as no `{THEIRS}`: ", named([one[:2] for one in left if not one[2] and one[3] is None])),
                        ("not stopped, as noted in PIDS and running in another folder than the run's: ", apart),
                        ("of what it had started elsewhere, the sweep stopped ", named([one[:2] for one in rest if one[2]])),
                        ("of what it had started elsewhere, still running after a KILL: ", named([one[:2] for one in rest if not one[2]]))):
        if some:
            parts.append(words + some)
    return "; ".join(parts)


def unseen(out, name, started, by_ps):
    """What an error ends with when the system could not be asked what the run in the folder name of OUTDIR left.
    Where ps can be believed, what a probe that did not end was seen to have started is stopped first, since ps
    showed whose it was, and the pids of the run's PIDS file that ps shows as `/bin/sleep 900` are named and not
    stopped: a file's word is not enough to stop a process on, and each ends by itself within 900 seconds. Where
    ps cannot be believed, a pid cannot be told by its command, so nothing is stopped, and every pid of that file
    is named. "" where there is nothing to name."""
    parts = []
    if by_ps:
        held = held_in(out, name)
        if held:
            parts.append(f"the pids its PIDS file holds: {', '.join(str(pid) for pid in held)}")
        if started:
            parts.append(f"what the probe was seen to have started: {named(started)}")
        return f"; neither checked nor stopped, of the run in {name}: {'; '.join(parts)}" if parts else ""
    rest = rest_of(started, [])
    noted = [(pid, THEIRS) for pid in held_in(out, name) if command_of(pid) == THEIRS]
    for words, some in (("not stopped, as known from its PIDS file alone, and ending by itself within 900 seconds: ", noted),
                        ("stopped, of what the probe was seen to have started: ", [one[:2] for one in rest if one[2]]),
                        ("still running after a KILL, of what the probe was seen to have started: ", [one[:2] for one in rest if not one[2]])):
        if some:
            parts.append(words + named(some))
    return f"; of the run in {name}: {'; '.join(parts)}" if parts else ""


def looked(out, name, started):
    """(what the run in the folder name of OUTDIR left running, what else a probe that did not end had started and
    the sweep then stopped), as left_running and rest_of give them. started is what ps showed that probe to have
    started. Where the system could not be asked, the sweep cannot go on, and the error says what `unseen` does."""
    try:
        left = left_running(out, name, {pid for pid, _ in started})
    except Unseen as e:
        raise CouldNot(f"{e}{unseen(out, name, started, e.by_ps)}") from None
    return left, rest_of(started, left)


def counted(left):
    """`N running`, and whether the sweep stopped any, as a LEFT line starts what it says of them."""
    return f"{len(left)} running{', and stopped by the sweep' if any(one[2] for one in left) else ''}"


def stopped(spot, code, limit, left, rest):
    """Ends a sweep that a signal reached, without a verdict. What the run it had waited for left is printed first,
    as a LEFT line prints it: a process that the sweep did not stop would otherwise be named nowhere."""
    said = told(left, rest)
    if said:
        ended = f"no exit after {limit:g} seconds" if code is None else f"exit {code}"
        print(f"LEFT\t{spot}\t{ended}, with the sweep itself stopped by a signal\t{counted(left)}: {said}")
    raise Stopped


def main(argv):
    name, functions, limit, rest, args = "SIGTERM", [], 600.0, [], argv[1:]   # rest: OUTDIR and PROBE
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
    if in_folder(out, "first") is None:   # asked before any run: a system that cannot be believed is found out here
        print(f"note: this system has neither /proc nor lsof, so only the pids a probe wrote in PIDS are looked at, and of those the ones ps shows as `{THEIRS}`")
    log = os.path.join(out, "LINES")
    code, started = run("note", "-", log, probe, args, os.path.join(out, "first"), env, limit)
    stray, more = looked(out, "first", started)
    if STOPPED:
        stopped("the first run", code, limit, stray, more)
    said = told(stray, more)
    said = f" ({said})" if said else ""
    if code is None:
        raise CouldNot(f"the first run, with no signal, had not ended after {limit:g} seconds and was stopped, with {len(stray)} that it left running{said}: "
                       f"see {os.path.join(out, 'first.out')}")
    if code not in (0, 1) or stray:
        raise CouldNot(f"the first run, with no signal, ended with exit {code} and left {len(stray)} running{said}: see {os.path.join(out, 'first.out')}")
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
        code, started = run("send", spot, folder + ".sent", probe, args, folder, env, limit)
        left, more = looked(out, f"run{number}", started)
        if STOPPED:
            stopped(spot, code, limit, left, more)
        said = told(left, more)
        said = f": {said}" if said else ""
        was_sent = os.path.exists(folder + ".sent")
        unsent += not was_sent
        if code is None:
            wrong += 1
            print(f"HUNG\t{spot}\tno exit after {limit:g} seconds{'' if was_sent else ', and no signal was sent'}\t"
                  f"stopped by the sweep, with {len(left)} that it left running{said}")
        elif left:
            wrong += 1
            print(f"LEFT\t{spot}\texit {code}{'' if was_sent else ', and no signal was sent'}\t{counted(left)}{said}")
        elif code not in (wanted if was_sent else (0, 1, 3)):
            wrong += 1
            print(f"ODD\t{spot}\texit {code}{'' if was_sent else ', and no signal was sent'}\tsee {folder}.out")
        elif not was_sent:
            print(f"UNSENT\t{spot}\texit {code}\tthe line did not run this time, so no signal was sent")
    if unsent == len(spots):
        raise CouldNot(f"no signal was sent: none of the {len(spots)} lines of the first run ran again")
    print(f"{len(spots)} lines, {name} before each: {wrong} left a process running, ended oddly, or did not end")
    print(f"{len(spots) - unsent} of them had the signal sent, and {unsent} did not run again")
    print(f"VERDICT: {f'{wrong} wrong' if wrong else 'clean' if not unsent else f'clean, with {unsent} line(s) not sent to'}")
    return 1 if wrong else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except Stopped:
        sys.exit(128 + STOPPED[0])
    except CouldNot as e:
        if STOPPED:   # a sweep that a signal reached ends by it, and what it could not do is said without a verdict
            print(f"note: {e}")
            sys.exit(128 + STOPPED[0])
        print(f"VERDICT: error ({e})")
        sys.exit(3)
    except OSError as e:   # a folder that cannot be written in, a full disk
        print(f"VERDICT: error ({e.strerror or e}{f': {e.filename}' if e.filename else ''})")
        sys.exit(3)
