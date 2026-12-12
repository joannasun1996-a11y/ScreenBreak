#!/usr/bin/env python3
"""Validate an exported macOS App Store package before preserving or uploading it."""

from __future__ import annotations

import argparse
import os
import pathlib
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
from collections.abc import Callable, Sequence

BUNDLE_ID = "com.screenprecise.app"
REQUIRED_ARCHITECTURES = {"arm64", "x86_64"}
Runner = Callable[..., subprocess.CompletedProcess[str]]


def _checked(command: Sequence[str], runner: Runner) -> subprocess.CompletedProcess[str]:
    result = runner(list(command), capture_output=True, text=True, check=False)
    if result.returncode:
        detail = (result.stderr or result.stdout or "").strip()
        raise ValueError(f"Command failed ({result.returncode}): {' '.join(command)}\n{detail}")
    return result


def validate_app_bundle(app: pathlib.Path, expected_team: str, runner: Runner = subprocess.run) -> None:
    """Check the expanded package payload is a signed, universal macOS app."""
    app = app.resolve()
    info_path = app / "Contents" / "Info.plist"
    if not app.is_dir() or not info_path.is_file():
        raise ValueError(f"Missing macOS app bundle or Contents/Info.plist: {app}")

    with info_path.open("rb") as stream:
        info = plistlib.load(stream)
    if info.get("CFBundleIdentifier") != BUNDLE_ID:
        raise ValueError(f"Wrong app bundle identifier: {info.get('CFBundleIdentifier')!r}")
    if info.get("CFBundlePackageType") != "APPL":
        raise ValueError("ScreenPrecise bundle is not an APPL application")
    if "MacOSX" not in info.get("CFBundleSupportedPlatforms", []):
        raise ValueError("Exported bundle does not declare the macOS platform")
    minimum = info.get("LSMinimumSystemVersion", "")
    if not isinstance(minimum, str) or not re.fullmatch(r"\d+(?:\.\d+)*", minimum):
        raise ValueError("Missing or invalid macOS minimum system version")
    if tuple(int(part) for part in minimum.split(".")) < (14, 0):
        raise ValueError(f"Unexpected minimum macOS version: {minimum}")

    executable_name = info.get("CFBundleExecutable")
    if not isinstance(executable_name, str) or not executable_name or pathlib.Path(executable_name).name != executable_name:
        raise ValueError("Invalid CFBundleExecutable")
    executable = app / "Contents" / "MacOS" / executable_name
    if not executable.is_file():
        raise ValueError(f"Bundle executable is missing: {executable}")
    if os.name == "posix" and not executable.stat().st_mode & (stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH):
        raise ValueError("Bundle executable does not have an executable permission bit")

    codesign = _checked(
        ["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(app)], runner
    )
    details = _checked(["codesign", "-dv", "--verbose=4", str(app)], runner)
    signature_text = f"{details.stdout}\n{details.stderr}"
    if f"Identifier={BUNDLE_ID}" not in signature_text:
        raise ValueError("Code signature reports an unexpected bundle identifier")
    if f"TeamIdentifier={expected_team}" not in signature_text:
        raise ValueError("Code signature reports an unexpected Apple team")
    if "Authority=Apple Distribution:" not in signature_text:
        raise ValueError("App is not signed with an Apple Distribution identity")

    arch_result = _checked(["lipo", "-archs", str(executable)], runner)
    architectures = set((arch_result.stdout or "").split())
    missing = REQUIRED_ARCHITECTURES - architectures
    if missing:
        raise ValueError(f"macOS executable is missing architecture(s): {', '.join(sorted(missing))}")


def validate_package(package: pathlib.Path, expected_team: str, runner: Runner = subprocess.run) -> pathlib.Path:
    """Verify installer signature and the actual ScreenPrecise.app payload."""
    package = package.resolve()
    if not package.is_file() or package.suffix.lower() != ".pkg":
        raise ValueError(f"Expected an exported .pkg file: {package}")
    _checked(["pkgutil", "--check-signature", str(package)], runner)
    with tempfile.TemporaryDirectory(prefix="screenprecise-pkg-") as temp:
        expanded = pathlib.Path(temp) / "expanded"
        _checked(["pkgutil", "--expand-full", str(package), str(expanded)], runner)
        apps = list(expanded.rglob("ScreenPrecise.app"))
        if len(apps) != 1:
            raise ValueError(f"Expected one ScreenPrecise.app payload, found {len(apps)}")
        validate_app_bundle(apps[0], expected_team, runner)
    return package


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=pathlib.Path)
    parser.add_argument("--team-id", required=True)
    args = parser.parse_args(argv)
    try:
        path = validate_package(args.package, args.team_id)
    except (OSError, plistlib.InvalidFileException, subprocess.SubprocessError, ValueError) as error:
        print(f"macOS package validation failed: {error}", file=sys.stderr)
        return 1
    print(f"Verified signed macOS package, ScreenPrecise bundle, and universal executable: {path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
