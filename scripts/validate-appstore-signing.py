#!/usr/bin/env python3
"""Validate effective AppStore signing settings in the generated Xcode project."""
import json
import os
import subprocess
import sys

PROJECT = "ScreenPrecise.xcodeproj"
TARGET = "ScreenPrecise"
CONFIGURATION = "AppStore"


def validate(sdk: str, platform: str, profile_variable: str) -> None:
    profile = os.environ.get(profile_variable, "")
    if not profile:
        raise RuntimeError(f"Missing {profile_variable}")

    command = [
        "xcodebuild", "-project", PROJECT, "-target", TARGET,
        "-configuration", CONFIGURATION, "-sdk", sdk,
        "-showBuildSettings", "-json",
    ]
    for name in ("APPLE_TEAM_ID", "APPLE_IOS_PROFILE_NAME", "APPLE_MACOS_PROFILE_NAME"):
        value = os.environ.get(name)
        if value:
            command.append(f"{name}={value}")
    team = os.environ.get("APPLE_TEAM_ID")
    if team:
        command.append(f"DEVELOPMENT_TEAM={team}")

    result = subprocess.run(command, check=True, capture_output=True, text=True)
    records = json.loads(result.stdout)
    matches = [item for item in records if item.get("target") == TARGET]
    if len(matches) != 1:
        raise RuntimeError(f"Expected one build-settings record for {TARGET} ({platform})")
    settings = matches[0]["buildSettings"]
    expected = {
        "CODE_SIGN_STYLE": "Manual",
        "CODE_SIGN_IDENTITY": "Apple Distribution",
        "PROVISIONING_PROFILE_SPECIFIER": profile,
    }
    if team:
        expected["DEVELOPMENT_TEAM"] = team
    for key, value in expected.items():
        actual = settings.get(key, "")
        if actual != value:
            raise RuntimeError(f"AppStore/{platform} {key} expected {value!r}, got {actual!r}")
    print(f"AppStore/{platform}: Apple Distribution and provisioning profile verified")


def main() -> int:
    validate("macosx", "macOS", "APPLE_MACOS_PROFILE_NAME")
    validate("iphoneos", "iOS", "APPLE_IOS_PROFILE_NAME")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, subprocess.CalledProcessError, json.JSONDecodeError, RuntimeError) as error:
        print(f"AppStore signing validation failed: {error}", file=sys.stderr)
        sys.exit(1)
