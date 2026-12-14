"""Regression tests for signed archive export settings and workflow completeness."""

from __future__ import annotations

import datetime as dt
import importlib.util
import pathlib
import plistlib
import tempfile
import unittest
from unittest import mock


ROOT = pathlib.Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github" / "workflows" / "testflight-apple.yml"
GENERATOR_PATH = ROOT / "scripts" / "generate_appstore_export_options.py"
SPEC = importlib.util.spec_from_file_location("export_options", GENERATOR_PATH)
assert SPEC and SPEC.loader
export_options = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(export_options)

PROFILE_VALIDATOR_PATH = ROOT / "scripts" / "validate_provisioning_profiles.py"
PROFILE_SPEC = importlib.util.spec_from_file_location("profile_validator", PROFILE_VALIDATOR_PATH)
assert PROFILE_SPEC and PROFILE_SPEC.loader
profile_validator = importlib.util.module_from_spec(PROFILE_SPEC)
PROFILE_SPEC.loader.exec_module(profile_validator)


class ExportOptionsTests(unittest.TestCase):
    def options(self, platform: str, destination: str = "export") -> dict[str, object]:
        return export_options.build_options(
            platform,
            team_id="ABCDE12345",
            ios_profile_name="ScreenPrecise iOS App Store",
            macos_profile_name="ScreenPrecise macOS App Store",
            destination=destination,
            authentication_key_path="/tmp/AuthKey.p8" if destination == "upload" else "",
            authentication_key_id="KEYID12345" if destination == "upload" else "",
            authentication_issuer_id="issuer-id" if destination == "upload" else "",
        )

    def test_mac_export_uses_macos_profile_and_installer_identity(self) -> None:
        options = self.options("macos")
        self.assertEqual(options["destination"], "export")
        self.assertEqual(options["provisioningProfiles"], {
            "com.screenprecise.app": "ScreenPrecise macOS App Store"
        })
        self.assertEqual(
            options["installerSigningCertificate"],
            "9B994745F5857BC809C00FC061B0E42353D1C849",
        )
        self.assertNotIn("authenticationKeyPath", options)

    def test_ios_export_uses_ios_profile_without_mac_installer_identity(self) -> None:
        options = self.options("ios")
        self.assertEqual(options["destination"], "export")
        self.assertEqual(options["provisioningProfiles"], {
            "com.screenprecise.app": "ScreenPrecise iOS App Store"
        })
        self.assertNotIn("installerSigningCertificate", options)
        self.assertNotIn("authenticationKeyPath", options)

    def test_upload_authentication_fields_are_included_only_for_upload(self) -> None:
        options = self.options("ios", destination="upload")
        self.assertEqual(options["destination"], "upload")
        self.assertEqual(options["authenticationKeyPath"], "/tmp/AuthKey.p8")
        self.assertEqual(options["authenticationKeyID"], "KEYID12345")
        self.assertEqual(options["authenticationKeyIssuerID"], "issuer-id")
        with self.assertRaises(ValueError):
            export_options.build_options(
                "ios",
                team_id="ABCDE12345",
                ios_profile_name="iOS profile",
                macos_profile_name="Mac profile",
                destination="upload",
            )

    def test_generator_writes_valid_platform_specific_plists(self) -> None:
        with tempfile.TemporaryDirectory() as temp_dir:
            with mock.patch.dict(
                "os.environ",
                {
                    "RUNNER_TEMP": temp_dir,
                    "APPLE_TEAM_ID": "ABCDE12345",
                    "APPLE_IOS_PROFILE_NAME": "ScreenPrecise iOS App Store",
                    "APPLE_MACOS_PROFILE_NAME": "ScreenPrecise macOS App Store",
                    "UPLOAD_TO_TESTFLIGHT": "false",
                },
                clear=True,
            ):
                self.assertEqual(export_options.main(), 0)

            for name, expected_profile in (
                ("export-mac.plist", "ScreenPrecise macOS App Store"),
                ("export-ios.plist", "ScreenPrecise iOS App Store"),
            ):
                with (pathlib.Path(temp_dir) / name).open("rb") as plist_file:
                    options = plistlib.load(plist_file)
                self.assertEqual(options["destination"], "export")
                self.assertEqual(options["provisioningProfiles"], {
                    "com.screenprecise.app": expected_profile
                })


