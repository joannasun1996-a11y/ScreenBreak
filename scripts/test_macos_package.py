"""Tests for structural and signature checks on exported macOS packages."""
from __future__ import annotations

import pathlib
import plistlib
import subprocess
import tempfile
import unittest
from unittest import mock

import validate_macos_package as validator


TEAM = "ABCDE12345"


class PackageValidationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = pathlib.Path(self.temp.name)
        self.app = self.root / "ScreenPrecise.app"
        contents = self.app / "Contents"
        (contents / "MacOS").mkdir(parents=True)
        with (contents / "Info.plist").open("wb") as stream:
            plistlib.dump({
                "CFBundleIdentifier": validator.BUNDLE_ID,
                "CFBundlePackageType": "APPL",
                "CFBundleSupportedPlatforms": ["MacOSX"],
                "LSMinimumSystemVersion": "14.0",
                "CFBundleExecutable": "ScreenPrecise",
            }, stream)
        executable = contents / "MacOS" / "ScreenPrecise"
        executable.write_bytes(b"test executable")
        executable.chmod(0o755)
        self.package = self.root / "ScreenPrecise.pkg"
        self.package.write_bytes(b"test package")

    @staticmethod
    def runner(command, **kwargs):
        joined = " ".join(command)
        if "-archs" in command:
            return subprocess.CompletedProcess(command, 0, stdout="x86_64 arm64\n", stderr="")
        if "-dv" in command:
            return subprocess.CompletedProcess(
                command, 0, stdout="", stderr=(
                    f"Identifier={validator.BUNDLE_ID}\nTeamIdentifier={TEAM}\n"
                    "Authority=Apple Distribution: Example (ABCDE12345)\n"
                )
            )
        return subprocess.CompletedProcess(command, 0, stdout="", stderr="")

    def test_accepts_valid_universal_signed_mac_bundle(self):
        validator.validate_app_bundle(self.app, TEAM, self.runner)

    def test_rejects_wrong_bundle_identifier(self):
        info_path=self.app / "Contents" / "Info.plist"
        with info_path.open("rb") as stream: info=plistlib.load(stream)
        info["CFBundleIdentifier"]="com.example.other"
        with info_path.open("wb") as stream: plistlib.dump(info,stream)
        with self.assertRaisesRegex(ValueError, "bundle identifier"):
            validator.validate_app_bundle(self.app, TEAM, self.runner)

    def test_rejects_iphone_payload(self):
        info_path=self.app / "Contents" / "Info.plist"
        with info_path.open("rb") as stream: info=plistlib.load(stream)
        info["CFBundleSupportedPlatforms"]=["iPhoneOS"]
        with info_path.open("wb") as stream: plistlib.dump(info,stream)
        with self.assertRaisesRegex(ValueError, "macOS platform"):
            validator.validate_app_bundle(self.app, TEAM, self.runner)

    def test_rejects_missing_executable_architecture(self):
        runner=lambda command, **kwargs: subprocess.CompletedProcess(
            command, 0, stdout="arm64\n" if "-archs" in command else "",
            stderr=(f"Identifier={validator.BUNDLE_ID}\nTeamIdentifier={TEAM}\n"
                    "Authority=Apple Distribution: Example (ABCDE12345)\n") if "-dv" in command else "")
        with self.assertRaisesRegex(ValueError, "x86_64"):
            validator.validate_app_bundle(self.app, TEAM, runner)

    def test_rejects_wrong_signing_team(self):
        def runner(command, **kwargs):
            if "-archs" in command:
                return subprocess.CompletedProcess(command,0,stdout="x86_64 arm64",stderr="")
            return subprocess.CompletedProcess(
                command,0,stdout="",stderr=f"Identifier={validator.BUNDLE_ID}\nTeamIdentifier=ZZZZZZZZZZ\nAuthority=Apple Distribution: Other")
        with self.assertRaisesRegex(ValueError, "Apple team"):
            validator.validate_app_bundle(self.app, TEAM, runner)

    def test_validates_installer_signature_and_expands_payload(self):
        calls=[]
        expanded_app=self.root / "expanded" / "Applications" / "ScreenPrecise.app"
        def runner(command, **kwargs):
            calls.append(command)
            if "--expand-full" in command:
                expanded=pathlib.Path(command[-1])
                destination=expanded / "Applications" / "ScreenPrecise.app"
                import shutil
                destination.parent.mkdir(parents=True)
                shutil.copytree(self.app,destination)
            return self.runner(command,**kwargs)
        validator.validate_package(self.package,TEAM,runner)
        self.assertTrue(any("--check-signature" in call for call in calls))
        self.assertTrue(any("--expand-full" in call for call in calls))

    def test_rejects_unsigned_or_unreadable_package(self):
        def failed(command, **kwargs):
            return subprocess.CompletedProcess(command,1,stdout="",stderr="signature invalid")
        with self.assertRaisesRegex(ValueError, "signature invalid"):
            validator.validate_package(self.package,TEAM,failed)


if __name__ == "__main__":
    unittest.main()


