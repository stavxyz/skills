#!/usr/bin/env python3
"""mutate-away-check.py: does tests/away/test-away-check.sh notice a broken away-check.py?

Usage:
  tests/away/mutate-away-check.py [REPO]
      REPO is the repository to read, and by default the one this file is in.
      One run of the test for each change and one for the script as it is:
      A run of the test took 22 and 38 seconds on 2027-01-01, and there are
      75 runs, so start it in the background.
      Run it after any change to the script or its test.

It first checks that each change listed below matches the script exactly
once, then runs the test on a copy of the script as it is, and stops there
if that run fails: a test that fails anyway would make every change look
caught. Then, for each change, it copies skills/away/away-check.py and the
test into a new scratch tree, makes the one change in the copy, and runs the
copy of the test under /bin/bash. A change the test does not fail on is
printed as SURVIVED. REPO is read and never written. The copies are left in
one new folder under the system temp folder, which the first line printed
names.

Exit: 0 when every change is caught, 1 when one survived, and 3 when a change
no longer matches the script, the test fails on the script as it is, or the
arguments are wrong. The last line of stdout starts with `VERDICT:`.
"""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

FILES = ("skills/away/away-check.py", "tests/away/test-away-check.sh")
CHANGES = [
    ("an empty CLAUDE_JOB_DIR counts as set", 'if env.get("CLAUDE_JOB_DIR"):', 'if "CLAUDE_JOB_DIR" in env:'),
    ("a multiplexer outranks CLAUDE_JOB_DIR", 'if env.get("CLAUDE_JOB_DIR"):', 'if env.get("CLAUDE_JOB_DIR") and not first_set(MULTIPLEXERS, env):'),
    ("an empty variable counts as set", "if env.get(name)), None)", "if name in env), None)"),
    ("TMUX is not read", '("TMUX", "STY", "ZELLIJ")', '("STY", "ZELLIJ")'),
    ("STY is not read", '("TMUX", "STY", "ZELLIJ")', '("TMUX", "ZELLIJ")'),
    ("ZELLIJ is not read", '("TMUX", "STY", "ZELLIJ")', '("TMUX", "STY")'),
    ("SSH_CONNECTION is not read", '("SSH_CONNECTION", "SSH_TTY")', '("SSH_TTY",)'),
    ("SSH_TTY is not read", '("SSH_CONNECTION", "SSH_TTY")', '("SSH_CONNECTION",)'),
    ("SSH_TTY is named before SSH_CONNECTION", '("SSH_CONNECTION", "SSH_TTY")', '("SSH_TTY", "SSH_CONNECTION")'),
    ("a multiplexer is not looked for", "inside = first_set(MULTIPLEXERS, env)", "inside = None"),
    ("ssh is not looked for", "over = first_set(SSH, env)", "over = None"),
    ("sudo outranks ssh", "over = first_set(SSH, env)", "over = None if env.get(SUDO) else first_set(SSH, env)"),
    ("sudo is not looked for", "if env.get(SUDO):", "if False:"),
    ("an empty SUDO_USER counts as set", "if env.get(SUDO):", "if SUDO in env:"),
    ("SUDO_COMMAND is read in place of SUDO_USER", 'SUDO = "SUDO_USER"', 'SUDO = "SUDO_COMMAND"'),
    ("two lines that could not be told are counted as one", "untold = sum(1 for kind, _ in lines if kind == \"could not tell\")",
     "untold = min(1, sum(1 for kind, _ in lines if kind == \"could not tell\"))"),
    ("a failed pmset is believed", "if ran.returncode != 0:", "if ran.returncode < 0:"),
    ("a pmset that a signal ended is believed", "if ran.returncode != 0:", "if ran.returncode > 0:"),
    ("pmset is called another way", '[pmset, "-g"]', '[pmset, "-g", "live"]'),
    ("pmset is waited for without end", ", timeout=PMSET_SECONDS)", ")"),
    ("a pmset that gives no answer is an error of the script's", "except subprocess.TimeoutExpired:", "except subprocess.CalledProcessError:"),
    ("only a missing pmset counts as one that cannot be run", "except OSError as e:", "except FileNotFoundError as e:"),
    ("bytes that are no UTF-8 are an error of the script's", ', errors="replace"', ""),
    ("a name the output's encoding lacks is an error of the script's", 'sys.stdout.reconfigure(errors="backslashreplace")', "pass"),
    ("an error of the script's own exits 1", "        code = 3\n", "        code = 1\n"),
    ("a closed stdout is not looked for", "if sys.stdout is None:", "if False:"),
    ("the sleep line is not anchored", 'r"^[ \\t]*sleep', 'r"sleep'),
    ("a tab before or after the word sleep is not read", 'r"^[ \\t]*sleep[ \\t]+', 'r"^ *sleep +'),
    ("a timer of more than two digits is not read", "([0-9]+)[ \\t]*", "([0-9]{1,2})[ \\t]*"),
    ("lines are not read one by one", '?$", re.M)', '?$")'),
    ("a timer of one minute reads as off", "if minutes == 0:", "if minutes <= 1:"),
    ("a timer that is off reads as on", "if minutes == 0:", "if minutes < 0:"),
    ("an empty bracket reads as no bracket", "if raw is None:", "if not raw:"),
    ("spaces after the bracket are kept", "raw = raw.strip()", "raw = raw.lstrip()"),
    ("any words read as a holder list", "if words.startswith(HELD) else []", "if True else []"),
    ("the last name is always dropped", "if not whole and len(holders) > 1:", "if len(holders) > 1:"),
    ("a lone cut name is dropped", "if not whole and len(holders) > 1:", "if not whole and len(holders) > 0:"),
    ("names are listed once before the cut name is dropped", "    if not whole and len(holders) > 1:",
     "    holders = list(dict.fromkeys(holders))\n    if not whole and len(holders) > 1:"),
    ("names are not listed once", "holders = list(dict.fromkeys(holders))", "holders = list(holders)"),
    ("a cut list is not said to be cut", 'cut = "" if whole else', 'cut = "" if True else'),
    ("sleep that is held off is a pass", '    lines = [("could not tell", f"sleep: the timer is', '    lines = [("ok", f"sleep: the timer is'),
    ("powerd counts as a holder like any other", "if name != DISPLAY_HOLDER]", "if name]"),
    ("powerd beside another holder is a machine that will sleep", "if whole and not others:", "if whole and DISPLAY_HOLDER in holders:"),
    ("powerd in a cut list is said to be alone", "if whole and not others:", "if not others:"),
    ("the note on powerd is never printed", "([POWERD_NOTE] if DISPLAY_HOLDER in holders else [])", "[]"),
    ("the note on powerd is always printed", "([POWERD_NOTE] if DISPLAY_HOLDER in holders else [])", "[POWERD_NOTE]"),
    ("could not tell outranks will stop", "    if stops:", "    if stops and not untold:"),
    ("will stop exits 0", "        return 1\n", "        return 0\n"),
    ("could not tell exits 0", "not checked or not read)\")\n        return 3", "not checked or not read)\")\n        return 0"),
    ("an argument is ignored", "if len(argv) > 1:", "if len(argv) > 9:"),
    ("a usage error exits 0", "print(\"VERDICT: error (usage)\")\n        return 3", "print(\"VERDICT: error (usage)\")\n        return 0"),
    ("pmset's stderr is passed on", "stderr=subprocess.DEVNULL", "stderr=None"),
    ("the words for an error of the script's own are others", 'print("VERDICT: error (the script met an error of its own, which stderr names)")',
     'print("VERDICT: error")'),
    ("only an OSError of the script's own exits 3", "except Exception as e:   # Python exits 1", "except OSError as e:   # Python exits 1"),
    ("pmset is given one second", "timeout=PMSET_SECONDS)", "timeout=1)"),
    ("a name that begins with powerd counts as powerd", "if name != DISPLAY_HOLDER]", "if not name.startswith(DISPLAY_HOLDER)]"),
    ("the first of several sleep lines is read", "if len(found) > 1:", "if False:"),
    ("the display's timer is looked for on the first line only", '([0-9]+)", re.M)', '([0-9]+)")'),
    ("the display's timer is not read", "if display and int(display.group(1)) == 0:", "if False:"),
    ("a display timer that is on reads as off", "if display and int(display.group(1)) == 0:", "if display and int(display.group(1)) >= 0:"),
    ("no line for the display's timer reads as a timer that is off", "if display and int(display.group(1)) == 0:",
     "if not display or int(display.group(1)) == 0:"),
    ("the note on powerd is left out where the display's timer is off", "that hold ends\"), POWERD_NOTE, LID]", "that hold ends\"), LID]"),
    ("stdout is not flushed before the exit", "    if sys.stdout is not None:\n", "    if False:\n"),
    ("a reader of stdout that has gone exits 0", "code = 3   # the reader of stdout has gone", "code = 0   # the reader of stdout has gone"),
    ("Python's own flush as it exits is left to fail", "os.dup2(os.open(os.devnull, os.O_WRONLY), sys.stdout.fileno())", "pass"),
    ("sudo outranks CLAUDE_JOB_DIR", 'if env.get("CLAUDE_JOB_DIR"):', 'if env.get("CLAUDE_JOB_DIR") and not env.get(SUDO):'),
    ("STY is named before TMUX", '("TMUX", "STY", "ZELLIJ")', '("STY", "TMUX", "ZELLIJ")'),
    ("ZELLIJ is named before STY", '("TMUX", "STY", "ZELLIJ")', '("TMUX", "ZELLIJ", "STY")'),
    ("pmset is given twice the time the line names", "timeout=PMSET_SECONDS)", "timeout=PMSET_SECONDS * 2)"),
    ("no line is printed for an error of the script's own",
     '            print("VERDICT: error (the script met an error of its own, which stderr names)")\n', ""),
    ("a cut name that reads powerd is kept", "if not whole and len(holders) > 1:",
     "if not whole and len(holders) > 1 and holders[-1] != DISPLAY_HOLDER:"),
    ("the sleep line may end in other words", '(.*))?$", re.M)', '(.*))?", re.M)'),
    ("a digit of another script is read", "([0-9]+)[ \\t]*", "(\\d+)[ \\t]*"),
    ("the lid's note is left out where powerd alone holds sleep off", 'only while the display is on"), LID]', 'only while the display is on")]'),
]


