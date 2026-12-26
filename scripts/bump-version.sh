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
logs = [Path("CHANGELOG.md"), Path("CHANGELOG.de.md")]
source = spec.read_text()
match = re.search(r"^version: (\d+\.\d+\.\d+)\+(\d+)$", source, re.M)
if not match:
    sys.exit("Expected pubspec version X.Y.Z+N")
current, build = match.groups()
if tuple(map(int, version.split("."))) <= tuple(map(int, current.split("."))):
    sys.exit("Version must increase")
heading = "## [Unreleased]"
texts = {}
for log in logs:
    changes = texts[log] = log.read_text()
    if changes.count(heading) != 1 or f"## [{version}]" in changes:
        sys.exit(f"Check changelog headings in {log}")
    if not changes.split(heading)[1].split("\n## ")[0].strip():
        sys.exit(f"Add release notes under [Unreleased] in {log} first")
today = datetime.now(timezone.utc).date()
release = f"{version}+{int(build) + 1}"
spec.write_text(source[:match.start()] + f"version: {release}" + source[match.end():])
for log, changes in texts.items():
    log.write_text(changes.replace(heading, f"{heading}\n\n## [{version}] - {today}"))
print(f"Prepared {release}. Review app/pubspec.yaml and both changelogs before tagging v{version}.")
PY
