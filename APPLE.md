# ScreenPrecise Apple apps

This branch adds shared SwiftUI apps for macOS 14+ and iOS 17+ alongside the existing Windows application. The Apple app uses bundle identifier `com.screenprecise.app`; Pro is a non-consumable one-time StoreKit 2 purchase with product ID `com.screenprecise.app.pro`.

## Features

- Configurable focus limit and break duration, active focus and break timers, reset and completion tracking.
- Vision face pose and eye-landmark attention estimate using AVFoundation. Frames are analyzed in memory on-device and never stored or uploaded. Camera classifications are approximate; they are not precise eye tracking.
- Daily color-coded reports for screen time, short time away, break time and untracked time, plus a completed-break count. Reports are stored locally. Pro unlocks the 90-day report history; free access shows the latest seven days.
- StoreKit 2 purchase, verified current entitlement, live transaction updates and restore purchases.
- macOS camera permission string, App Sandbox camera entitlement and a macOS login item option using `SMAppService`.
- On iPhone the camera stops whenever the app is backgrounded. Ordinary iOS apps cannot continuously use the camera while suspended; suspended intervals are reported as untracked.

## Build and tests

The repository includes `project.yml` for XcodeGen and `.github/workflows/build-apple.yml`. GitHub Actions installs XcodeGen on a macOS runner, runs the portable Swift unit tests, then builds macOS, iOS device and iOS Simulator destinations without signing. The app cannot be compiled or run in this Windows checkout; check the Actions run for native Apple SDK results.

## Remaining setup before release

- Create a non-consumable In-App Purchase in App Store Connect with product ID `com.screenprecise.app.pro`, localize it and set its price. StoreKit purchase will remain unavailable until the product exists and is available to the signed app.
- Open the generated project in Xcode on a Mac, choose the Apple Developer team and verify camera permission, login item behavior and StoreKit using a StoreKit configuration or sandbox tester.
- Add app icons, signing configuration and privacy nutrition details. No account configuration, secret, purchase, signing or App Store publication was performed here.