def test_fails(repo, script, scratch, name):
    """Run the test on a copy of REPO's two files with SCRIPT as the script, in a new tree under SCRATCH."""
    tree = pathlib.Path(tempfile.mkdtemp(prefix=f"{name}.", dir=scratch))
    for rel in FILES:
        (tree / rel).parent.mkdir(parents=True)
        shutil.copy2(repo / rel, tree / rel)
    (tree / FILES[0]).write_text(script)
    ran = subprocess.run(["/bin/bash", str(tree / FILES[1])], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         universal_newlines=True, errors="replace", env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"))
    (tree / "test.out").write_text(ran.stdout)
    return ran.returncode != 0, tree


def main(argv):
    if len(argv) > 2:
        print(__doc__.strip(), file=sys.stderr)
        print("VERDICT: error (usage)")
        return 3
    repo = pathlib.Path(argv[1]) if len(argv) == 2 else pathlib.Path(__file__).resolve().parents[2]
    script = (repo / FILES[0]).read_text()
    unmatched = [(name, old) for name, old, _ in CHANGES if script.count(old) != 1]
    for name, old in unmatched:
        print(f"NO MATCH: {name}: [{old}] is in the script {script.count(old)} time(s)")
    if unmatched:
        print(f"VERDICT: error ({len(unmatched)} change(s) no longer match the script, and no test was run)")
        return 3
    scratch = tempfile.mkdtemp(prefix="mutate-away.")
    print(f"the copies are under {scratch}", flush=True)
    failed, tree = test_fails(repo, script, scratch, "0-unchanged")
    if failed:
        print(f"VERDICT: error (the test fails on the script as it is, so no change was tried: its output is {tree / 'test.out'})")
        return 3
    survived = 0
    for number, (name, old, new) in enumerate(CHANGES, 1):
        caught, _ = test_fails(repo, script.replace(old, new), scratch, str(number))
        survived += not caught
        print(f"{'caught  ' if caught else 'SURVIVED'} {name}", flush=True)
    print(f"VERDICT: {len(CHANGES) - survived} of {len(CHANGES)} caught")
    return 1 if survived else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
