#!/usr/bin/env python3
"""away-check.py: will this session still be running, on a machine that is
still awake, once the user has gone?

Usage:
  away-check.py
      It takes no argument, reads the environment and the output of
      `pmset -g`, and changes nothing.

What it reads, and what each gives:
  CLAUDE_JOB_DIR is set         ok: a background session, which needs no
                                terminal.
  TMUX, STY, or ZELLIJ is set   ok: inside a terminal multiplexer.
  SSH_CONNECTION or SSH_TTY is set, and none of the above
                                will stop: the session ends when the ssh
                                connection does.
  none of these                 ok, with a note that a session in a local
                                terminal lasts as long as the terminal does.
  no `pmset` on PATH            could not tell: sleep was not checked. Only
                                macOS is read, and that is not a pass.
  `pmset -g` cannot be run, fails, or prints no `sleep` line, or prints one
  with words this script does not know
                                could not tell.
  `sleep 0`                     ok: the system sleep timer is off.
  `sleep N (sleep prevented by NAMES)`
                                ok, with a note: sleep is held off now, for
                                as long as the processes named run. A long
                                list was seen to end with no closing bracket
                                and with its last name cut (macOS 26.6.2,
                                2027-01-01): that name is then left out.
  `sleep N` alone               will stop: the machine sleeps after N idle
                                minutes.

A variable that is set and empty counts as not set. The settings read are
the ones in use now: they can differ between battery and mains power.

What it does not look at, so a pass here says nothing of it:
  - A laptop's lid. On one machine, on 2026-12-31, the power log
    (`pmset -g log`) gave "Entering Sleep state due to 'Clamshell Sleep'".
    That is one observation, and the note this script prints says no more.
  - Whether a process that holds sleep off now will still run in an hour.
  - Sleep on a system that has no `pmset`.
  - A shutdown, a restart, the network, a usage limit, and a process that
    is ended from outside.
  - Permissions, secrets, and approvals: a script cannot see what the
    night's commands will be or which prompts they will raise.
  - Git state: that is `close-check.py unpushed`, in the wrap-up skill.

Exit: 0 when it saw nothing that stops the session, 1 when it saw something
that will (each on a line of its own), and 3 when it could not tell or was
given an argument. A `will stop` line outranks a `could not tell` line.
The last line of stdout starts with `VERDICT:`.
"""
import os
import re
import shutil
import subprocess
import sys

MULTIPLEXERS = ("TMUX", "STY", "ZELLIJ")
SSH = ("SSH_CONNECTION", "SSH_TTY")
SLEEP_LINE = re.compile(r"^[ \t]*sleep[ \t]+(\d+)[ \t]*(?:\((.*))?$", re.M)
HELD = "sleep prevented by "
LID = ("note", "a laptop's lid is not checked, and a closed lid has been seen to put a laptop to sleep")


def first_set(names, env):
    return next((name for name in names if env.get(name)), None)


def session_lines(env):
    if env.get("CLAUDE_JOB_DIR"):
        return [("ok", "session: a background session (CLAUDE_JOB_DIR is set), which needs no terminal")]
    inside = first_set(MULTIPLEXERS, env)
    if inside:
        return [("ok", f"session: inside a terminal multiplexer ({inside} is set)")]
    over = first_set(SSH, env)
    if over:
        return [("will stop", f"session: it came in over ssh ({over} is set) and is in no terminal multiplexer,"
                 " so it ends when the ssh connection does")]
    return [("ok", "session: no ssh connection and no terminal multiplexer seen"),
            ("note", "a session in a local terminal lasts as long as that terminal stays open")]


def sleep_lines():
    pmset = shutil.which("pmset")
    if not pmset:
        return [("could not tell", "sleep: not checked, since there is no pmset on PATH (only macOS is read)")]
    try:
        ran = subprocess.run([pmset, "-g"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                             universal_newlines=True, errors="replace")
    except OSError as e:
        return [("could not tell", f"sleep: pmset -g could not be run ({e.strerror})")]
    if ran.returncode != 0:
        return [("could not tell", f"sleep: pmset -g exited {ran.returncode}")]
    found = SLEEP_LINE.search(ran.stdout)
    if not found:
        return [("could not tell", "sleep: pmset -g printed no sleep line that this script can read")]
    minutes, raw = int(found.group(1)), found.group(2)
    if minutes == 0:
        return [("ok", "sleep: the system sleep timer is off (pmset -g: sleep 0)"), LID]
    if raw is None:
        return [("will stop", f"sleep: the machine sleeps after {minutes} idle minute(s), and nothing is holding"
                 f" sleep off now (pmset -g: sleep {minutes})"), LID]
    raw = raw.strip()
    whole = raw.endswith(")")
    words = raw[:-1] if whole else raw
    holders = [name.strip() for name in words[len(HELD):].split(",") if name.strip()] if words.startswith(HELD) else []
    if not whole and len(holders) > 1:
        holders.pop()   # pmset cut the line short, so the last name may be cut too
    holders = list(dict.fromkeys(holders))
    if not holders:
        return [("could not tell", f"sleep: pmset -g gave `sleep {minutes} ({raw}`, which this script does not know")]
    cut = "" if whole else ", in a list that pmset cut short"
    return [("ok", f"sleep: the timer is {minutes} minute(s), and sleep is held off now by {', '.join(holders)}{cut}"),
            ("note", "that lasts only as long as the process that holds it off keeps running"), LID]


def main(argv):
    if len(argv) > 1:
        print("usage: away-check.py (it takes no argument; its header says what it reads)", file=sys.stderr)
        print("VERDICT: error (usage)")
        return 3
    lines = session_lines(os.environ) + sleep_lines()
    for kind, text in lines:
        print(f"{kind}: {text}")
    stops = sum(1 for kind, _ in lines if kind == "will stop")
    untold = sum(1 for kind, _ in lines if kind == "could not tell")
    if stops:
        also = f", and {untold} could not be told" if untold else ""
        print(f"VERDICT: will stop ({stops} seen{also})")
        return 1
    if untold:
        print(f"VERDICT: could not tell ({untold} not checked or not read)")
        return 3
    print("VERDICT: nothing seen that stops this session")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
