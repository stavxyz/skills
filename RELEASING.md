# Releasing

This repo is both a Claude Code **plugin** (`stavxyz`) and the **marketplace**
(`skills`) that serves it. Users install with:

```text
/plugin marketplace add stavxyz/skills
/plugin install stavxyz@skills
```

## The one rule: bump the version on every skill content change

**Any change to `skills/` content requires a patch version bump.** Bump these
two in lockstep:

- `.claude-plugin/plugin.json` → `"version"`
- `.claude-plugin/marketplace.json` → `metadata.version`

Use a **patch** bump (`0.1.1 → 0.1.2`) for content changes. Reserve minor/major
for larger shifts (new skills, breaking changes to a skill's interface).

### Why this matters

Claude Code caches each installed plugin under a **version-stamped** path:

```text
~/.claude/plugins/cache/skills/stavxyz/<version>/
```

If `skills/` content changes but the version string does **not**, users who run
`/plugin marketplace update skills` + `/plugin update` can keep serving the
cached (stale) content — the cache isn't reliably invalidated when the version
is unchanged. This is a known Claude Code behavior, tracked in
[#46081](https://github.com/anthropics/claude-code/issues/46081),
[#14061](https://github.com/anthropics/claude-code/issues/14061), and
[#17361](https://github.com/anthropics/claude-code/issues/17361).

Bumping the patch version changes the cache path, which forces a clean fetch.

> Note: PRs #1–#3 all shipped under `0.1.0`. `0.1.1` is the first bump; anyone
> who installed earlier likely has stale content until they update against a
> bumped version.

## Release checklist

1. Land the content change (e.g. an edit to a `skills/**/SKILL.md`).
2. Bump `plugin.json` **and** `marketplace.json` to the next patch.
3. Commit, push, open a PR (never push to `main` directly).
4. After merge, tell users to update:
   ```text
   /plugin marketplace update skills
   /plugin update
   ```
   Optionally `/reload-plugins` to pick it up live in the current session (no
   restart needed). Manual/symlink installers (see the README) just `git pull`.

## The pre-push guard

`.githooks/pre-push` enforces the rule locally. When `skills/` content changed
(relative to `origin/main`, falling back to local `main`) it blocks the push
unless **both** of these hold:

1. the plugin version was bumped (differs from the base commit's), and
2. `plugin.json` `version` and `marketplace.json` `metadata.version` agree.

What it judges is the commit each pushed ref names: git gives the hook one line
for each ref it sends, and the commit that ref names is judged once, whichever
branch is checked out, as long as that checkout holds `.githooks/pre-push` (git
finds no hook in one that does not). Both versions are read from that commit,
so a bump that is not committed does not count. A push that sends nothing,
because everything is up to date, gives the hook no line, and the hook judges
nothing. Run by hand with no arguments and nothing on its standard input, the
hook judges the commit `HEAD` names.

On every push that sends a commit, whatever changed, it also runs
`python3 .claude/skills/develop-skill/check-skills.py check` on a copy of each
such commit, made in a temporary folder that the hook removes when it
ends. It blocks the push when that prints a `FAIL` line, and when the check
gives no answer (it cannot read the repository, `python3` is missing, or it
stops with an error): a skill's frontmatter, its bundled scripts and their
tests, and the places the README and the two manifests have to name it. Its
`note` lines are printed and do not block, under a line that names the commit
where a push sends more than one. A push that only deletes branches, or sends
only a tag on a file or on a folder, sends no commit and is let through. When a
commit does not hold the checker, the
hook prints one line that says the conventions were not checked, and goes on
to the versions. `README.md` ("Developing a skill in this repository") says
what the checker covers, and `/develop-skill` is the skill that walks a session
through the rest.

Enable it once per clone:

```bash
git config core.hooksPath .githooks
```

Bypass intentionally (e.g. a docs-only change you've decided not to version)
with `git push --no-verify`.

**Known limits.** The guard is a best-effort *local* backstop, not server-side
enforcement (this repo intentionally has no CI):

- It only runs after you set `core.hooksPath` above, and `--no-verify` skips it.
  Edits made through the GitHub web UI never see it.
- It judges the commit each pushed ref names, and not the files in the
  checkout, so work that is not committed does not count. The commits between
  the base and that commit are not judged one by one.
- The checker that judges a commit is that commit's own copy of
  `check-skills.py`, which also runs that commit's
  `tests/skill-bodies/test-no-positional-tokens.sh`, and both run as you. So
  pushing a branch runs code from that branch, whether or not it is checked
  out: read a branch someone else wrote before you push it on. A commit that
  changes the checker is judged by the changed one.
- On a fresh clone with no `origin/main` or `main` ref there is no version to
  compare, so only the conventions check runs, and it can still block. The
  same holds for a commit that has no commit in common with that ref (an
  orphan branch such as `gh-pages`, or `refs/notes/commits`), and the hook
  prints a line that says so.

The real backstop remains PR review — keep an eye on the version bump there.
