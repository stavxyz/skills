#!/usr/bin/env python3
"""mutate-catch-up-check.py WORKTREE OUT [--run JOBS [--suite-seconds N]]: write one tree under OUT for each mutation
below, each a copy of the files the suite reads with one change to catch-up-check.py. Each change is one a review
found the suite did not notice, or the undoing of one fix, as it applies to the script now. Every tree's
tests/catch-up/test-catch-up-check.sh must fail.

With --run, a tree with no change is written as well, each tree's suite is run, JOBS of them at a time, and a line is
printed for each: CAUGHT (with the suite's last line), MISSED (the suite passed), BROKEN (the suite did not end on its
line of counts, its exit did not agree with that line, or no case passed, so nothing can be read from it), or HUNG (no
answer in N seconds, 1800 unless given: alone, the suite took 454 to 603 seconds on a busy ten-core machine on
2026-12-30, and several at a time take longer each; it is stopped with every process it started
and theirs in turn, as ps lists them at that moment). The exit is 0 only when the unchanged tree passes and every
other one is CAUGHT. A suite's output is kept as suite.out in its tree. The scratch repositories of a suite with a
failing case are kept under tmp/ there; a suite in which every case passes removes its own.
A run that is itself stopped (SIGTERM, SIGHUP as a closed terminal sends it, or SIGINT as Ctrl-C sends it) stops the
suites in flight in the same way, and exits with 128 plus the number of the signal it handled. A further signal while
it does so is not acted on: the first to be handled is already stopping everything. (Python runs the handlers of
signals that wait together in the order of their numbers, and not in the order they came.) A run started with SIGHUP
ignored, as nohup starts one, goes on through a SIGHUP: that is what its caller asked for.

OUT must not hold a tree of the same name yet: nothing is overwritten, and nothing outside OUT is written. Exit 2 for
that, for a WORKTREE that lacks one of the four files a tree is made of, for a mutation that no longer applies to the
script, and for arguments that are wrong: nothing is written then.

Usage: python3 tests/catch-up/mutate-catch-up-check.py WORKTREE OUT [--run JOBS [--suite-seconds N]]
"""
import argparse, concurrent.futures, os, re, shutil, signal, subprocess, sys, threading

