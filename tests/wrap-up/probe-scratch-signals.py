#!/usr/bin/env python3
"""probe-scratch-signals.py: is close-check.py's temporary folder gone, whenever a signal stops the script?

Usage: tests/wrap-up/probe-scratch-signals.py [--script PATH] [--quick] OUTDIR

It makes OUTDIR, which must not exist, and in it a repository with one path that git is told
not to look at, so that `marked` makes a temporary folder. It then runs `marked` once for
each of HUP, INT, and TERM at each of the eight moments in MOMENTS, with Python's warnings as
they come, with `-W default`, and with `-X dev`, under /usr/bin/python3 and under the Python
running the probe (a `not asked` line is printed where there is no /usr/bin/python3). Each
run has a temporary folder of its own inside OUTDIR and sends the signal to itself, from a
stand-in for the one call that marks the moment. --quick sends TERM only, under the Python
running the probe.

  ODD     a run that did not exit with 128 plus the signal's number, left something in its
          temporary folder, printed something, or did not end in two minutes.
  stated  a run in which Python printed a ResourceWarning as it ended, with its warnings
          shown, at one of the two moments that the docstring of `Scratch` in close-check.py
          states. These are counted and not printed.

Exit 0 when no run was odd, 1 when one was, and 3 when it could not run, which includes a
moment that never came: the stand-in for it no longer fits this Python or the script. It
starts one run at a time, each of which ends by itself, and removes nothing: OUTDIR stays to
be read. All of it took 27 seconds on 2026-12-30, on a 10-core Mac at a load average of 92.

Run it after changing `Scratch`, `stopped`, or how a signal is handled in close-check.py,
and after an update of Python.
"""
import os
import signal
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
LIMIT = 120   # seconds for one run of `marked`, which takes under one

# Every stand-in starts with this, and ends with RUN. A signal the probe's caller has ignored,
# as HUP is under nohup, would never arrive: each of the three is set back to its default first.
COMMON = '''import os, runpy, shutil, signal, sys, tempfile
for each in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
    signal.signal(each, signal.SIG_DFL)
sent = []
def send():
    if not sent:
        sent.append(1)
        open(os.environ["PROBE_SENT"], "w").close()
        os.kill(os.getpid(), getattr(signal, os.environ["PROBE_SIGNAL"]))
made, mkdtemp = [], tempfile.mkdtemp
def note(*args, **kwargs):
    made.append(mkdtemp(*args, **kwargs))
    return made[-1]
'''
RUN = '''sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")
'''

# {moment: the stand-in that sends the signal at it}. The script holds the three signals back
# while the folder is made, so one sent in the first three moments waits until it is made.
MOMENTS = {
    "while the folder is made, before the system has made it": '''def before(*args, **kwargs):
    send()
    return mkdtemp(*args, **kwargs)
tempfile.mkdtemp = before
''',
    "while the folder is made, after the system has made it": '''mkdir = os.mkdir
def after(path, *args, **kwargs):
    answer = mkdir(path, *args, **kwargs)
    if os.path.dirname(os.path.realpath(path)) == os.path.realpath(os.environ["TMPDIR"]):
        send()
    return answer
os.mkdir = after
''',
    "when the folder cannot be made": '''def fails(*args, **kwargs):
    send()
    raise OSError(28, "No space left on device")
tempfile.mkdtemp = fails
''',
    "after the folder is made, before its block is entered": '''enter = tempfile.TemporaryDirectory.__enter__
def entering(self):
    send()
    return enter(self)
tempfile.TemporaryDirectory.__enter__ = entering
''',
    "inside the block, after the index is copied": '''copyfile = shutil.copyfile
def copied(*args, **kwargs):
    answer = copyfile(*args, **kwargs)
    send()
    return answer
shutil.copyfile = copied
''',
    "as the removal starts": '''cleanup = tempfile.TemporaryDirectory.cleanup
def starting(self):
    send()
    return cleanup(self)
tempfile.TemporaryDirectory.cleanup = starting
''',
    "at the first removal of a file after the folder is made": '''unlink = os.unlink
def removing(*args, **kwargs):
    if made:
        send()
    return unlink(*args, **kwargs)
tempfile.mkdtemp, os.unlink = note, removing
''',
    "as the folder itself is removed": '''rmdir = os.rmdir
def removing(path, *args, **kwargs):
    if made and os.path.realpath(os.fspath(path)) == os.path.realpath(made[-1]):
        send()
    return rmdir(path, *args, **kwargs)
tempfile.mkdtemp, os.rmdir = note, removing
''',
}
# The two moments at which, by the docstring of `Scratch`, Python removes the folder as it ends
# and prints a ResourceWarning where its warnings are shown.
STATED = ("after the folder is made, before its block is entered", "as the removal starts")


