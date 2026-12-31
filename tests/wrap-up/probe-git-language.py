#!/usr/bin/env python3
"""probe-git-language.py: does close-check.py answer the same, whatever language its caller reads?

Usage: tests/wrap-up/probe-git-language.py [--script PATH] OUTDIR

It makes OUTDIR, which must not exist, and in it three repositories: one with a branch whose
file git can no longer read (the probe moves that one object out of the repository's store,
into OUTDIR), so that git prints a complaint and a line of advice, one with a path that git
is told not to look at, and one with such a path whose commit git can no longer read (its
tree is moved out too), so that `marked` passes a complaint of git's on. It asks the script
the questions that `build` returns once with the caller in the C locale, and once under each
of SETTINGS, in all but the first of which the caller asks for German through LANG, LC_ALL,
LC_MESSAGES, or LANGUAGE, alone and together. The script tells git's advice from its
complaint by the word `hint:`, which a git with translations prints in the caller's language
unless it is asked for English.

  DIFFERS  an answer under a setting is not, byte for byte and with the same exit code, the
           answer in the C locale: words of git's reached it in the caller's language.

Exit 0 when no answer differed, 1 when one did, and 3 when it could not run. That includes a
git that prints no German here (nothing would be compared), and a script whose answer in the
C locale is not the kind this probe asks for (its exit, a `VERDICT:` line, and for the
questions that draw a complaint of git's, the complaint): answers that are alike because
the script said nothing would compare as equal. Its own git commands are given none of the
caller's GIT_ variables, which under a git hook name the hook's repository. It starts no
process that outlives it and removes nothing: OUTDIR stays to be read. With six questions
it took 18 seconds on 2026-12-30, on a 10-core Mac at a load average of 93, with git 2.55.0.

Run it after changing `GIT_ENV`, `git_env`, or `complaint_of` in close-check.py, or any place
where it runs git, and after an update of git.
"""
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
GERMAN = "de_DE.UTF-8"
# {how the caller asks: the variables it sets}. Every other language variable is unset.
SETTINGS = {
    "LANG is English": {"LANG": "en_US.UTF-8"},
    "LANG is German": {"LANG": GERMAN},
    "LC_ALL is German": {"LC_ALL": GERMAN, "LANG": "en_US.UTF-8"},
    "LC_MESSAGES is German": {"LC_MESSAGES": GERMAN, "LANG": "en_US.UTF-8"},
    "LANGUAGE is German, LANG English": {"LANGUAGE": "de", "LANG": "en_US.UTF-8"},
    "LANGUAGE is German then French, LANG German": {"LANGUAGE": "de:fr", "LANG": GERMAN},
    "all four are German": {"LC_ALL": GERMAN, "LANG": GERMAN, "LC_MESSAGES": GERMAN, "LANGUAGE": "de"},
    "LC_ALL is German in ISO 8859-1": {"LC_ALL": "de_DE.ISO8859-1", "LANG": "de_DE.ISO8859-1"},
    "LC_ALL is C, LANGUAGE German": {"LC_ALL": "C", "LANG": "C", "LANGUAGE": "de"},
}


class CouldNot(Exception):
    """The probe could not run."""


def spoken(setting):
    """The caller's environment with only the language variables of setting, and with none of git's: under a git
    hook GIT_DIR and its like name the hook's repository, and the probe's own commits would go there."""
    kept = {name: value for name, value in os.environ.items()
            if name not in ("LANG", "LANGUAGE") and not name.startswith(("LC_", "GIT_"))}
    return {**kept, **setting, "PYTHONDONTWRITEBYTECODE": "1"}


def git(*args, env=None):
    """A git command of the probe's own, with no settings but the ones given here. Its output."""
    try:
        done = subprocess.run(["git", "-c", "user.name=probe", "-c", "user.email=probe@example.invalid", "-c", "core.autocrlf=false", *args],
                              capture_output=True, text=True,
                              env=env or {**spoken({"LC_ALL": "C"}), "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"})
    except FileNotFoundError:
        raise CouldNot("git is not installed")
    if done.returncode != 0 and env is None:
        raise CouldNot(f"git {' '.join(args[:3])} failed: {' '.join(done.stderr.split())}")
    return done.stdout + done.stderr