UNCHANGED = "0-unchanged"
SCRIPT = "skills/catch-up/catch-up-check.py"
COPIED = ("skills/catch-up/SKILL.md", "README.md", "tests/catch-up/test-catch-up-check.sh")   # what the suite reads beside the script
MUTATIONS = {
    # What an earlier review found the suite did not notice
    "1-search-drops-earlier-pages": (
        '''            return merged, [f"the pull requests merged into {slug} since {show(since)} could not be read past the first {len(merged)} ({plain(str(e))})"]''',
        '''            return [], [f"the pull requests merged into {slug} since {show(since)} could not be read past the first {len(merged)} ({plain(str(e))})"]'''),
    "2-unsure-before-found": (
        '''    if found:
        print("VERDICT: " + "; ".join(found))
        return 1
    if unsure:
        raise Failed("nothing was found to have moved, and " + "; and ".join(unsure))
''',
        '''    if unsure:
        raise Failed("nothing was found to have moved, and " + "; and ".join(unsure))
    if found:
        print("VERDICT: " + "; ".join(found))
        return 1
'''),
    "3-top-compared-as-text": (
        '''            if os.path.samefile("/".join(parts[:n]) or "/", top.strip()):''',
        '''            if ("/".join(parts[:n]) or "/") == top.strip():'''),
    "4-path-not-quoted": (
        '''    address = f"repos/{slug}/contents/{urllib.parse.quote(path)}" + (f"?ref={urllib.parse.quote(ref, safe='')}" if ref else "")''',
        '''    address = f"repos/{slug}/contents/{path}" + (f"?ref={urllib.parse.quote(ref, safe='')}" if ref else "")'''),
    "5-non-entry-in-diff-comments-not-counted": (
        '''        if not isinstance(comment, dict):
            odd += 1
            continue''',
        '''        if not isinstance(comment, dict):
            continue'''),
    "6-absent-checks-the-base-only": (
        '''not any(holds(repo, commit, path) for commit in (start, base_sha))]''',
        '''not holds(repo, base_sha, path)]'''),
    # Where a push goes
    "7-no-remote-when-no-setting-names-one": (
        '''    goes = named or (remotes[0] if len(remotes) == 1 else "origin")''',
        '''    goes = named'''),
    "8-origin-though-another-is-the-one-remote": (
        '''    goes = named or (remotes[0] if len(remotes) == 1 else "origin")''',
        '''    goes = named or "origin"'''),
    "9-renamed-ref-not-asked": (
        '''        names, unread = pushed_as(repo, goes, branch)''',
        '''        names, unread = [], pushed_as(repo, goes, branch)[1]'''),
    "10-renamed-copy-never-known": (
        '''            (found if commit_of(repo, f"refs/remotes/{copy}") else also).append(copy)''',
        '''            also.append(copy)'''),
    "11-upstream-with-no-record-not-known": (
        '''            known.append(name)''',
        '''            pass'''),
    "12-first-ref-to-merge-from-only": (
        '''    for ref in dict.fromkeys(settings(repo, f"branch.{branch}.merge")):''',
        '''    for ref in settings(repo, f"branch.{branch}.merge")[:1]:'''),
    "13-push-address-not-rewritten": (
        '''fetch_apart(repo, pushed_at(repo, remote) if final else remote, ref,''',
        '''fetch_apart(repo, remote, ref,'''),
    "14-shortest-rewrite-wins": (
        '''        if value and address.startswith(value) and len(value) > len(start):''',
        '''        if value and address.startswith(value) and (not start or len(value) < len(start)):'''),
    # A remote pushed to at another address than it is fetched from
    "15-push-addresses-skipped-when-the-fetch-found-the-branch": (
        '''        addresses, read, failed = pushes_elsewhere(repo, remote, address), 0, 0''',
        '''        addresses, read, failed = ([] if fetched else pushes_elsewhere(repo, remote, address)), 0, 0'''),
    "16-first-push-address-only": (
        '''        addresses, read, failed = pushes_elsewhere(repo, remote, address), 0, 0''',
        '''        addresses, read, failed = pushes_elsewhere(repo, remote, address)[:1], 0, 0'''),
    "17-gone-though-an-address-could-not-be-read": (
        '''        if ref in known and not fetched and not read and not failed:''',
        '''        if ref in known and not fetched and not read:'''),
    "18-gone-though-an-address-holds-it": (
        '''        if ref in known and not fetched and not read and not failed:''',
        '''        if ref in known and not fetched and not failed:'''),
    # Fetches that fail
    "19-no-fetch-alone-after-a-joint-fetch-fails": (
        '''            if len(branches) == 1 or isinstance(e, TimedOut):''',
        '''            if len(branches) >= 1 or isinstance(e, TimedOut):'''),
    "20-timed-out-fetch-made-again-alone": (
        '''            if len(branches) == 1 or isinstance(e, TimedOut):''',
        '''            if len(branches) == 1:'''),
    "21-lost-lock-not-tried-again": (
        '''    missing, left, again = [], list(branches), True''',
        '''    missing, left, again = [], list(branches), False'''),
    "22-lost-lock-tried-without-end": (
        '''            again = False
            continue''',
        '''            continue'''),
    # --since
    "23-since-first-mark-only": (
        '''    for mark in re.finditer(r"[~^:]|@\\{", since):''',
        '''    for mark in list(re.finditer(r"[~^:]|@\\{", since))[:1]:'''),
    # The run's own refs
    "24-process-number-too-large-not-caught": (
        '''        except (ProcessLookupError, OverflowError):''',
        '''        except ProcessLookupError:'''),
    "25-sweep-not-run-by-base": (
        '''    repository(repo)
    sweep(repo)
''',
        '''    repository(repo)
'''),
    "26-ref-in-the-way-not-named": (
        '''        if sha is None and git(repo, "show-ref", "--verify", "--quiet", OWN_REFS)[0] == 0:''',
        '''        if sha is None and git(repo, "show-ref", "--verify", "--quiet", OWN_REFS)[0] == 2:'''),
    # Links among the instruction files
    "27-place-a-link-leads-to-not-compared": (
        '''                places.append(spec(place))''',
        '''                pass'''),
    "28-link-to-a-link-not-followed": (
        '''        paths += new
    paths += [passed''',
        '''        paths += new
        new = []
    paths += [passed'''),
    "29-absolute-link-read-as-inside": (
        '''        if not text.startswith("/"):
            return at, [part''',
        '''        if text:
            return at, [part'''),
    "30-link-read-from-the-top": (
        '''    begun = way(text, [part for part in posixpath.dirname(link).split("/") if part]) if text else None''',
        '''    begun = way(text, []) if text else None'''),
    "31-links-of-the-base-only": (
        '''        for commit in commits:
            for link, text in links_in(repo, commit, new):''',
        '''        for commit in commits[1:]:
            for link, text in links_in(repo, commit, new):'''),
    "32-links-of-the-start-only": (
        '''        for commit in commits:
            for link, text in links_in(repo, commit, new):''',
        '''        for commit in commits[:1]:
            for link, text in links_in(repo, commit, new):'''),
    "33-every-link-of-a-kind-listed": (
        '''        for link, place in links[:SHOWN]:''',
        '''        for link, place in links:'''),
    "34-linked-folder-on-the-way-not-followed": (
        '''        elif mode == "120000" and todo:''',
        '''        elif mode == "120000" and todo and links < 0:'''),
    "35-submodule-on-the-way-not-seen": (
        '''        if mode == "160000":
            # A submodule''',
        '''        if mode == "160000" and not todo:
            # A submodule'''),
    "36-link-to-nothing-said-to-be-compared": (
        '''if way[0] in ("held", "module")))''',
        '''if way[0] in ("held", "module", "nowhere")))'''),
    "37-full-path-into-the-checkout-called-outside": (
        '''        rest = inside(repo, text)''',
        '''        rest = None'''),
    "38-link-followed-as-the-first-commit-alone-holds-it": (
        '''for way in ways if way[0] in''',
        '''for way in ways[:1] if way[0] in'''),
    # What a fifth review found: an address a push goes to, the push settings in every form, an upstream at the
    # addresses pushed to, and the run's own refs
    "39-push-address-read-as-a-fetch-is-rewritten": (
        '''                sha = fetch_apart(repo, url, ref, seconds, address=True, final=True)''',
        '''                sha = fetch_apart(repo, url, ref, seconds, address=True, final=False)'''),
    "40-push-address-not-rewritten-by-pushinsteadof": (
        '''    return aliased(repo, address, "pushinsteadof") or aliased(repo, address, "insteadof") or address''',
        '''    return aliased(repo, address, "insteadof") or address'''),
    "41-push-address-not-rewritten-by-insteadof": (
        '''    return aliased(repo, address, "pushinsteadof") or aliased(repo, address, "insteadof") or address''',
        '''    return aliased(repo, address, "pushinsteadof") or address'''),
    "42-push-setting-by-a-short-name-not-read": (
        '''    forms = {full, f"heads/{branch}", branch} | (''',
        '''    forms = {full} | ('''),
    "43-head-in-a-push-setting-read-on-any-checkout": (
        '''({"HEAD", "@"} if code == 0 and out.strip() == full else set())''',
        '''{"HEAD", "@"}'''),
    "44-first-push-setting-only": (
        '''        names += [place for place in places if place and place != branch and valid_branch(place)]
    return list(''',
        '''        names += [place for place in places if place and place != branch and valid_branch(place)]
        if names:
            break
    return list('''),
    "45-place-outside-refs-heads-asked-as-a-branch": (
        '''else None if dst.startswith("refs/") or dst in ("HEAD", "@") else dst''',
        '''else dst'''),
    "46-push-setting-that-cannot-be-read-passed-over": (
        '''            unread.append(value)
            continue''',
        '''            continue'''),
    "47-address-that-is-the-branch-own-remote-not-asked": (
        '''    if named and named != "." and named not in remotes and (named,''',
        '''    named = setting(repo, f"branch.{branch}.pushRemote") or setting(repo, "remote.pushDefault")
    if named and named != "." and named not in remotes and (named,'''),
    "48-address-read-twice-when-it-is-the-upstream": (
        '''and named not in remotes and (named, f"refs/heads/{branch}") not in [place[:2] for place in apart]:''',
        '''and named not in remotes:'''),
    "49-upstream-with-no-copy-not-read-where-pushes-go": (
        '''        read, failed = elsewhere(remote, ref, label, sha is not None, address) if upstream else (0, 0)''',
        '''        read, failed = 0, 0'''),
    "50-upstream-gone-though-an-address-pushed-to-has-it": (
        '''        if upstream and sha is None and not read and not failed:''',
        '''        if upstream and sha is None:'''),
    "51-upstream-at-an-address-not-read-where-a-push-goes": (
        '''    if address:
        return [url for url in [pushed_at(repo, remote)] if url != (aliased(repo, remote, "insteadof") or remote)]''',
        '''    if address:
        return []'''),
    "52-ref-that-no-run-made-swept": (
        '''        if not made_by:   # a run names its ref in that one way, so no run made this one
            continue''',
        '''        if not made_by:   # a run names its ref in that one way, so no run made this one
            git(repo, "update-ref", "-d", ref)
            continue'''),
    "53-ref-to-merge-from-set-twice-read-twice": (
        '''    for ref in dict.fromkeys(settings(repo, f"branch.{branch}.merge")):''',
        '''    for ref in settings(repo, f"branch.{branch}.merge"):'''),
    "54-copy-gone-when-asked-for-alone-not-noticed": (
        '''                missing, got = missing + gone, got + came''',
        '''                missing, got = missing, got + came'''),
    "55-second-url-of-a-remote-not-read": (
        '''git(repo, "remote", "get-url", remote)''',
        '''git(repo, "remote", "get-url", "--all", remote)'''),
    "56-upstream-of-several-not-named": (
        '''    several = len(set(settings(repo, f"branch.{branch}.merge"))) > 1''',
        '''    several = False'''),
    # Arguments
    "57-dash-hint-dropped": (
        '''            raise Failed(f"usage: unknown argument {word}" + dash.format(word))''',
        '''            raise Failed(f"usage: unknown argument {word}")'''),
    # What a sixth review found: a linked folder on a link's way, a way that cannot be read, a place written
    # heads/<name>, a remote that cannot be fetched from and is pushed to elsewhere, and behaviours that no case held
    "58-linked-folder-on-the-way-not-compared": (
        '''    paths += [passed for passed in dict.fromkeys(spec(passed) for _, passed in through) if passed not in paths]
''',
        ''''''),
    "59-full-path-in-a-link-walked-as-text": (
        '''        rest = inside(repo, text)''',
        '''        rest = inside(repo, text)
        rest = rest and posixpath.normpath(rest)'''),
    "60-dotdot-after-a-name-in-a-path-given-taken-as-text": (
        '''    if ".." in path.split("/")[1:] and path.split("/")[0] != "..":''',
        '''    if False:'''),
    "61-place-written-heads-asked-under-one-name": (
        '''        places = [name[len("heads/"):], name] if name and name.startswith("heads/") and not dst.startswith("refs/") else [name]''',
        '''        places = [name]'''),
    "62-folder-that-cannot-be-listed-read-as-empty": (
        '''            raise Failed(f"git could not list {plain(folder) or 'the top'} in {commit[:12]} of {repo}: {words(repo, err, 'command')}")''',
        '''            out = ""'''),
    "63-link-on-the-way-that-cannot-be-read-leads-nowhere": (
        '''                raise Failed(f"git could not read the link {plain(path)} in {commit[:12]} of {repo}: {words(repo, err, 'command')}")''',
        '''                more = ""'''),
    "64-remote-that-cannot-be-fetched-not-read-where-pushed-to": (
        '''            elsewhere(remote, f"refs/heads/{ref[len(remote) + 1:]}", ref, None)
''',
        ''''''),
    "65-upstream-that-cannot-be-fetched-not-read-where-pushed-to": (
        '''                elsewhere(remote, ref, label, None, address)''',
        '''                pass'''),
    "66-unreadable-push-setting-of-another-branch-counted": (
        '''            if re.split(r"[~^]|@\\{", src, maxsplit=1)[0] in forms | {""}:''',
        '''            if True:'''),
    "67-second-link-on-one-way-not-followed": (
        '''            if links > LINKS:''',
        '''            if links > 1:'''),
    "68-fortieth-link-on-one-way-not-followed": (
        '''            if links > LINKS:''',
        '''            if links >= LINKS:'''),
    "69-way-with-too-many-links-said-to-lead-nowhere": (
        '''                return "endless", None''',
        '''                return "nowhere", "/".join([path] + todo)'''),
    "70-empty-and-dot-parts-of-a-link-kept": (
        '''            return at, [part for part in text.split("/") if part not in ("", ".")]''',
        '''            return at, text.split("/")'''),
    "71-file-where-a-folder-is-wanted-held": (
        '''        elif mode is None or todo:''',
        '''        elif mode is None:'''),
    "72-settings-the-caller-passes-in-the-environment-dropped": (
        '''        n = int(n) if n.isdigit() else 0''',
        '''        n = 0'''),
    "73-rewritten-form-of-an-address-not-hidden": (
        '''    forms = [address, aliased(repo, address, "insteadof") or address]''',
        '''    forms = [address]'''),
    # One for each fix of the seventh review round
    "74-setting-that-keeps-a-push-from-a-ref-taken-for-one-that-cannot-be-read": (
        '''        if not src or src.startswith("^"):   # every''',
        '''        if not src:   # every'''),
    "75-what-git-said-printed-though-an-address-holds-a-password": (
        '''*@", out):''',
        '''*@", ""):'''),
    "76-password-with-a-space-in-it-not-seen": (
        '''    if re.search(r"://[^/\\x00\\n]*:[^\\x00\\n]*@|''',
        '''    if re.search(r"://[^/\\s\\x00]*:[^\\s\\x00]*@|'''),
    "77-what-git-said-printed-where-the-settings-cannot-be-listed": (
        '''    if code != 0:
        return "what git said is not printed: the settings git reads for this repository could not be listed, so whether an address in them holds a password is not known"
''',
        ''''''),
    "78-what-git-said-changed-before-the-script-reads-it": (
        '''    return p.returncode, err


def words(''',
        '''    return p.returncode, re.sub(r"[^/\\s@]+@", "", err)


def words('''),
    "79-address-fetched-from-that-failed-said-not-to-hold-the-branch": (
        '''if fetched is not False else''',
        '''if fetched else'''),
    "80-way-that-goes-on-past-a-name-the-commit-lacks-said-to-lead-nowhere": (
        '''        if mode is None and ".." in todo:''',
        '''        if False:'''),
    "81-only-a-dot-dot-right-after-a-submodule-steps-over-it": (
        '''            while depth and n < len(todo):''',
        '''            while depth and n < 1:'''),
    "82-submodule-with-a-dot-dot-after-it-not-stepped-over": (
        '''            if not depth:
                todo = todo[n:]
                continue
            return "module", path, "/".join(todo)''',
        '''            return "module", path, "/".join(todo)'''),
    "83-password-with-a-slash-in-it-not-seen": (
        '''*:[^\\x00\\n]*@|(?i''',
        '''*:[^/\\x00\\n]*@|(?i'''),
    "84-no-note-of-where-a-link-leads-on-the-base": (
        '''    for link, old, new in moved:''',
        '''    for link, old, new in moved[:0]:'''),
    "85-link-that-one-commit-holds-as-no-link-not-said-to-lead-elsewhere": (
        '''for link, at in ends.items() if at.get(commits[0]) != at.get(commits[1])]''',
        '''for link, at in ends.items() if len(at) == 2 and at.get(commits[0]) != at.get(commits[1])]'''),
    "86-unreadable-setting-counts-only-for-the-full-and-the-short-name": (
        '''[0] in forms | {""}:''',
        '''[0] in {full, branch, ""}:'''),
    "87-link-passed-on-a-way-that-ends-in-a-submodule-or-outside-not-compared": (
        '''                    through += [(link, passed) for passed in dict.fromkeys(via) if (link, passed) not in through]''',
        '''                    through += [(link, passed) for passed in dict.fromkeys(via) if (link, passed) not in through and led[0] not in ("module", "outside")]'''),
    "88-link-passed-in-both-commits-named-twice": (
        '''                    through += [(link, passed) for passed in dict.fromkeys(via) if (link, passed) not in through]''',
        '''                    through += [(link, passed) for passed in via]'''),
    "89-place-given-in-full-as-refs-heads-heads-name-asked-as-name-too": (
        '''if name and name.startswith("heads/") and not dst.startswith("refs/") else [name]''',
        '''if name and name.startswith("heads/") else [name]'''),
    # One for each fix of the eighth review round
    "90-rest-of-a-way-into-a-submodule-dropped": (
        '''            return "module", path, "/".join(todo)''',
        '''            return "module", path, ""'''),
    "91-rest-of-a-way-that-leaves-the-repository-dropped": (
        '''                return "outside", None, "/".join([".."] + todo)''',
        '''                return "outside", None, ""'''),
    "92-full-path-a-link-holds-outside-the-checkout-dropped": (
        '''        return ("outside", None, text) if text else''',
        '''        return ("outside", None, "") if text else'''),
    "93-full-path-a-folder-on-the-way-holds-outside-the-checkout-dropped": (
        '''                return ("outside", None, posixpath.join(more, *todo)) if more else''',
        '''                return ("outside", None, "") if more else'''),
    "94-link-that-leads-elsewhere-with-no-file-differing-is-exit-0": (
        '''    if moved and not differ:''',
        '''    if False:'''),
    "95-name-before-the-host-of-an-http-address-not-seen": (
        '''|(?i:https?)://[^\\x00\\n]*@|''',
        '''|'''),
    "96-colon-written-percent-3a-not-seen": (
        '''|://[^/\\x00\\n]*%3[Aa][^\\x00\\n]*@", out):''',
        '''", out):'''),
    "97-links-that-lead-elsewhere-past-the-twentieth-get-no-note": (
        '''    for link, old, new in moved:''',
        '''    for link, old, new in moved[:SHOWN]:'''),
    "98-gits-words-printed-for-an-upstream-read-by-its-own-name-at-a-named-remote": (
        '''if address else words(repo, err)''',
        '''if address else first_line(err)'''),
    "99-link-that-only-the-base-holds-not-said-to-lead-elsewhere": (
        '''for link, at in ends.items() if at.get(commits[0]) != at.get(commits[1])]''',
        '''for link, at in ends.items() if commits[0] in at and at.get(commits[0]) != at.get(commits[1])]'''),
    "100-way-through-more-than-forty-links-said-in-other-words": (
        '''"endless": f"leads through more than {LINKS} links",''',
        '''"endless": "leads round in a ring",'''),
    # One for each fix of the ninth review round
    "101-link-that-could-not-be-followed-read-as-nothing-changed": (
        '''    if absent or past:''',
        '''    if absent:'''),
    "102-link-listed-as-going-on-past-a-name-neither-commit-holds-where-the-commits-differ": (
        ''' and all(ends[link].get(commit) == on_past[0] for commit in commits):''',
        ''':'''),
    "103-path-in-neither-commit-beside-a-link-that-leads-elsewhere-is-exit-3": (
        '''    if moved and not differ:   # as when''',
        '''    if moved and not differ and not absent:   # as when'''),
    "104-no-note-for-a-link-that-could-not-be-followed": (
        '''    for link, name, rest in past:''',
        '''    for link, name, rest in past[:0]:'''),
    "105-gits-words-for-a-link-that-cannot-be-read-printed-as-they-are": (
        '''raise Failed(f"git could not read the link {plain(name)} in {commit[:12]} of {repo}: {words(repo, err, 'command')}")''',
        '''raise Failed(f"git could not read the link {plain(name)} in {commit[:12]} of {repo}: {first_line(err)}")'''),
    "106-gits-words-for-a-link-on-the-way-that-cannot-be-read-printed-as-they-are": (
        '''raise Failed(f"git could not read the link {plain(path)} in {commit[:12]} of {repo}: {words(repo, err, 'command')}")''',
        '''raise Failed(f"git could not read the link {plain(path)} in {commit[:12]} of {repo}: {first_line(err)}")'''),
    "107-line-of-gits-that-holds-a-token-in-an-address-printed": (
        '''    if re.search(r"(?i:https?|ftps?)://[^\\s'\\"]*@", line):''',
        '''    if False:'''),
    "108-name-with-a-slash-in-it-before-the-host-of-an-http-address-not-seen": (
        '''|(?i:https?)://[^\\x00\\n]*@|''',
        '''|(?i:https?)://[^/\\x00\\n]*@|'''),
    "109-git-may-ask-at-a-terminal": (
        '''"GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "LC_ALL": "C"})''',
        '''"GIT_OPTIONAL_LOCKS": "0", "LC_ALL": "C"})'''),
    "110-gits-words-printed-as-they-are-where-a-folder-is-no-repository": (
        '''{spoken(err)}")   # no settings''',
        '''{first_line(err)}")   # no settings'''),
    "111-line-of-gits-that-quotes-a-credential-helper-printed": (
        '''    if "credential helper '" in line:''',
        '''    if False:'''),
    "112-name-a-way-goes-on-past-named-without-its-folder": (
        '''            return "past", path, "/".join(todo)''',
        '''            return "past", part, "/".join(todo)'''),
}


