"""Regression checks for privacy and Windows install compatibility invariants."""

from __future__ import annotations

import pathlib
import plistlib
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[1]


class ApplePrivacyTests(unittest.TestCase):
    def test_privacy_manifest_declares_timer_uptime_and_userdefaults(self) -> None:
        manifest_path = ROOT / "Sources" / "ScreenPrecise" / "PrivacyInfo.xcprivacy"
        with manifest_path.open("rb") as manifest_file:
            manifest = plistlib.load(manifest_file)
        self.assertFalse(manifest["NSPrivacyTracking"])
        self.assertEqual(manifest["NSPrivacyCollectedDataTypes"], [])
        declarations = {
            entry["NSPrivacyAccessedAPIType"]: entry["NSPrivacyAccessedAPITypeReasons"]
            for entry in manifest["NSPrivacyAccessedAPITypes"]
        }
        self.assertIn("CA92.1", declarations["NSPrivacyAccessedAPICategoryUserDefaults"])
        self.assertIn("35F9.1", declarations["NSPrivacyAccessedAPICategorySystemBootTime"])

    def test_apple_sources_have_no_email_or_storekit_integration(self) -> None:
        source_root = ROOT / "Sources" / "ScreenPrecise"
        swift_sources = "\n".join(path.read_text(encoding="utf-8")
                                    for path in source_root.glob("*.swift"))
        self.assertNotIn("MessageUI", swift_sources)
        self.assertNotIn("StoreKit", swift_sources)
        self.assertNotIn("Google Apps Script", swift_sources)


class WindowsCompatibilityTests(unittest.TestCase):
    def test_windows_data_files_and_startup_value_remain_legacy_compatible(self) -> None:
        source = (ROOT / "ScreenBreak" / "screenbreak.py").read_text(encoding="utf-8")
        installer = (ROOT / "ScreenBreak.iss").read_text(encoding="utf-8")
        self.assertIn('Path(os.environ.get("LOCALAPPDATA", str(Path.home()))) / "ScreenBreak"', source)
        self.assertIn('APP_DIR / "screenbreak_data.json"', source)
        self.assertIn('APP_DIR / "screenbreak_settings.json"', source)
        self.assertIn('ValueName: "ScreenBreak"', installer)
        self.assertIn('winreg.SetValueEx(key, "ScreenBreak"', source)
        self.assertIn("AppId={{8E6A0C71-6D49-4D2D-9C0D-2C0C9C9A42A1}", installer)
        self.assertIn('#define MyAppExeName "ScreenBreak.exe"', installer)
        self.assertIn('Source: "dist\\ScreenBreak\\*"', installer)

    def test_windows_release_requires_explicit_manual_request(self) -> None:
        workflow = (ROOT / ".github" / "workflows" / "build-windows.yml").read_text(encoding="utf-8")
        self.assertIn("publish_release:", workflow)
        self.assertIn("default: false", workflow)
        self.assertIn("if: github.event_name == 'workflow_dispatch' && inputs.publish_release && github.ref == 'refs/heads/main'", workflow)
        self.assertIn("dist-installer/ScreenPrecise-Setup.exe", workflow)


if __name__ == "__main__":
    unittest.main()
