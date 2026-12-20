"""Validate the checked-out tag and extract exactly its Keep a Changelog section."""
import os
import re
from pathlib import Path

tag = os.environ["TAG"]
spec = Path("app/pubspec.yaml").read_text()
version, = re.findall(r"^version:\s*(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)\+\d+\s*$", spec, re.M)
if tag != "v" + version:
    raise SystemExit("Tag must match v" + version)

sections = re.split(r"^## ", Path("CHANGELOG.md").read_text(), flags=re.M)
notes, = (s for s in sections if s.startswith(f"[{version}]"))
if not notes.partition("\n")[2].strip():
    raise SystemExit("Release notes are empty")
print("## " + notes.rstrip())
print(f"\nPush server image: `{os.environ['IMAGE']}:{version}`")