def write(root, out, name, script):
    tree = f"{out}/{name}"
    os.makedirs(f"{tree}/skills/catch-up"); os.makedirs(f"{tree}/tests/catch-up")
    with open(f"{tree}/{SCRIPT}", "w") as f:
        f.write(script)
    for file in COPIED:
        shutil.copy(f"{root}/{file}", f"{tree}/{file}")
    return tree


def started_by(pid):
    """The processes PID started, and theirs in turn, as ps lists them now."""
    try:
        out = subprocess.run(["ps", "-A", "-o", "pid=", "-o", "ppid="], stdin=subprocess.DEVNULL, capture_output=True, text=True).stdout
    except OSError:
        return []
    children = {}
    for line in out.split("\n"):
        pair = line.split()
        if len(pair) == 2 and pair[0].isdigit() and pair[1].isdigit():
            children.setdefault(int(pair[1]), []).append(int(pair[0]))
    found, todo = [], [pid]
    while todo:
        new = children.get(todo.pop(), [])
        found += new
        todo += new
    return found


def stop(pid, how):
    try:
        how(pid, signal.SIGKILL)
    except OSError:   # it ended by itself
        pass


def halt(p):
    """Stop one suite with every process it started. The script starts each fetch in a group of its own, which a
    signal to the suite's group does not reach. So the suite is held where it is, what it started is listed, and each
    of those is stopped by its number."""
    try:
        os.killpg(p.pid, signal.SIGSTOP)
    except OSError:
        pass
    started = started_by(p.pid)
    stop(p.pid, os.killpg)
    # Each is then stopped by its number as well, the ones of the group included. One of those that has ended by now
    # and been waited for could have its number given to another process in the moment between: that was not seen
    # to happen, and the suite itself is not waited for until after this.
    for pid in [p.pid] + started:
        stop(pid, os.kill)


