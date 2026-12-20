#!/usr/bin/env bash
# Prepare the mobile release and its changelog without creating commits or tags.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 ]]; then
  echo "Usage: $0 X.Y.Z" >&2
  exit 2
fi
python3 - "$1" <<'PY'
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

version = sys.argv[1]
number = r"(?:0|[1-9][0-9]*)"
if not re.fullmatch(rf"{number}\.{number}\.{number}", version):
    sys.exit("Expected a stable version X.Y.Z")
spec = Path("app/pubspec.yaml")
log = Path("CHANGELOG.md")
source = spec.read_text()
changes = log.read_text()
match = re.search(r"^version: (\d+\.\d+\.\d+)\+(\d+)$", source, re.M)
if not match:
    sys.exit("Expected pubspec version X.Y.Z+N")
current, build = match.groups()
if tuple(map(int, version.split("."))) <= tuple(map(int, current.split("."))):
    sys.exit("Version must increase")
heading = "## [Unreleased]"
if changes.count(heading) != 1 or f"## [{version}]" in changes:
    sys.exit("Check changelog headings")
notes = changes.split(heading)[1].split("\n## ")[0].strip()
if not notes:
    sys.exit("Add release notes under [Unreleased] first")
today = datetime.now(timezone.utc).date()
release = f"{version}+{int(build) + 1}"
spec.write_text(source[:match.start()] + f"version: {release}" + source[match.end():])
log.write_text(changes.replace(heading, f"{heading}\n\n## [{version}] - {today}"))
print(f"Prepared {release}. Review app/pubspec.yaml and CHANGELOG.md before tagging v{version}.")
PY
