#!/usr/bin/env python3
"""Validate decoded App Store provisioning profiles before archive signing."""

from __future__ import annotations

import datetime
import os
import pathlib
import plistlib
import sys
from typing import Any


BUNDLE_ID = "com.screenprecise.app"
PROFILE_REQUIREMENTS = {
    "ios-profile.plist": {"platform": "iOS"},
    "macOS-profile.plist": {"platform": "macOS"},
}
ACCEPTED_PLATFORMS = {
    "iOS": {"iOS"},
    "macOS": {"OSX", "MacOSX", "macOS"},
}


def validate_profile(
    profile: dict[str, Any],
    platform: str,
    team_id: str,
    *,
    now: datetime.datetime | None = None,
) -> None:
    """Raise ValueError when profile identity, platform, or validity is wrong."""
    entitlements = profile.get("Entitlements", {})
    app_id = (
        entitlements.get("application-identifier")
        or entitlements.get("com.apple.application-identifier")
        or ""
    )
    if not app_id:
        raise ValueError("profile is missing its application identifier entitlement")
    if BUNDLE_ID != app_id.split(".", 1)[-1]:
        raise ValueError("profile has the wrong bundle ID")
    if team_id not in profile.get("TeamIdentifier", []):
        raise ValueError("profile belongs to a different team")

    accepted_platforms = ACCEPTED_PLATFORMS.get(platform)
    if accepted_platforms is None:
        raise ValueError(f"unsupported platform: {platform}")
    profile_platforms = set(profile.get("Platform", []))
    if not profile_platforms.intersection(accepted_platforms):
        actual = ", ".join(sorted(profile_platforms)) or "missing"
        raise ValueError(f"profile has the wrong platform for {platform}: {actual}")

    expiration = profile.get("ExpirationDate")
    if not isinstance(expiration, datetime.datetime):
        raise ValueError("profile is missing its expiration date")
    if expiration.tzinfo is None:
        expiration = expiration.replace(tzinfo=datetime.timezone.utc)
    current_time = now or datetime.datetime.now(datetime.timezone.utc)
    if current_time.tzinfo is None:
        current_time = current_time.replace(tzinfo=datetime.timezone.utc)
    if expiration <= current_time:
        raise ValueError("profile is expired")


def main() -> int:
    runner_temp = pathlib.Path(os.environ["RUNNER_TEMP"])
    team_id = os.environ["APPLE_TEAM_ID"]
    for filename, requirements in PROFILE_REQUIREMENTS.items():
        path = runner_temp / filename
        with path.open("rb") as profile_file:
            profile = plistlib.load(profile_file)
        platform = str(requirements["platform"])
        validate_profile(profile, platform, team_id)
        print(f"Provisioning profile for {platform}: bundle, team, platform, and expiry verified")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (KeyError, OSError, plistlib.InvalidFileException, ValueError) as error:
        print(f"Provisioning profile validation failed: {error}", file=sys.stderr)
        sys.exit(1)