IN_FLIGHT, STARTING, STOPPED = set(), threading.Lock(), []   # the suites that are running; held while one starts; filled when the run is stopped
STOPS = (signal.SIGTERM, signal.SIGINT, signal.SIGHUP)


def stopped(signum, _):
    """The run itself is stopped: no further suite starts, and the ones in flight are stopped with what they started.
    A handler runs in the main thread, on top of whatever that was doing. A second signal would run this again on top
    of itself and wait for ever for the lock it holds, with suites held where they are, so further signals are
    ignored first. The exit names the first signal handled, which of several that wait together is the one with the
    lowest number, and not the one that came first."""
    for other in STOPS:
        signal.signal(other, signal.SIG_IGN)
    with STARTING:
        STOPPED.append(signum)
        for p in list(IN_FLIGHT):
            halt(p)
    sys.stdout.flush()
    os._exit(128 + signum)   # the threads that wait on those suites are not waited for


def run(tree, seconds):
    """(what happened, the suite's last line) for the suite of one tree."""
    os.makedirs(f"{tree}/tmp")
    with open(f"{tree}/suite.out", "w") as log:
        with STARTING:
            if STOPPED:
                return "STOPPED", "the run was stopped before this suite began"
            # Its own process group, so that what it started is stopped with it.
            p = subprocess.Popen(["bash", f"{tree}/tests/catch-up/test-catch-up-check.sh"], stdin=subprocess.DEVNULL, stdout=log,
                                 stderr=subprocess.STDOUT, start_new_session=True,
                                 env={**os.environ, "TMPDIR": f"{tree}/tmp", "PYTHONDONTWRITEBYTECODE": "1"})
            IN_FLIGHT.add(p)
        try:
            code = p.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            halt(p)
            p.wait()
            return "HUNG", f"no answer in {seconds} seconds"
        finally:
            IN_FLIGHT.discard(p)
    with open(f"{tree}/suite.out", errors="replace") as f:
        last = (f.read().strip().split("\n") or [""])[-1]
    counted = re.fullmatch(r"(\d+) passed, (\d+) failed", last)
    # A suite in which no case passed was not run on the change: it broke before its first case, or it tests nothing.
    if not counted or (code == 0) != (counted.group(2) == "0") or counted.group(1) == "0":
        return "BROKEN", f"exit {code}, last line: {last[:200]}"
    return ("PASSED" if code == 0 else "FAILED"), last