class CouldNot(Exception):
    """The probe could not run."""


def callers():
    """The caller's environment without git's own variables: under a git hook GIT_DIR and its like name the hook's
    repository, and the probe's commit and its mark would go there."""
    return {name: value for name, value in os.environ.items() if not name.startswith("GIT_")}


def git(*args):
    try:
        done = subprocess.run(["git", *args], capture_output=True, text=True,
                              env={**callers(), "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"})
    except FileNotFoundError:
        raise CouldNot("git is not installed")
    if done.returncode != 0:
        raise CouldNot(f"git {args[0]} failed: {' '.join(done.stderr.split())}")


def main(argv):
    script = os.path.normpath(os.path.join(HERE, "..", "..", "skills", "wrap-up", "close-check.py"))
    quick, rest, args = False, [], argv[1:]
    while args:
        arg = args.pop(0)
        if arg == "--script" and args:
            script = args.pop(0)
        elif arg == "--quick":
            quick = True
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
    repo = os.path.join(out, "repo")
    git("init", "--quiet", repo)
    with open(os.path.join(repo, "f"), "w") as f:
        f.write("one\n")
    git("-C", repo, "add", "f")
    git("-C", repo, "-c", "user.name=probe", "-c", "user.email=probe@example.invalid", "commit", "--quiet", "-m", "one")
    git("-C", repo, "update-index", "--assume-unchanged", "f")
    pythons, signals = [sys.executable], ("SIGTERM",) if quick else ("SIGHUP", "SIGINT", "SIGTERM")
    if not quick:
        if os.path.exists("/usr/bin/python3"):
            pythons = sorted({"/usr/bin/python3", sys.executable})
        else:
            print("not asked\t/usr/bin/python3\tthere is none")
    number = odd = 0
    for python in pythons:
        runs = odd_here = stated = 0
        for flags in ([], ["-W", "default"], ["-X", "dev"]):
            for moment, stand_in in MOMENTS.items():
                for name in signals:
                    number += 1
                    runs += 1
                    tmp, sent = os.path.join(out, f"t{number}"), os.path.join(out, f"t{number}.sent")
                    os.mkdir(tmp)
                    env = {**callers(), "TMPDIR": tmp, "PROBE_SIGNAL": name, "PROBE_SENT": sent, "PYTHONDONTWRITEBYTECODE": "1"}
                    try:
                        done = subprocess.run([python, *flags, "-c", COMMON + stand_in + RUN, script, "marked", repo],
                                              capture_output=True, text=True, env=env, timeout=LIMIT)
                    except subprocess.TimeoutExpired:
                        found = [f"did not end in {LIMIT} seconds"]
                    else:
                        if not os.path.exists(sent):
                            raise CouldNot(f"the moment {moment!r} never came under {python}: exit {done.returncode}, {done.stderr[-300:]!r}")
                        found = []
                        if done.returncode != 128 + getattr(signal, name):
                            found.append(f"exit {done.returncode}")
                        if os.listdir(tmp):
                            found.append(f"left {sorted(os.listdir(tmp))!r}")
                        if done.stdout:
                            found.append(f"printed {done.stdout[-200:]!r}")
                        warned = "ResourceWarning: Implicitly cleaning up" in done.stderr and "Traceback" not in done.stderr
                        if warned and flags and moment in STATED and not found:
                            stated += 1
                        elif done.stderr:
                            found.append(f"printed on stderr {done.stderr[-300:]!r}")
                    if found:
                        odd_here += 1
                        print(f"ODD\t{python}\t{' '.join(flags) or 'no flag'}\t{name}\t{moment}\t{'; '.join(found)}")
        print(f"{python}\t{runs} runs, {odd_here} odd, {stated} with the warning that `Scratch` states")
        odd += odd_here
    print(f"VERDICT: {'clean' if not odd else f'{odd} odd'}")
    return 1 if odd else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except CouldNot as e:
        print(f"VERDICT: error ({e})")
        sys.exit(3)
    except OSError as e:   # a folder that cannot be written in, a full disk
        print(f"VERDICT: error ({e.strerror or e}{f': {e.filename}' if e.filename else ''})")
        sys.exit(3)
