# ScreenPrecise signed builds and TestFlight

This repository now has an **unsigned verification** workflow and a separate **manual signed build** workflow. The signed workflow can export signed macOS and iOS App Store builds for short-lived inspection, or upload both directly to TestFlight. It only runs from `main`, after unsigned tests/builds pass, and its signing job uses the protected GitHub Actions environment named `testflight`. Configure that environment with required reviewers before uploading. No upload was started from this change.

The app is free and has no in-app purchases. Its bundle ID remains `com.screenprecise.app` on macOS and iOS. The shared Swift framework and its unit test bundle use `com.screenprecise.app.core` and `com.screenprecise.app.core.tests`; these are not App Store apps and do not need distribution profiles.

## Account and app prerequisites

The account holder must verify each item below; this repository cannot see the Apple Developer or App Store Connect account state:

- An active Apple Developer Program membership and the 10-character Team ID.
- An explicit App ID / Bundle ID `com.screenprecise.app` for the enrolled team. Check the existing identifier first; do not register a duplicate. The app record(s) in App Store Connect must use this exact bundle ID. Confirm both iOS and macOS are enabled for the existing record (or create the applicable platform records if the account UI requires separate records). The workflow's archives must match records Apple accepts for both platforms.
- A valid **Apple Distribution** certificate with its private key exported as a password-protected `.p12`, plus its export password. One Apple Distribution identity can sign the iOS and macOS app bundles.
- A valid **Mac Installer Distribution** certificate with its private key exported as password-protected `.p12`, plus its export password. Its signing identity is `3rd Party Mac Developer Installer: <TEAMID>`; this is used for the Mac App Store installer. Keep its `.p12` password distinct if desired.
- Two unexpired distribution provisioning profiles created for the same team, bundle ID, and Apple Distribution certificate: one **App Store Connect** profile for iOS and one **Mac App Store Connect** profile for macOS. Name them exactly `ScreenPrecise iOS App Store` and `ScreenPrecise macOS App Store`; the workflow references these names. Profiles contain no device UDIDs. If regenerating profiles or certificates, update and re-export the matching assets together.
- An App Store Connect app record (or platform records) for the app and permission to upload builds. TestFlight does not require App Store release or review submission. Complete the Test Information/contact fields and internal tester setup before distributing builds.
- Xcode 26 or newer is required for current App Store Connect uploads. The workflow uses GitHub's `macos-26` hosted runner and selects its installed Xcode.

### Apple account setup (account holder)

