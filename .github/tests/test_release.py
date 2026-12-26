"""Exercise release preparation in isolated directories without signing or publishing."""
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / ".github/scripts"


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "app").mkdir()
        (self.root / "scripts").mkdir()
        self.spec = self.root / "app/pubspec.yaml"
        self.spec.write_text("version: 1.0.0+9\n")
        self.log = self.root / "CHANGELOG.md"
        self.log.write_text("## [Unreleased]\n\n### Fixed\n\n- New fix\n\n## [1.0.0]\n\n- Older\n")
        self.german = self.root / "CHANGELOG.de.md"
        self.german.write_text("## [Unreleased]\n\n### Behoben\n\n- Neue Korrektur\n\n## [1.0.0]\n\n- Älter\n")
        self.bump = self.root / "scripts/bump-version.sh"
        shutil.copy(ROOT / "scripts/bump-version.sh", self.bump)

    def invoke(self, *args, **env):
        return subprocess.run(
            args, cwd=self.root, env={**os.environ, "IMAGE": "example.invalid/push", **env},
            capture_output=True, text=True, check=False,
        )

    def test_bump_and_extract_only_matching_notes(self):
        result = self.invoke("bash", self.bump, "1.1.0")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.spec.read_text(), "version: 1.1.0+10\n")
        self.assertRegex(self.german.read_text(), r"## \[1\.1\.0\] - [0-9-]+\n\n### Behoben")
        notes = SCRIPTS / "release-notes.py"
        self.assertNotEqual(self.invoke(sys.executable, notes, TAG="v1.0.0").returncode, 0)
        result = self.invoke(sys.executable, notes, TAG="v1.1.0")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("New fix", result.stdout)
        self.assertNotIn("Older", result.stdout)
        self.assertNotEqual(self.invoke("bash", self.bump, "1.2.0").returncode, 0)

    def test_reject_invalid_or_old_versions_without_writing(self):
        before = self.log.read_text()
        for version in ("1.0.0", "0.9.9", "2.0.0+4", "v2.0.0", "01.2.3"):
            self.assertNotEqual(self.invoke("bash", self.bump, version).returncode, 0)
        self.assertEqual(self.spec.read_text(), "version: 1.0.0+9\n")
        self.assertEqual(self.log.read_text(), before)

    def test_reject_missing_german_notes_without_writing(self):
        self.german.write_text("## [Unreleased]\n\n## [1.0.0]\n\n- Älter\n")
        before = self.log.read_text()
        self.assertNotEqual(self.invoke("bash", self.bump, "1.1.0").returncode, 0)
        self.assertEqual(self.spec.read_text(), "version: 1.0.0+9\n")
        self.assertEqual(self.log.read_text(), before)

    def test_signing_only_changes_runner_release_and_export_copy(self):
        project = Path("ios/Runner.xcodeproj/project.pbxproj")
        template = Path("ios/ExportOptions-AppStore.plist")
        for path in (project, template):
            (self.root / path).parent.mkdir(exist_ok=True, parents=True)
            shutil.copy(ROOT / "app" / path, self.root / path)
        team = "A123456789"
        bundle = "at.daschmidt.paperdeck"
        uuid = "00000000-0000-0000-0000-000000000001"
        for environment in ("development", "production"):
            profile = {
                "TeamIdentifier": [team], "UUID": uuid,
                "Entitlements": {"application-identifier": f"{team}.{bundle}", "aps-environment": environment},
            }
            (self.root / "profile").write_bytes(plistlib.dumps(profile))
            result = self.invoke(sys.executable, SCRIPTS / "configure-ios.py", "profile", "export", IOS_TEAM_ID=team)
            if environment == "development":
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse((self.root / "export").exists())
            else:
                self.assertEqual(result.returncode, 0, result.stderr)
        options = plistlib.loads((self.root / "export").read_bytes())
        self.assertEqual(options["teamID"], team)
        self.assertEqual(options["provisioningProfiles"], {bundle: uuid})
        text = (self.root / project).read_text()
        self.assertEqual(text.count(uuid), 1)
        block = text.split(uuid)[1].split("isa = ")[0]
        self.assertIn("name = Release;", block)
        self.assertIn(f"PRODUCT_BUNDLE_IDENTIFIER = {bundle};", block)