class ProvisioningProfileTests(unittest.TestCase):
    def valid_profile(self, platform: str) -> dict[str, object]:
        return {
            "Entitlements": {"application-identifier": "ABCDE12345.com.screenprecise.app"},
            "TeamIdentifier": ["ABCDE12345"],
            "Platform": [platform],
            "ExpirationDate": dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=30),
        }

    def test_accepts_ios_and_macos_profile_platforms(self) -> None:
        profile_validator.validate_profile(
            self.valid_profile("iOS"), "iOS", "ABCDE12345", now=dt.datetime.now(dt.timezone.utc)
        )
        profile_validator.validate_profile(
            self.valid_profile("MacOSX"), "macOS", "ABCDE12345", now=dt.datetime.now(dt.timezone.utc)
        )

    def test_rejects_wrong_platform_even_when_bundle_team_and_expiry_match(self) -> None:
        with self.assertRaisesRegex(ValueError, "wrong platform"):
            profile_validator.validate_profile(
                self.valid_profile("iOS"), "macOS", "ABCDE12345", now=dt.datetime.now(dt.timezone.utc)
            )

    def test_rejects_wrong_bundle_team_and_expired_profiles(self) -> None:
        now = dt.datetime.now(dt.timezone.utc)
        for field, value, message in (
            ("Entitlements", {"application-identifier": "ABCDE12345.com.other.app"}, "wrong bundle ID"),
            ("TeamIdentifier", ["OTHER12345"], "different team"),
            ("ExpirationDate", now - dt.timedelta(days=1), "expired"),
        ):
            with self.subTest(message=message):
                profile = self.valid_profile("iOS")
                profile[field] = value
                with self.assertRaisesRegex(ValueError, message):
                    profile_validator.validate_profile(profile, "iOS", "ABCDE12345", now=now)


class WorkflowContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.workflow = WORKFLOW.read_text(encoding="utf-8")

    def test_signed_workflow_contains_all_required_stages(self) -> None:
        required = (
            "name: Validate protected signing inputs",
            "name: Install signing assets in an ephemeral keychain",
            "security import \"$RUNNER_TEMP/distribution.p12\"",
            "security import \"$COMPATIBLE_P12\"",
            "security cms -D -i \"$RUNNER_TEMP/ios.mobileprovision\"",
            "security cms -D -i \"$RUNNER_TEMP/macos.provisionprofile\"",
            "python3 scripts/validate_provisioning_profiles.py",
            "name: Generate Xcode project",
            "xcodegen generate",
            "name: Validate generated AppStore signing settings",
            "name: Archive macOS app",
            "name: Archive iOS app",
            "name: Generate and validate App Store export options",
            "python3 scripts/generate_appstore_export_options.py",
            "name: Export signed macOS archive",
            "name: Export signed iOS archive",
            "name: Validate exported packages",
            "python3 scripts/validate_macos_package.py",
            "name: Collect signed export diagnostics",
            "name: Upload signed export diagnostics",
            "name: Upload signed exports as short-lived artifacts",
            "name: Clean temporary signing material",
        )
        for item in required:
            with self.subTest(item=item):
                self.assertIn(item, self.workflow)

    def test_export_timeouts_logs_diagnostics_and_cleanup_are_retained(self) -> None:
        self.assertEqual(self.workflow.count("timeout-minutes: 10"), 2)
        self.assertIn('2>&1 | tee "$RUNNER_TEMP/export-mac.log"', self.workflow)
        self.assertIn('2>&1 | tee "$RUNNER_TEMP/export-ios.log"', self.workflow)
        self.assertGreaterEqual(self.workflow.count("if: always()"), 2)
        self.assertIn("-type d -name '*.xcdistributionlogs'", self.workflow)
        self.assertIn("while IFS= read -r -d '' bundle", self.workflow)
        self.assertIn('ditto "$bundle" "$DIAGNOSTICS/${bundle_index}-${bundle_name}"', self.workflow)
        self.assertIn("-print0 2>/dev/null || true)", self.workflow)
        self.assertIn("retention-days: 3", self.workflow)
        self.assertIn('set -euo pipefail', self.workflow)

    def test_testflight_upload_remains_opt_in(self) -> None:
        self.assertRegex(
            self.workflow,
            r"upload_to_testflight:\s*\n\s+description:.*\n\s+required: true\n\s+default: false\n\s+type: boolean",
        )
        self.assertIn("if: inputs.upload_to_testflight", self.workflow)
        self.assertIn("if: ${{ !inputs.upload_to_testflight }}", self.workflow)
        self.assertIn("on:\n  workflow_dispatch:", self.workflow)
        self.assertIn("environment: testflight", self.workflow)
        self.assertIn("if: github.ref == 'refs/heads/main' || github.ref == 'refs/heads/feature/screenprecise-macos-testflight-fix'", self.workflow)
        self.assertGreaterEqual(self.workflow.count("if: github.ref == 'refs/heads/main'"), 2)

    def test_signing_documentation_matches_team_id_secret_reference(self) -> None:
        docs = (ROOT / "TESTFLIGHT.md").read_text(encoding="utf-8")
        secret_table = docs.split("| Secret | Contents |", 1)[1].split(
            "4. Add these under **Environment variables**", 1
        )[0]
        variable_table = docs.split("| Variable | Contents |", 1)[1].split(
            "To base64-encode", 1
        )[0]
        self.assertIn("`APPLE_TEAM_ID`", secret_table)
        self.assertNotIn("`APPLE_TEAM_ID`", variable_table)


if __name__ == "__main__":
    unittest.main()
