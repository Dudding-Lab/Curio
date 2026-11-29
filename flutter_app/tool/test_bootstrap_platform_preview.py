"""Contract checks for disposable Android runner privacy configuration."""
import tempfile
import unittest
from pathlib import Path
import xml.etree.ElementTree as ET

from bootstrap_platform_preview import (
    harden_android_backup, protected_snapshot, verify_protected_snapshot,
)


NS = "{http://schemas.android.com/apk/res/android}"
DOMAINS = {
    "root", "file", "database", "sharedpref", "external",
    "device_root", "device_file", "device_database", "device_sharedpref",
}
MANIFEST = """<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET"/>
    <application android:label="Konvuela" android:name="${applicationName}">
        <activity android:name=".MainActivity"/>
    </application>
</manifest>
"""


class AndroidBackupContract(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.manifest = Path(self.temp.name) / "AndroidManifest.xml"
        self.manifest.write_text(MANIFEST)
        self.resources = self.manifest.parent / "res/xml"

    def assert_exclusions(self, element):
        self.assertEqual(
            {(child.tag, child.get("domain"), child.get("path"))
             for child in element},
            {("exclude", domain, ".") for domain in DOMAINS},
        )
        self.assertEqual(len(element), len(DOMAINS))

    def test_all_backup_domains_are_excluded(self):
        harden_android_backup(self.manifest)
        root = ET.parse(self.manifest).getroot()
        app = root.find("application")
        self.assertEqual(app.get(NS + "allowBackup"), "false")
        self.assertEqual(app.get(NS + "fullBackupContent"),
                         "@xml/konvuela_backup_rules")
        self.assertEqual(app.get(NS + "dataExtractionRules"),
                         "@xml/konvuela_data_extraction_rules")
        self.assertEqual(app.get(NS + "label"), "Konvuela")
        self.assertEqual(app.get(NS + "name"), "${applicationName}")
        self.assertEqual(app.find("activity").get(NS + "name"), ".MainActivity")
        self.assertEqual(root.find("uses-permission").get(NS + "name"),
                         "android.permission.INTERNET")

        legacy = ET.parse(self.resources / "konvuela_backup_rules.xml").getroot()
        self.assertEqual(legacy.tag, "full-backup-content")
        self.assert_exclusions(legacy)
        modern = ET.parse(
            self.resources / "konvuela_data_extraction_rules.xml"
        ).getroot()
        self.assertEqual(modern.tag, "data-extraction-rules")
        self.assertEqual([child.tag for child in modern],
                         ["cloud-backup", "device-transfer"])
        for section in modern:
            self.assert_exclusions(section)

    def test_existing_manifest_policy_is_not_overwritten(self):
        original = MANIFEST.replace(
            '<application ', '<application android:allowBackup="true" '
        )
        self.manifest.write_text(original)
        with self.assertRaises(RuntimeError):
            harden_android_backup(self.manifest)
        self.assertEqual(self.manifest.read_text(), original)
        self.assertFalse(self.resources.exists())

    def test_existing_rule_file_is_not_overwritten(self):
        self.resources.mkdir(parents=True)
        existing = self.resources / "konvuela_data_extraction_rules.xml"
        existing.write_text("existing")
        with self.assertRaises(RuntimeError):
            harden_android_backup(self.manifest)
        self.assertEqual(existing.read_text(), "existing")
        self.assertEqual(self.manifest.read_text(), MANIFEST)
        self.assertFalse((self.resources / "konvuela_backup_rules.xml").exists())


class ProtectedSourceContract(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.project = Path(temp.name)
        self.files = {
            "pubspec.yaml": "name: curio",
            "lib/core/theme.dart": "existing theme",
            "lib/main.dart": "existing app",
            "assets/brand/logo.svg": "<svg/>",
            "fonts/brand-font.woff2": "test fixture only",
            "test/widget_test.dart": "existing test",
            "tool/__pycache__/test.pyc": "ignored cache",
        }
        for name, content in self.files.items():
            target = self.project / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(content)

    def test_snapshot_protects_existing_visual_assets(self):
        before = protected_snapshot(self.project)
        self.assertEqual(set(before), set(self.files) -
                         {"tool/__pycache__/test.pyc"})
        (self.project / "android").mkdir()
        (self.project / "android/AndroidManifest.xml").write_text("new runner")
        verify_protected_snapshot(self.project, before)

    def test_changed_theme_fails(self):
        before = protected_snapshot(self.project)
        (self.project / "lib/core/theme.dart").write_text("unapproved change")
        with self.assertRaisesRegex(RuntimeError, "lib/core/theme.dart"):
            verify_protected_snapshot(self.project, before)

    def test_missing_logo_fails(self):
        before = protected_snapshot(self.project)
        (self.project / "assets/brand/logo.svg").unlink()
        with self.assertRaisesRegex(RuntimeError, "assets/brand/logo.svg"):
            verify_protected_snapshot(self.project, before)


if __name__ == "__main__":
    unittest.main()
