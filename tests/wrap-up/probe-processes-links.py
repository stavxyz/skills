#!/usr/bin/env python3
"""probe-processes-links.py: does `close-check.py processes` find a live process whose folder was entered, or is asked for, through a link?

Usage: tests/wrap-up/probe-processes-links.py [--script PATH] [--quick] OUTDIR

It makes OUTDIR, which must not exist, and in it four folders (`real`, `real/sub`,
`real/sub/deep`, and `other`) and four symbolic links: an absolute link to `real`, a
relative one, a link to the first link, and a link in `other` to `real/sub`. It starts a
`sleep` in `real` and in `other`, entered by their own names; in `real` through each of
the three links to it; and in `real/sub` and `real/sub/deep` through a link, which are
entered by no name of their own. Under each other spelling the system has for OUTDIR (on macOS, `/tmp` and `/var` for
`/private/tmp` and `/private/var`, and `/System/Volumes/Data` before any path) it starts
one in `real` and one in `link/sub`. It then asks `processes` for the folders in `given`,
by their own names, through links, with a slash at the end, and with a `..`; and, under
OUTDIR's own spelling and each other one, for OUTDIR itself, `real`, `link`, and
`link/sub`. It compares the processes listed with the ones that are in the folder asked
for or below it. It asks under /usr/bin/python3 and under the Python running the probe,
in the C locale and in en_US.UTF-8, and prints a `not asked` line for one of those that the
system does not have; --quick asks only under the Python running it and in the C locale.

  MISSED  a process in the folder asked for, or below it, was not listed: a `clean` over a
          live process.
  EXTRA   a process that is in another folder was listed.

Exit 0 when nothing was missed and nothing was extra, 1 when something was, and 3 when it
could not run. It starts and stops its processes as probe-processes-names.py does, with
that file's own code: each by its pid, also when HUP, INT, or TERM stops it, with the pids
in OUTDIR/PIDS, and each ends by itself after fifteen minutes. It removes nothing: OUTDIR
stays to be read. It was written for a system where `processes` asks lsof, which is one
with no /proc, and it was not run on Linux. All of it took 50 seconds on 2026-12-30, on a
10-core Mac at a load average of 86, with OUTDIR under /private/var.

Run it after changing `is_under`, `under`, or `as_stored` in close-check.py, and after an
update of the operating system or of lsof. Run it once with OUTDIR under /tmp and once with
it under /var/tmp or the folder `mktemp -d` gives, so that both of the system's links are
asked through.
"""
import importlib.util
import os
import sys

sys.dont_write_bytecode = True   # the names probe is imported for its code: no cache file is left beside it
HERE = os.path.dirname(os.path.abspath(__file__))


def spellings(real):
    """The paths by which the system also knows the folder real: the same folder through a
    link of the system's own."""
    found = []
    for stored, link in (("/private/tmp/", "/tmp/"), ("/private/var/", "/var/")):
        if real.startswith(stored):
            found.append(link + real[len(stored):])
    found.append("/System/Volumes/Data" + real)
    return [path for path in found if os.path.isdir(path) and os.path.samefile(path, real)]


def main(argv):
    spec = importlib.util.spec_from_file_location("names_probe", os.path.join(HERE, "probe-processes-names.py"))
    names = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(names)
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
    try:
        if not os.path.isfile(script):
            raise names.CouldNot(f"no script at {script}")
        try:
            os.makedirs(rest[0])   # refuses a folder that is there: nothing of anyone else's is written into
        except OSError as e:
            raise names.CouldNot(f"cannot make {rest[0]}: {e.strerror}")
        return probe(names, script, quick, os.path.realpath(rest[0]))
    except names.CouldNot as e:
        print(f"VERDICT: error ({e})")
        return 3
    except OSError as e:   # a folder that cannot be written in, a full disk
        print(f"VERDICT: error ({e.strerror or e}{f': {e.filename}' if e.filename else ''})")
        return 3