1. Sign in at [developer.apple.com/account](https://developer.apple.com/account/). In **Membership details**, note the Team ID. Never put an Apple Account password, recovery code, or 2FA code in GitHub.
2. Open **Certificates, Identifiers & Profiles → Identifiers**. Locate the explicit App ID whose bundle ID is `com.screenprecise.app`. Register it only if it does not already exist. Check that the account can use it for both platforms and that required app capabilities/privacy configuration remain as intended.
3. Open **Certificates**. Create/locate an **Apple Distribution** certificate for app signing and a **Mac Installer Distribution** certificate for the Mac App Store package. Keep the certificate private keys on an account-holder-controlled Mac. Export each identity and private key from Keychain Access as a password-protected `.p12`; securely retain each password. The GitHub runner needs the `.p12` file and password, never the Apple Account login.
4. Open **Profiles → +**. Create an **App Store Connect** profile for the explicit `com.screenprecise.app` App ID on iOS, select the Apple Distribution certificate, name it `ScreenPrecise iOS App Store`, generate and download it. Repeat with **Mac App Store Connect** on macOS, same App ID/certificate, name it `ScreenPrecise macOS App Store`. Ensure neither profile is expired and both are created after any certificate replacement.
5. Sign in at [appstoreconnect.apple.com](https://appstoreconnect.apple.com/). In **My Apps**, locate ScreenPrecise. Confirm the bundle identifier and iOS/macOS platform support. Add the platform or app record only if it is absent. Complete TestFlight's beta app information and add the account holder as an internal tester.
6. In **Users and Access → Integrations → App Store Connect API**, create a **Team API key** with the **App Manager** role (or another role Apple confirms can upload builds/manage TestFlight). Save the `.p8` download immediately: Apple only offers the private key once. Note its Key ID and Issuer ID. Do not create an individual API key for this workflow. If API access has not been enabled, the Account Holder must request/enable it in Integrations first.
7. Confirm the existing App Store Connect app record is available for TestFlight and that the Account Holder has completed any account agreements required for uploading and testing free apps. No paid-app agreement, subscription, or payment setup is required by ScreenPrecise.

Apple references: [distribution certificates](https://developer.apple.com/help/account/certificates/certificates-overview/), [App Store provisioning profiles](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile/), [ASC API keys](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api), [App Store Connect workflow and paid agreement](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-workflow), and [upload builds](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/).

## GitHub Actions secrets and variables

Configure these on GitHub only after the Apple assets exist. They are **environment-scoped**, so PR workflows do not receive them.

1. On GitHub, open `joannasun1996-a11y/ScreenBreak` → **Settings → Environments → New environment**. Name it exactly `testflight`.
2. In that environment, add **Required reviewers** (at least one trusted repository administrator/account holder) and enable **Prevent self-review** if available. Add a deployment branch rule restricting it to `main`. Save the protection rules before adding assets.
3. Add the following under **Environment secrets**. Base64 values are still private signing material: only encode locally, enter directly into GitHub's secret field over the authenticated GitHub site, and never paste into chat, an issue, a PR, a workflow log, or a committed file.

| Secret | Contents |
| --- | --- |
| `APPLE_TEAM_ID` | 10-character Apple Developer Team ID; the signed workflow reads it from an environment secret |
| `APPLE_DISTRIBUTION_P12_BASE64` | Base64 of the password-protected Apple Distribution `.p12` |
| `APPLE_DISTRIBUTION_P12_PASSWORD` | Password used to export that `.p12` |
| `APPLE_MAC_INSTALLER_P12_BASE64` | Base64 of the Mac Installer Distribution `.p12` |
| `APPLE_MAC_INSTALLER_P12_PASSWORD` | Password used to export that `.p12` |
| `APPLE_IOS_APP_STORE_PROFILE_BASE64` | Base64 of the iOS `.mobileprovision` profile |
| `APPLE_MACOS_APP_STORE_PROFILE_BASE64` | Base64 of the macOS `.provisionprofile` downloaded from Apple (often named `.mobileprovision`) |
| `APP_STORE_CONNECT_PRIVATE_KEY_P8_BASE64` | Base64 of the Team API key `.p8`; required only when upload input is true |

4. Add these under **Environment variables** (not secrets; they are identifiers, not credentials):

| Variable | Contents |
| --- | --- |
| `APP_STORE_CONNECT_KEY_ID` | Key ID for the Team API key |
| `APP_STORE_CONNECT_ISSUER_ID` | Issuer UUID displayed in App Store Connect API settings |

To base64-encode a local file on Windows PowerShell without checking it into the repo, run this locally and enter the resulting value only into the matching GitHub environment secret field:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes('C:\secure\distribution.p12'))
```

Use the real local file path; repeat for the Mac installer `.p12`, both provisioning profiles, and the API `.p8`. Do not save encoded output in the repository. If the GitHub browser's secret form is unavailable or unsuitable, use an authenticated GitHub CLI session and a local protected file/stdin workflow; do not put values on a command line or in shell history. Access to environment settings should be limited to repository administrators.

## Build and upload procedure

1. Merge the reviewed repository PR so the workflow exists on `main`; configure the environment and Apple account prerequisites above.
2. In GitHub **Actions → Signed Apple builds and TestFlight → Run workflow**, select `main`. Supply a marketing version (for example `1.0`) and a numeric build number that has not already been uploaded for that version. Check App Store Connect first; the current project default is `1`, which may already be taken.
3. First run with **Upload both platform builds after archive/export** unchecked. Approve the protected environment deployment, review the run result, and confirm signed macOS `.pkg` and iOS `.ipa` exports were generated. These artifacts contain signed apps; download only to an authorized machine and delete them after inspection. Artifacts expire after three days.
4. After signed export succeeds and app records are confirmed, run again with the upload checkbox checked. The job will require the ASC API key and a reviewer approval before using the signing assets. `xcodebuild -exportArchive` submits both archives to App Store Connect; it does not publish or submit for App Review.
5. In App Store Connect, open **My Apps → ScreenPrecise → TestFlight**. Wait for Apple processing, resolve any processing/export compliance prompts, then add the processed build to internal testing and install with the TestFlight app on the Mac and iPhone. Select testers/build distribution explicitly. External testers require Apple's TestFlight Beta App Review; this workflow does not start that review.

If Apple rejects an archive because the app's platform records, profile platform, or shared bundle-ID setup differs from the account, stop and correct those account/project settings before retrying. Do not create a new bundle ID as a workaround without a reviewed product decision.

## What this change does not verify

No Apple Developer account, App Store Connect app record, certificates, profiles, API key, GitHub Actions environment, agreements, or secrets were accessible to this repository inspection. Their existence and validity are therefore **unknown** until the account holder checks them. No certificate or private key is in source control. Neither signed build nor TestFlight upload was attempted, and no App Store release/review was submitted. The current CI run only verifies unsigned builds unless a future protected manual workflow run is approved and supplied with the missing signing assets.


## macOS package and launch verification

Before preserving or uploading a macOS export, the signed workflow verifies the installer package signature, expands the package, and checks that it contains exactly one `ScreenPrecise.app` with bundle identifier `com.screenprecise.app`, macOS platform metadata, the configured minimum macOS version, a present executable, both `arm64` and `x86_64` architectures, and a valid Apple Distribution code signature for the expected team. These checks catch malformed or wrong-platform exports, but they cannot prove that the app launches on a physical Mac or that camera permission works there.

The previous main-branch signed workflow failure was an installer certificate PKCS#12 import error. A later PR #20 workflow run passed signing and export. No Mac crash log or physical-device launch result was available in those workflow records, so the cause of the earlier TestFlight launch failure remains unconfirmed. After a no-upload signed run, install the exported build through TestFlight on the affected Mac and verify first launch, camera authorization, login-item preference, and relaunch after sleep. If it fails to open, collect the Mac crash report and Console logs for the app before diagnosing further.
