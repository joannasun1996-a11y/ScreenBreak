# ScreenPrecise for iPhone and Mac

ScreenPrecise is a free native SwiftUI app for iOS 17+ and macOS 14+. Both targets keep the existing bundle identifier `com.screenprecise.app`. All features are available without an account or purchase. Report history is unlimited and stored locally. Windows timer, camera, reporting, email, data paths, and startup behavior remain intact; this task updates only user-facing product branding and installer/artifact labels while retaining legacy compatibility identifiers.

## Features

- On-device Vision face and eye landmark estimates drive focus time and required breaks. The estimates are approximate and are not precise eye tracking.
- Focus limits range from 1 second to 24 hours; break durations range from 1 second to 4 hours. Values are stored locally, and presets remain available.
- Required breaks preserve the Windows rules for interrupted rests, glances, strikes, extensions, and away resets.
- Daily reports include green screen time, red short-away periods, blue completed-break intervals, and gray unknown intervals. The report history can be searched, opened by day, and exported as HTML to a user-selected location.
- Camera preview, first-run tutorial, reset confirmation, and clear permission/unavailable status are included.
- On Mac, the App Sandbox camera entitlement and camera usage description are configured. Login at sign-in is optional through `SMAppService`.
- The privacy manifest declares local UserDefaults use and system uptime for timer/sleep-gap accounting; camera frames are processed on device and are not saved or uploaded.

## Data and platform behavior

- Settings and active-session checkpoints keep their existing UserDefaults keys. Existing daily report data under the `dailyReports` UserDefaults key is migrated to an atomically written JSON file in the app's Application Support directory. The legacy value is removed only after successful migration. An unreadable saved file is left untouched and shown as an error rather than overwritten.
- iOS stops camera capture when the app leaves the foreground. The suspended interval is not treated as camera-confirmed focus or away time; it is recorded as untracked when the app resumes. Continuous background camera monitoring is not supported.
- macOS can continue running while minimized if the process and camera remain available. System sleep stops capture. On wake or relaunch, elapsed wall time is compared with system uptime: corroborated sleep is recorded as away/rest time, while other gaps remain untracked. Login-item approval and real camera disconnect/recovery still need device testing.
- Windows uses a MediaPipe face/iris classifier. Apple uses Vision face pose, position, and eye/pupil landmarks. The algorithms differ and need calibration on real iPhone and Mac cameras.

## Build and test

The Xcode project is generated from `project.yml`. Run `swift test` for shared timer, report, migration, and HTML rendering tests. `.github/workflows/build-apple.yml` runs those tests and macOS unit tests, independently builds macOS and iPhone targets, and uploads unsigned archives as short-lived artifacts. Unsigned archives are not installable or TestFlight-ready by themselves.

The protected manual workflow `.github/workflows/testflight-apple.yml` retains the existing signing setup. It archives iOS and macOS with the unchanged bundle identifier and uploads only when its explicit `upload_to_testflight` input is enabled and the protected `testflight` GitHub Actions environment is approved. Signing certificates, provisioning profiles, API credentials, and GitHub secrets are not stored in this repository.

## Remaining device checks

Run on an iPhone and a Mac to verify camera permission grant/denial and recovery, attention estimates under varied lighting and camera angles, camera preview, app backgrounding, Mac sleep/wake, login at sign-in, report-file migration from an existing installation, HTML export, VoiceOver, and signed TestFlight installation. Cloud compilation cannot verify these device and Apple-account behaviors.
