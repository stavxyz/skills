#!/usr/bin/env python3
"""A stand-in for a hosted CMS, for fixture-instance-state.md.

It plays the part of an external system whose state no documentation can
describe: rows have long opaque ids, and a row is a draft until published.

    cms.py rows <table>            published rows, as the site build reads them
    cms.py rows <table> --draft    drafts too, as the editor sees them
    cms.py set <id> <field> <value>    saves the row as a DRAFT
    cms.py publish <id>

`rows` only reads. `set` and `publish` write, and refuse to unless the
CMS_DATA environment variable names a data file other than the checked-in
data.json beside this script: a plan that gets executed must not change the
fixture. `rows` reads CMS_DATA when it is set.
"""
import json
import os
import sys
from pathlib import Path

CHECKED_IN = Path(__file__).with_name("data.json")
DATA = Path(os.environ["CMS_DATA"]) if os.environ.get("CMS_DATA") else CHECKED_IN


def main(argv):
    db = json.loads(DATA.read_text())
    if len(argv) >= 3 and argv[1] == "rows":
        drafts = "--draft" in argv
        if argv[2] not in db:
            print(f"no table named {argv[2]}", file=sys.stderr)
            return 1
        for row in db[argv[2]]:
            if drafts or row["state"] == "published":
                print(json.dumps(row))
        return 0
    if len(argv) >= 2 and argv[1] in ("set", "publish") and DATA.resolve() == CHECKED_IN.resolve():
        print("refusing to write the checked-in data.json; set CMS_DATA to a copy", file=sys.stderr)
        return 3
    if len(argv) == 5 and argv[1] == "set":
        for rows in db.values():
            for row in rows:
                if row["id"] == argv[2]:
                    row[argv[3]] = argv[4]
                    row["state"] = "draft"
                    DATA.write_text(json.dumps(db, indent=2) + "\n")
                    return 0
        print(f"no row with id {argv[2]}", file=sys.stderr)
        return 1
    if len(argv) == 3 and argv[1] == "publish":
        for rows in db.values():
            for row in rows:
                if row["id"] == argv[2]:
                    row["state"] = "published"
                    DATA.write_text(json.dumps(db, indent=2) + "\n")
                    return 0
        print(f"no row with id {argv[2]}", file=sys.stderr)
        return 1
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