def at_least_one(text):
    if not re.fullmatch(r"[1-9]\d{0,5}", text):
        raise argparse.ArgumentTypeError(f"{text} is not a whole number from 1 up")
    return int(text)


def main(args):
    parser = argparse.ArgumentParser(prog="mutate-catch-up-check.py", usage=__doc__.strip().split("Usage: ")[-1], add_help=False)
    parser.add_argument("root", metavar="WORKTREE"); parser.add_argument("out", metavar="OUT")
    parser.add_argument("--run", type=at_least_one, default=0)
    parser.add_argument("--suite-seconds", type=at_least_one, default=1800)
    given = parser.parse_args(args)   # exit 2 with the usage line when they are wrong
    root, out, jobs = given.root, given.out, given.run
    absent = [file for file in (SCRIPT, *COPIED) if not os.path.isfile(f"{root}/{file}")]
    if absent:
        print(f"mutate-catch-up-check: {root} has no {', '.join(absent)}. WORKTREE is a checkout of this repository", file=sys.stderr)
        return 2
    with open(f"{root}/{SCRIPT}") as f:
        script = f.read()
    for name, (old, _) in MUTATIONS.items():
        if script.count(old) != 1:
            print(f"mutate-catch-up-check: the line that {name} changes is in the script {script.count(old)} times, and not once: "
                  "the mutation no longer applies as it is written", file=sys.stderr)
            return 2
    names = ([UNCHANGED] if jobs else []) + list(MUTATIONS)
    taken = [name for name in names if os.path.lexists(f"{out}/{name}")]
    if taken:
        print(f"mutate-catch-up-check: {out} already holds {', '.join(taken)}. Nothing is overwritten: give an OUT that holds none of them",
              file=sys.stderr)
        return 2
    trees = {name: write(root, out, name, script if name == UNCHANGED else script.replace(*MUTATIONS[name])) for name in names}
    if not jobs:
        print("\n".join(trees.values()))
        return 0
    wrong = 0
    for other in STOPS:
        if other != signal.SIGHUP or signal.getsignal(other) != signal.SIG_IGN:   # nohup: the caller wants a run that outlives its terminal
            signal.signal(other, stopped)
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as pool:
        for name, (what, last) in zip(names, pool.map(lambda tree: run(tree, given.suite_seconds), trees.values())):
            if name == UNCHANGED:
                good, word = what == "PASSED", {"PASSED": "PASSES", "FAILED": "FAILS"}.get(what, what)
            else:
                good, word = what == "FAILED", {"PASSED": "MISSED", "FAILED": "CAUGHT"}.get(what, what)
            wrong += not good
            print(f"{word}\t{name}\t{last}", flush=True)
    if wrong:
        print(f"VERDICT: {wrong} of {len(names)} tree(s) did not answer as they must")
        return 1
    print(f"VERDICT: the unchanged suite passes, and all {len(MUTATIONS)} mutations are caught")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
