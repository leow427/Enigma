#!/usr/bin/env python3
"""Warns when the bundled search lists have not been checked against their sources for 60 days.

Usage: python3 -I scripts/check-search-lists-age.py [--manifest <path>] [--pins <path>] [--today YYYY-MM-DD]

Reads `checked` from scripts/search-list-pins.json, the day `update-search-lists.py --update-pins`
last asked for each list's newest commit, and `generated` from
Enigma/Resources/SearchData/manifest.json. Rebuilding from the same old commits doesn't reset the
warning, and a list whose authors have added nothing new isn't one. It only warns, and always
exits 0, so `scripts/release.sh` never stops on it. Standard library only.
"""

import argparse
import datetime
import json
import sys
from pathlib import Path

REPOSITORY_ROOT = Path(__file__).resolve().parents[1]
MANIFEST = REPOSITORY_ROOT / "Enigma" / "Resources" / "SearchData" / "manifest.json"
PINS = REPOSITORY_ROOT / "scripts" / "search-list-pins.json"
MAXIMUM_AGE_DAYS = 60
COMMAND = "scripts/update-search-lists.py --update-pins"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--manifest", default=str(MANIFEST))
    parser.add_argument("--pins", default=str(PINS))
    parser.add_argument("--today", help="the date to compare with (default: today)")
    arguments = parser.parse_args(argv)
    try:
        today = datetime.date.fromisoformat(arguments.today) if arguments.today else datetime.date.today()
        checked = datetime.date.fromisoformat(json.loads(Path(arguments.pins).read_text())["checked"])
        generated = datetime.date.fromisoformat(json.loads(Path(arguments.manifest).read_text())["generated"])
    except (OSError, ValueError, KeyError, TypeError) as error:
        print(f"warning: can't tell how old the search lists are ({error}). Run {COMMAND} before releasing.")
        return 0
    age = (today - min(checked, generated)).days
    if age > MAXIMUM_AGE_DAYS:
        print(f"warning: the search lists were last checked for newer versions {age} days ago. "
              f"Run {COMMAND} before releasing.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
