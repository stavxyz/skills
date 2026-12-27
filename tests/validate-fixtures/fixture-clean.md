---
type: spec
---

# Clean fixture — synthetic test for /validate

**Status:** Synthetic test fixture for /validate prompt regression.
**Date:** 2026-05-08

## Goal

This fixture is a minimal, accurate spec used to confirm that /validate produces few/no findings on a clean input. It references real files in this repository and proposes no changes.

## Architecture

The existing checker `skills/validate/check-citations.py` defines a function `citations` that returns every citation found in a document outside fenced code blocks. This fixture acknowledges the function exists at that path and proposes no changes to it.

## Components

- `skills/validate/check-citations.py`: already contains `citations`. No changes proposed.
- `tests/validate/test-citations.sh`: sets a `CHECKER` variable to that script's path near the top of the file. No changes proposed.

## Out of scope

This fixture deliberately makes no design proposals. Its purpose is to be a no-op input that should produce zero net-negative findings and ideally zero Critical/Important findings overall. A few Low-severity advisories from the SOLID reviewer are acceptable (the spec's narrowness is itself reviewable).