def build(out):
    """The three repositories. Returns what is asked of them: [(the arguments, the exit the script gives in the C
    locale, and a pattern its answer holds there)], with None for an answer that depends on where OUTDIR is."""
    gone, store, marked, unreadable = (os.path.join(out, name) for name in ("gone", "gone.git", "marked", "unreadable"))
    git("init", "--quiet", "--bare", store)
    git("init", "--quiet", gone)
    git("-C", gone, "symbolic-ref", "HEAD", "refs/heads/main")
    git("-C", gone, "remote", "add", "origin", store)

    def commit(lines, message):
        with open(os.path.join(gone, "f"), "w") as f:
            f.write("".join(f"{line}\n" for line in lines))
        git("-C", gone, "add", "f")
        git("-C", gone, "commit", "--quiet", "-m", message)

    lines = [str(number) for number in range(1, 21)]
    commit(lines, "base")
    git("-C", gone, "branch", "lost")
    commit(["two" if line == "2" else line for line in lines], "the base changes one line")
    git("-C", gone, "push", "--quiet", "origin", "main")
    git("-C", gone, "checkout", "--quiet", "lost")
    commit(["nineteen" if line == "19" else line for line in lines], "the branch changes another")
    git("-C", gone, "checkout", "--quiet", "main")
    blob = git("-C", gone, "rev-parse", "lost:f").strip()
    os.rename(os.path.join(gone, ".git", "objects", blob[:2], blob[2:]), os.path.join(out, "moved-object"))
    for folder in (marked, unreadable):
        git("init", "--quiet", folder)
        with open(os.path.join(folder, "f"), "w") as f:
            f.write("one\n")
        git("-C", folder, "add", "f")
        git("-C", folder, "commit", "--quiet", "-m", "one")
        git("-C", folder, "update-index", "--assume-unchanged", "f")
    tree = git("-C", unreadable, "rev-parse", "HEAD^{tree}").strip()
    os.rename(os.path.join(unreadable, ".git", "objects", tree[:2], tree[2:]), os.path.join(out, "moved-tree"))
    return [(["branches", gone, "origin/main", "lost"], 0, r"could not be compared with origin/main \(\S"),   # the merge cannot read the branch's file
            (["branches", gone, "main", "lost"], 0, r"could not be compared with main \(\S"),                 # the same, with a base that is a local branch
            (["unpushed", gone], 1, r"on no remote$"),
            (["unpushed", os.path.join(out, "no-such-folder")], 3, r"^VERDICT: error \(git .* failed in .*: \S"),
            (["unpushed", out], None, None),                  # OUTDIR itself, which is no repository unless it is inside one
            (["marked", marked], 0, r"^same\t"),
            (["marked", unreadable], 1, r"^could not tell\t.*\tgit status failed in .*: \S")]   # git's complaint is passed on


def main(argv):
    script = os.path.normpath(os.path.join(HERE, "..", "..", "skills", "wrap-up", "close-check.py"))
    rest, args = [], argv[1:]
    while args:
        arg = args.pop(0)
        if arg == "--script" and args:
            script = args.pop(0)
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
    # Git's own complaint about a folder that is not there, in C and in German: where the two are alike, this git has
    # no German words, or the system no German locale, and every answer below would be alike whatever the script did.
    missing = os.path.join(out, "no-such-folder")
    plain_c = git("-C", missing, "rev-parse", "--git-dir", env=spoken({"LC_ALL": "C"}))
    if plain_c == git("-C", missing, "rev-parse", "--git-dir", env=spoken({"LANG": GERMAN, "LANGUAGE": "de"})):
        raise CouldNot(f"this git prints no German ({' '.join(plain_c.split())}): nothing would be compared")
    asked = build(out)
    questions = [question for question, _, _ in asked]

    def answer(setting, question):
        done = subprocess.run([sys.executable, script, *question], capture_output=True, env=spoken(setting))
        return done.returncode, done.stdout, done.stderr

    def shown(question):
        return f"{question[0]} {' '.join(os.path.relpath(word, out) if os.path.isabs(word) else word for word in question[1:])}"

    in_c = [answer({"LC_ALL": "C"}, question) for question in questions]
    # Answers that are alike because the script said nothing, or nothing of git's, would compare as equal below.
    for (question, code, holds), (got, stdout, _) in zip(asked, in_c):
        text = stdout.decode("utf-8", "replace")
        last = text.strip().split("\n")[-1]
        if not last.startswith("VERDICT:") or (holds is not None and (got != code or not re.search(holds, text, re.MULTILINE))):
            raise CouldNot(f"in the C locale the script did not answer `{shown(question)}` as this probe asks it to"
                           f" (exit {got}, and its last line is {last[:120]!r}): nothing would be compared")
    differing = 0
    for label, setting in SETTINGS.items():
        here = 0
        for question, wanted in zip(questions, in_c):
            got = answer(setting, question)
            if got != wanted:
                here += 1
                said = (got[1] + got[2]).decode("utf-8", "replace").strip().split("\n")
                print(f"DIFFERS\t{label}\t{shown(question)}\texit {got[0]}, and {wanted[0]} in C: {said[0][:300]!r}")
        print(f"{label}\t{len(questions)} questions, {here} answered otherwise than in C")
        differing += here
    print(f"VERDICT: {'clean' if not differing else f'{differing} differ'}")
    return 1 if differing else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except CouldNot as e:
        print(f"VERDICT: error ({e})")
        sys.exit(3)
    except OSError as e:   # a folder that cannot be written in, a full disk
        print(f"VERDICT: error ({e.strerror or e}{f': {e.filename}' if e.filename else ''})")
        sys.exit(3)
