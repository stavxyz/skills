#!/usr/bin/env python3
"""mutate-away-check.py: does tests/away/test-away-check.sh notice a broken away-check.py?

Usage:
  tests/away/mutate-away-check.py [REPO]
      REPO is the repository to read, and by default the one this file is in.
      One run of the test for each change, about half a minute each: start
      it in the background. Run it after any change to the script or its test.

For each change listed below, copies skills/away/away-check.py and the test
into a new scratch tree, makes the one change in the copy, and runs the copy
of the test under /bin/bash. A change the test does not fail on is printed as
SURVIVED. REPO is read and never written, and the copies are left in the
system temp folder.

Exit: 0 when every change is caught, 1 when one survived, and 3 when a change
no longer matches the script or the arguments are wrong. The last line of
stdout starts with `VERDICT:`.
"""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

CHANGES = [
    ("an empty CLAUDE_JOB_DIR counts as set", 'if env.get("CLAUDE_JOB_DIR"):', 'if "CLAUDE_JOB_DIR" in env:'),
    ("an empty variable counts as set", "if env.get(name)), None)", "if name in env), None)"),
    ("TMUX is not read", '("TMUX", "STY", "ZELLIJ")', '("STY", "ZELLIJ")'),
    ("STY is not read", '("TMUX", "STY", "ZELLIJ")', '("TMUX", "ZELLIJ")'),
    ("ZELLIJ is not read", '("TMUX", "STY", "ZELLIJ")', '("TMUX", "STY")'),
    ("SSH_CONNECTION is not read", '("SSH_CONNECTION", "SSH_TTY")', '("SSH_TTY",)'),
    ("SSH_TTY is not read", '("SSH_CONNECTION", "SSH_TTY")', '("SSH_CONNECTION",)'),
    ("a multiplexer is not looked for", "inside = first_set(MULTIPLEXERS, env)", "inside = None"),
    ("ssh is not looked for", "over = first_set(SSH, env)", "over = None"),
    ("a failed pmset is believed", "if ran.returncode != 0:", "if ran.returncode < 0:"),
    ("pmset is called another way", '[pmset, "-g"]', '[pmset, "-g", "live"]'),
    ("the sleep line is not anchored", 'r"^[ \\t]*sleep', 'r"sleep'),
    ("lines are not read one by one", ", re.M)", ")"),
    ("a timer of one minute reads as off", "if minutes == 0:", "if minutes <= 1:"),
    ("a timer that is off reads as on", "if minutes == 0:", "if minutes < 0:"),
    ("an empty bracket reads as no bracket", "if raw is None:", "if not raw:"),
    ("any words read as a holder list", "if words.startswith(HELD) else []", "if True else []"),
    ("the last name is always dropped", "if not whole and len(holders) > 1:", "if len(holders) > 1:"),
    ("a lone cut name is dropped", "if not whole and len(holders) > 1:", "if not whole and len(holders) > 0:"),
    ("names are not listed once", "holders = list(dict.fromkeys(holders))", "holders = list(holders)"),
    ("a cut list is not said to be cut", 'cut = "" if whole else', 'cut = "" if True else'),
    ("could not tell outranks will stop", "    if stops:", "    if stops and not untold:"),
    ("will stop exits 0", "        return 1\n", "        return 0\n"),
    ("could not tell exits 0", "not checked or not read)\")\n        return 3", "not checked or not read)\")\n        return 0"),
    ("an argument is ignored", "if len(argv) > 1:", "if len(argv) > 9:"),
    ("a usage error exits 0", "print(\"VERDICT: error (usage)\")\n        return 3", "print(\"VERDICT: error (usage)\")\n        return 0"),
    ("pmset's stderr is passed on", "stderr=subprocess.DEVNULL", "stderr=None"),
]


def main(argv):
    if len(argv) > 2:
        print(__doc__.strip(), file=sys.stderr)
        print("VERDICT: error (usage)")
        return 3
    repo = pathlib.Path(argv[1]) if len(argv) == 2 else pathlib.Path(__file__).resolve().parents[2]
    script = (repo / "skills/away/away-check.py").read_text()
    survived = 0
    for name, old, new in CHANGES:
        if script.count(old) != 1:
            print(f"NO MATCH: {name}: [{old}] is in the script {script.count(old)} time(s)")
            print("VERDICT: error (a change no longer matches the script)")
            return 3
        tree = pathlib.Path(tempfile.mkdtemp(prefix="mutate-away."))
        for rel in ("skills/away/away-check.py", "tests/away/test-away-check.sh"):
            (tree / rel).parent.mkdir(parents=True)
            shutil.copy2(repo / rel, tree / rel)
        (tree / "skills/away/away-check.py").write_text(script.replace(old, new))
        ran = subprocess.run(["/bin/bash", str(tree / "tests/away/test-away-check.sh")], stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, universal_newlines=True, env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"))
        caught = ran.returncode != 0
        survived += not caught
        print(f"{'caught  ' if caught else 'SURVIVED'} {name}")
    print(f"VERDICT: {len(CHANGES) - survived} of {len(CHANGES)} caught")
    return 1 if survived else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
