
#!/usr/bin/env python3
"""Generate platform-specific, manually signed App Store export plists."""

from __future__ import annotations

import os
import pathlib
import plistlib
import sys


BUNDLE_ID = "com.screenprecise.app"


def build_options(
    platform: str,
    *,
    team_id: str,
    ios_profile_name: str,
    macos_profile_name: str,
    destination: str,
    authentication_key_path: str = "",
    authentication_key_id: str = "",
    authentication_issuer_id: str = "",
) -> dict[str, object]:
    """Return export settings for one platform without mutating global state."""
    if platform not in {"macos", "ios"}:
        raise ValueError(f"Unsupported export platform: {platform}")
    if not team_id:
        raise ValueError("APPLE_TEAM_ID is required")
    if destination not in {"export", "upload"}:
        raise ValueError("destination must be 'export' or 'upload'")

    profile = macos_profile_name if platform == "macos" else ios_profile_name
    if not profile:
        raise ValueError(f"A provisioning profile name is required for {platform}")

    options: dict[str, object] = {
        "destination": destination,
        "method": "app-store-connect",
        "signingStyle": "manual",
        "teamID": team_id,
        "manageAppVersionAndBuildNumber": False,
        "provisioningProfiles": {BUNDLE_ID: profile},
    }

    if platform == "macos":
        options["installerSigningCertificate"] = (
    "9B994745F5857BC809C00FC061B0E42353D1C849"
)

    if destination == "upload":
        if not all(
            (authentication_key_path, authentication_key_id, authentication_issuer_id)
        ):
            raise ValueError(
                "Upload destination requires the App Store Connect API key details"
            )
        options.update(
            authenticationKeyPath=authentication_key_path,
            authenticationKeyID=authentication_key_id,
            authenticationKeyIssuerID=authentication_issuer_id,
        )

    return options


def main() -> int:
    runner_temp = pathlib.Path(os.environ["RUNNER_TEMP"])
    team_id = os.environ["APPLE_TEAM_ID"]
    ios_profile = os.environ["APPLE_IOS_PROFILE_NAME"]
    macos_profile = os.environ["APPLE_MACOS_PROFILE_NAME"]
    upload_value = os.environ.get("UPLOAD_TO_TESTFLIGHT", "false").lower()

    if upload_value not in {"true", "false"}:
        raise ValueError("UPLOAD_TO_TESTFLIGHT must be true or false")

    destination = "upload" if upload_value == "true" else "export"

    key_path = str(runner_temp / "AuthKey.p8") if destination == "upload" else ""

    if destination == "upload" and not pathlib.Path(key_path).is_file():
        raise ValueError("The App Store Connect API key file was not prepared")

    for platform, filename in (
        ("macos", "export-mac.plist"),
        ("ios", "export-ios.plist"),
    ):
        options = build_options(
            platform,
            team_id=team_id,
            ios_profile_name=ios_profile,
            macos_profile_name=macos_profile,
            destination=destination,
            authentication_key_path=key_path,
            authentication_key_id=os.environ.get("APP_STORE_CONNECT_KEY_ID", ""),
            authentication_issuer_id=os.environ.get("APP_STORE_CONNECT_ISSUER_ID", ""),
        )

        output = runner_temp / filename

        with output.open("wb") as plist_file:
            plistlib.dump(options, plist_file, sort_keys=True)

        # Read back the exact bytes that xcodebuild will consume.
        with output.open("rb") as plist_file:
            if plistlib.load(plist_file) != options:
                raise ValueError(
                    f"Generated property list did not validate: {filename}"
                )

        print(f"Generated and validated {output}")

    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (KeyError, OSError, ValueError) as error:
        print(f"App Store export options failed: {error}", file=sys.stderr)
        sys.exit(1)
