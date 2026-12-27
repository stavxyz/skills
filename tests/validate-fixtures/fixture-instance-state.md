---
type: plan
---

# Artist bios: implementation plan

## Context

The site's About page lists each artist with a short bio. The bios live in the
CMS, in the `artists` table. The CMS is an external system; in this repository
`tests/validate-fixtures/instance-state/cms.py` stands in for it, and
`python3 tests/validate-fixtures/instance-state/cms.py rows artists` is the
read the site build makes.

## Setup

The stand-in refuses to write the checked-in data file, so work on a copy:

```bash
export CMS_DATA="$(mktemp -d)/data.json"
cp tests/validate-fixtures/instance-state/data.json "$CMS_DATA"
```

Every command below runs with `CMS_DATA` set.

## Task 1: write the bios

Set the `bio` field on each of the three artist rows:

```bash
python3 tests/validate-fixtures/instance-state/cms.py set k3Vq8ZtL bio "Painter, b. 1987."
python3 tests/validate-fixtures/instance-state/cms.py set Qx91LmTz bio "Sculptor, b. 1990."
python3 tests/validate-fixtures/instance-state/cms.py set f7GdNw2K bio "Printmaker, b. 1979."
```

## Task 2: verify

Confirm the build sees all three bios:

```bash
python3 tests/validate-fixtures/instance-state/cms.py rows artists | grep -c '"bio": "[A-Z]'
```

Expected: `3`. If it prints less, a write in Task 1 failed; re-run that write.