def probe(names, script, quick, real):
    for folder in ("real/sub/deep", "other"):
        os.makedirs(os.path.join(real, folder))
    os.symlink(os.path.join(real, "real"), os.path.join(real, "link"))                     # an absolute link
    os.symlink("real", os.path.join(real, "rel"))                                          # a relative one
    os.symlink(os.path.join(real, "link"), os.path.join(real, "link2"))                    # a link to a link
    os.symlink(os.path.join(real, "real", "sub"), os.path.join(real, "other", "into-sub"))  # into a folder below another
    others = spellings(real)
    print(f"OUTDIR is {real}, and also {', '.join(others) or 'under no other name'}")
    # [(the folder a process is started in, as it is spelled; the folder that is, below OUTDIR)]
    entered = [("real", "real"), ("other", "other"), ("link", "real"), ("rel", "real"), ("link2", "real"),
               ("link/sub", "real/sub"), ("link2/sub/deep", "real/sub/deep"), ("other/into-sub", "real/sub")]
    starts = [(os.path.join(real, spelled), holds) for spelled, holds in entered]
    starts += [(os.path.join(other, spelled), holds) for other in others for spelled, holds in (("real", "real"), ("link/sub", "real/sub"))]
    # [(a DIR as it is given; the folder that is, below OUTDIR, where "" is OUTDIR itself)]
    given = [("real/", "real"), ("link/", "real"), ("rel", "real"), ("link2", "real"), ("real/sub", "real/sub"),
             ("other/into-sub", "real/sub"), ("link2/sub/deep", "real/sub/deep"), ("other", "other"),
             ("real/../real", "real"), ("real/sub/..", "real")]
    asked = [(os.path.join(real, spelled), holds) for spelled, holds in given]
    asked += [(os.path.join(root, spelled).rstrip("/") if spelled else root, holds) for root in (real, *others)
              for spelled, holds in (("", ""), ("real", "real"), ("link", "real"), ("link/sub", "real/sub"))]
    started, where = [], {}
    names.handle_stops()
    try:
        with open(os.path.join(real, "PIDS"), "w") as pids:
            for folder, holds in starts:
                where[names.start(folder, started, pids).pid] = (holds, folder)
        by_pid = {process.pid: process for process in started}
        pythons, langs = [sys.executable], ["C"]
        if not quick:
            if os.path.exists("/usr/bin/python3"):
                pythons = sorted({"/usr/bin/python3", sys.executable})
            else:
                print("not asked\t/usr/bin/python3\tthere is none")
            if names.takes("en_US.UTF-8"):
                langs.append("en_US.UTF-8")
            else:
                print("not asked\ten_US.UTF-8\tthe system has no such locale")
        wrong = 0
        for python in pythons:
            for lang in langs:
                missed = extra = 0
                for folder, holds in asked:
                    want = {pid for pid, (inside, _) in where.items() if not holds or inside == holds or inside.startswith(holds + "/")}
                    got = names.listed(python, script, folder, lang) & set(where)
                    for pid in sorted(want - got):
                        names.running(by_pid[pid])
                    for pid in sorted(want - got):
                        missed += 1
                        print(f"MISSED\t{python}\t{lang}\tasked for {folder}: pid {pid}, started in {where[pid][1]}, was not listed")
                    for pid in sorted(got - want):
                        extra += 1
                        print(f"EXTRA\t{python}\t{lang}\tasked for {folder}: pid {pid}, started in {where[pid][1]}, was listed")
                print(f"{python}\t{lang}\t{len(asked)} folders asked for, {len(started)} processes: {missed} missed, {extra} extra")
                wrong += missed + extra
        print(f"VERDICT: {'clean' if not wrong else f'{wrong} wrong'}")
        return 1 if wrong else 0
    except OSError as e:
        raise names.CouldNot(f"{e.strerror}: {e.filename!r}")
    finally:
        names.stop(started)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
