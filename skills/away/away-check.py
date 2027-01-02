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
  SUDO_USER is set, and none of the above
                                could not tell: sudo started this shell, and
                                sudo can drop the variables above (see below).
  none of these                 ok, with a note that a session in a local
                                terminal lasts as long as the terminal does,
                                and that `su -` can have dropped the variables.
  no `pmset` on PATH            could not tell: sleep was not checked. Only
                                macOS is read, and that is not a pass.
  `pmset -g` cannot be run, fails, gives no answer in 5 seconds, prints no
  `sleep` line or more than one, or prints one with words this script does
  not know                      could not tell.
  `sleep 0`                     ok: the system sleep timer is off.
  `sleep N (sleep prevented by powerd)`
                                will stop: on one machine (macOS 26.6.2,
                                2027-01-01) powerd held sleep off under the
                                name "Powerd - Prevent sleep while display is
                                on", and the power log shows it let go when
                                the display turned off.
  the same, with `displaysleep 0`
                                could not tell: the display's own timer is
                                off, so this script cannot tell when the
                                display goes off and powerd lets go.
  `sleep N (sleep prevented by NAMES)`
                                could not tell: sleep is held off now, and
                                `pmset -g` gives the holders' names and not
                                for how long. A hold ends when its process
                                lets go of it, ends, or reaches a time limit
                                (`caffeinate -t 300` holds for five minutes).
                                powerd is named in a note of its own. A long
                                list was seen to end with no closing bracket
                                and with its last name cut (macOS 26.6.2,
                                2027-01-01): that name is then left out.
  `sleep N` alone               will stop: the machine sleeps after N idle
                                minutes.

A variable that is set and empty counts as not set. The settings read are
the ones in use now: they can differ between battery and mains power.

What it does not look at, so a pass here says nothing of it:
  - A session that came in over ssh and whose environment no longer says so.
    `su -l` discards the environment "except for HOME, SHELL, PATH, TERM, and
    USER" (su(1), macOS 26.6.2), so SSH_CONNECTION, SSH_TTY, and TMUX are gone
    under it, nothing marks that, and the line printed is the one for a local
    terminal. sudo runs a command "in a minimal environment" unless its
    settings keep more (sudoers(5), env_reset, "on by default"), and sets
    SUDO_USER "to the login name of the user who invoked sudo" (sudo(8)),
    which is why that variable gives `could not tell` and not a pass.
  - A session over ssh that something other than a multiplexer keeps alive
    (nohup, setsid, a service manager): the line printed is the one for an
    ssh shell.
  - A multiplexer that is set to end with its terminal. By their own pages,
    tmux leaves a session "orphaned" when its last client detaches unless
    `destroy-unattached` is on, screen detaches on a hangup unless
    `autodetach` is off, and zellij detaches when its terminal is closed
    unless `on_force_close` is "quit". Those settings are not read, and
    neither is whether the system ends a user's processes at logout.
  - A timer written in digits other than 0 to 9: such a line is not read.
  - A laptop's lid. On one machine the power log (`pmset -g log`) gave
    "Entering Sleep state due to 'Clamshell Sleep'" seven times on four
    dates, from 2026-12-26 to 2026-12-31. That is one machine, and the note
    this script prints says no more.
  - How long a hold on sleep lasts. `pmset -g assertions` lists each hold
    with its time limit, and this script does not read it.
  - Sleep on a system that has no `pmset`.
  - A shutdown, a restart, the network, a usage limit, and a process that
    is ended from outside.
  - Permissions, secrets, and approvals: a script cannot see what the
    night's commands will be or which prompts they will raise.
  - Git state: that is `close-check.py unpushed`, in the wrap-up skill.

