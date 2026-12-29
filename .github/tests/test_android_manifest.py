"""Static checks of the Android manifest that the Flutter tests cannot see."""

import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MAIN = ROOT / "app/android/app/src/main"
A = "{http://schemas.android.com/apk/res/android}"
T = "{http://schemas.android.com/tools}"


class BackupTests(unittest.TestCase):
    """Documents, the cache database and the device-bound secret store must never leave the device through
    Android Auto Backup (cloud) or device-to-device transfer. Plugins (cunning_document_scanner) merge their own
    backup rules into the application, so the app has to replace them explicitly."""

    def setUp(self):
        self.app = ET.parse(MAIN / "AndroidManifest.xml").getroot().find("application")

    def test_backup_is_disabled(self):
        self.assertEqual(self.app.get(f"{A}allowBackup"), "false")
        self.assertEqual(self.app.get(f"{A}fullBackupContent"), "false")

    def test_plugin_backup_rules_are_replaced(self):
        replaced = {r.strip() for r in (self.app.get(f"{T}replace") or "").split(",")}
        self.assertLessEqual({"android:fullBackupContent", "android:dataExtractionRules"}, replaced)

    def test_extraction_rules_exclude_everything(self):
        ref = self.app.get(f"{A}dataExtractionRules")
        self.assertEqual(ref, "@xml/data_extraction_rules")
        rules = ET.parse(MAIN / "res/xml/data_extraction_rules.xml").getroot()
        domains = {"root", "file", "database", "sharedpref", "external"}
        for section in ("cloud-backup", "device-transfer"):
            node = rules.find(section)
            self.assertIsNotNone(node, section)
            self.assertEqual(node.findall("include"), [], section)
            excluded = {e.get("domain") for e in node.findall("exclude") if e.get("path") == "."}
            self.assertLessEqual(domains, excluded, section)


class PermissionTests(unittest.TestCase):
    def test_permissions_are_declared_once(self):
        manifest = ET.parse(MAIN / "AndroidManifest.xml").getroot()
        names = [p.get(f"{A}name") for p in manifest.findall("uses-permission")]
        self.assertEqual(len(names), len(set(names)), names)


if __name__ == "__main__":
    unittest.main()
