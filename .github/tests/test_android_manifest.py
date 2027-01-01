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


class DocumentsProviderTests(unittest.TestCase):
    """Android only accepts a documents provider that is exported, protected by MANAGE_DOCUMENTS and grants URI
    permissions; it crashes the process or ignores the provider otherwise."""

    def setUp(self):
        app = ET.parse(MAIN / "AndroidManifest.xml").getroot().find("application")
        action = "android.content.action.DOCUMENTS_PROVIDER"
        self.providers = [
            p
            for p in app.findall("provider")
            if action in {a.get(f"{A}name") for a in p.findall("intent-filter/action")}
        ]

    def test_declaration(self):
        self.assertEqual(len(self.providers), 1)
        provider = self.providers[0]
        self.assertEqual(provider.get(f"{A}name"), ".PaperdeckDocumentsProvider")
        self.assertEqual(provider.get(f"{A}exported"), "true")
        self.assertEqual(provider.get(f"{A}grantUriPermissions"), "true")
        self.assertEqual(provider.get(f"{A}permission"), "android.permission.MANAGE_DOCUMENTS")

    def test_authority_follows_the_application_id(self):
        # A fixed authority would keep the dev build from installing next to the regular app.
        self.assertEqual(self.providers[0].get(f"{A}authorities"), "${applicationId}.documents")

    def test_entry_point_is_declared_in_the_root_library(self):
        # DartBridge.kt starts it by name, which the Dart compiler cannot see.
        bridge = (MAIN / "kotlin/at/daschmidt/paperdeck/DartBridge.kt").read_text(encoding="utf-8")
        self.assertIn('ENTRY_POINT = "documentsProviderMain"', bridge)
        main = (ROOT / "app/lib/main.dart").read_text(encoding="utf-8")
        self.assertRegex(main, r"@pragma\('vm:entry-point'\)\nvoid documentsProviderMain\(\)")


if __name__ == "__main__":
    unittest.main()
