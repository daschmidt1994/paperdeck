"""Checks that the iOS app keeps its offline copies and pending uploads out of iCloud/Finder backups.

The Swift attribute cannot be exercised on Linux; this test guards the contract between the Dart storage layout
and the native exclusion list, so renaming a folder without updating AppDelegate fails CI.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP_DELEGATE = ROOT / "app/ios/Runner/AppDelegate.swift"
OFFLINE_STORAGE = ROOT / "app/lib/features/sync/offline_storage.dart"
CACHE_DB = ROOT / "app/lib/core/storage/cache_db.dart"


class IosBackupExclusionTests(unittest.TestCase):
    def setUp(self):
        self.swift = APP_DELEGATE.read_text()

    def test_app_delegate_excludes_app_data(self):
        self.assertIn("isExcludedFromBackup = true", self.swift)
        self.assertIn("excludeAppDataFromBackup()", self.swift)

    def test_exclusion_runs_on_launch(self):
        launch = self.swift.split("func application(")[1].split("func didInitializeImplicitFlutterEngine")[0]
        self.assertIn("excludeAppDataFromBackup()", launch)

    def test_excluded_folders_match_the_dart_storage_layout(self):
        listed = re.search(r"for name in \[([^\]]+)\]", self.swift)
        self.assertIsNotNone(listed, "exclusion list not found")
        names = set(re.findall(r'"([^"]+)"', listed.group(1)))
        offline = OFFLINE_STORAGE.read_text()
        uploads = CACHE_DB.read_text()
        self.assertIn("'offline'", offline, "offline_storage.dart no longer stores copies under offline/")
        self.assertIn("'uploads'", uploads, "cache_db.dart no longer stores pending uploads under uploads/")
        self.assertLessEqual({"offline", "uploads"}, names)


if __name__ == "__main__":
    unittest.main()