Exit: 0 when it saw nothing that stops the session, 1 when it saw something
that will (each on a line of its own), and 3 when it could not tell, was
given an argument, or met an error of its own. A reader of stdout that has
gone is such an error: the verdict was not read. A `will stop` line outranks
a `could not tell` line. The last line of stdout starts with `VERDICT:`.
"""
import os
import re
import shutil
import subprocess
import sys

MULTIPLEXERS = ("TMUX", "STY", "ZELLIJ")
SSH = ("SSH_CONNECTION", "SSH_TTY")
SUDO = "SUDO_USER"
SLEEP_LINE = re.compile(r"^[ \t]*sleep[ \t]+([0-9]+)[ \t]*(?:\((.*))?$", re.M)
DISPLAY_LINE = re.compile(r"^[ \t]*displaysleep[ \t]+([0-9]+)", re.M)
HELD = "sleep prevented by "
DISPLAY_HOLDER = "powerd"
PMSET_SECONDS = 5
LID = ("note", "a laptop's lid and its power source are not checked: a closed lid has been seen to put a laptop to sleep,"
       " and `pmset -g` gives the settings in use now, which can differ on battery")
HOLD_NOTE = ("note", "a hold on sleep ends when its process lets go of it, ends, or reaches a time limit,"
        " and `pmset -g assertions` lists each hold")
POWERD_NOTE = ("note", f"{DISPLAY_HOLDER} was seen on one machine to hold sleep off only while the display is on")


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
    if env.get(SUDO):
        return [("could not tell", f"session: sudo started this shell ({SUDO} is set), and sudo can drop the variables"
                 " that name an ssh connection or a terminal multiplexer")]
    return [("ok", "session: the environment names no ssh connection and no terminal multiplexer"),
            ("note", "a session in a local terminal lasts as long as that terminal stays open, and `su -` can have"
             " dropped the variables that name an ssh connection")]


def sleep_lines():
    pmset = shutil.which("pmset")
    if not pmset:
        return [("could not tell", "sleep: not checked, since there is no pmset on PATH (only macOS is read)")]
    try:
        ran = subprocess.run([pmset, "-g"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                             universal_newlines=True, errors="replace", timeout=PMSET_SECONDS)
    except subprocess.TimeoutExpired:
        return [("could not tell", f"sleep: pmset -g gave no answer in {PMSET_SECONDS} seconds")]
    except OSError as e:
        return [("could not tell", f"sleep: pmset -g could not be run ({e.strerror})")]
    if ran.returncode != 0:
        return [("could not tell", f"sleep: pmset -g exited {ran.returncode}")]
    found = list(SLEEP_LINE.finditer(ran.stdout))
    if not found:
        return [("could not tell", "sleep: pmset -g printed no sleep line that this script can read")]
    if len(found) > 1:
        return [("could not tell", f"sleep: pmset -g printed {len(found)} sleep lines, and this script reads one")]
    minutes, raw = int(found[0].group(1)), found[0].group(2)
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
    others = [name for name in holders if name != DISPLAY_HOLDER]
    if whole and not others:
        display = DISPLAY_LINE.search(ran.stdout)
        if display and int(display.group(1)) == 0:
            return [("could not tell", f"sleep: the timer is {minutes} minute(s), only {DISPLAY_HOLDER} holds sleep off"
                     " now, and the display's own timer is off (pmset -g: displaysleep 0), so this script cannot tell"
                     " when the display goes off and that hold ends"), POWERD_NOTE, LID]
        return [("will stop", f"sleep: the timer is {minutes} minute(s), and only {DISPLAY_HOLDER} holds sleep off"
                 " now, which was seen on one machine to do so only while the display is on"), LID]
    cut = "" if whole else ", in a list that pmset cut short"
    lines = [("could not tell", f"sleep: the timer is {minutes} minute(s), and sleep is held off now by"
              f" {', '.join(others or holders)}{cut}: pmset -g does not say for how long"), HOLD_NOTE]
    return lines + ([POWERD_NOTE] if DISPLAY_HOLDER in holders else []) + [LID]


def main(argv):
    if sys.stdout is None:
        raise OSError("stdout is closed, so nothing can be printed")
    # A name that the terminal's encoding lacks is printed with backslashes, and is no error.
    sys.stdout.reconfigure(errors="backslashreplace")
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
    try:
        code = main(sys.argv)
    except Exception as e:   # Python exits 1 for an error nobody caught, and 1 here means "will stop"
        code = 3
        try:
            print(f"away-check.py: error: {type(e).__name__}: {e}", file=sys.stderr)
            print("VERDICT: error (the script met an error of its own, which stderr names)")
        except Exception:   # nothing can be printed, and the exit still says that it could not tell
            pass
    if sys.stdout is not None:
        try:
            sys.stdout.flush()
        except Exception as e:
            code = 3   # the reader of stdout has gone, so the verdict was not read, and that is no pass
            try:
                print(f"away-check.py: error: {type(e).__name__}: {e}", file=sys.stderr)
            except Exception:
                pass
            try:   # Python flushes once more as it exits, and exits 120 if that fails too
                os.dup2(os.open(os.devnull, os.O_WRONLY), sys.stdout.fileno())
            except Exception:
                pass
    sys.exit(code)
