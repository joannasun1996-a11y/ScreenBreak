# ScreenPrecise Apple apps

This branch contains shared SwiftUI apps for macOS 14+ and iOS 17+ alongside the existing Windows application. The Apple app keeps bundle identifier `com.screenprecise.app`. New Pro purchases use the App Store Connect subscription product `com.screenprecise.premium.yearly` (Apple ID `6840356718` supplied by the developer), an auto-renewable subscription lasting one year. The previous non-consumable `com.screenprecise.app.pro` remains recognized as a permanent, verified entitlement for existing customers; keep that App Store Connect product available and do not delete it. Product metadata below is based on the account details supplied by the developer and has not been independently checked in App Store Connect.

## Subscription behavior

- StoreKit supplies the localized product price. The app displays a free introductory period only after StoreKit reports that the Apple Account is eligible and the product contains a free-trial offer.
- Eligible accounts see the configured trial duration, the localized annual price after the trial, automatic renewal, and cancellation instructions. Ineligible accounts see the annual price and renewal terms without a free-trial claim. If StoreKit cannot determine eligibility, the app does not advertise the free trial.
- Purchases are granted only for verified transactions. Active annual entitlements continue through their expiration date even when auto-renewal is off. Expired, revoked, and unverified transactions do not grant Pro access.
- The app processes current entitlements and transaction updates, reports pending purchases and billing states, and includes Restore Purchases and Apple's Manage Subscription sheet.
- Free timer and the latest seven days of locally stored reports remain usable without a subscription. Pro extends report history to 90 days.
- Windows v2.32 can send a report manually through its separately configured Google Apps Script connection. The Apple apps do not currently implement report export/email, Windows HTML report generation, interactive hourly timeline, camera preview, first-run tutorial, strike summaries, or Windows settings migration and rollback.
- `Apple/ScreenPrecise.storekit` configures the matching `com.screenprecise.premium.yearly` product as a one-year $0.99 local test subscription with a one-week free trial. The local test price is illustrative; set/verify the actual U.S. price using the available App Store Connect price points. The app never hardcodes that price in its UI.

## Privacy, camera, and lifecycle

- Vision face direction and eye landmarks estimate attention on-device. Frames are not saved or uploaded. The estimate can be inaccurate and is not precise eye tracking.
- iPhone suspends ordinary apps in the background. The camera stops and timer progression pauses while suspended; that interval is recorded as untracked when the app resumes.
- macOS uses the camera usage description, App Sandbox camera entitlement, and optional `SMAppService` login item. Camera behavior while minimized or after sleep depends on macOS and hardware availability; reconnect attempts are bounded and the UI reports unavailable states.
- The Windows app's live attention classifier uses MediaPipe face/iris landmarks and an eye-opening threshold; Apple uses Vision face yaw/roll, face position, and eye/pupil landmarks. Both are rough on-device estimates. Apple thresholds have not been calibrated against the Windows classifier or validated on physical cameras.
- The generated Xcode project includes the privacy manifest, iOS launch-screen metadata, supported interface orientations, bundle ID, and version settings. An icon asset catalog exists, but its generated icon images have not been verified as final release artwork; replace/review them and complete archive icon validation before submission.

## Windows parity audit (source package v2.32)

The provided ZIP contains an `AUDIT-REPORT.txt` ending in v2.30, a changelog describing v2.32, and `screenbreak.py` whose SHA-256 is `99A636597511FEF715EF8E0920127694C869BF2241BD60754D52B2D7C2661C9E`. The tracked repository Windows source has SHA-256 `1A6845BD6822D43386B36376823D88CF4E8779D84100698D31E1878F7BDCEA0E`. They differ. The current repository file reports v2.32 at its header and agrees with the ZIP's v2.32 README/CHANGES on manual-only email; neither copy was modified during this work.

| Windows behavior (tracked v2.32) | macOS Apple app | iPhone Apple app | Parity status |
| --- | --- | --- | --- |
| Camera gaze estimates screen looking; local processing, no saved/uploaded frames | Vision face pose and pupil/eye landmark estimate | Vision front camera while app is foregrounded | Shared intent, different classifiers; physical calibration still needed |
| Focus accumulates only while looking; configurable 1 second–24 hours | Focus timer and configurable whole minutes, 1–480 | Same shared core; whole minutes, 1–480 | Core present, finer Windows duration settings missing |
| At focus limit, required continuous break; 1 second–4 hours | Required break, configurable whole minutes 1–120 | Same; only foreground camera can count break | Core present, background tracking differs by platform |
| Ordinary off-screen/no-face duration can reset focus after one break length | Shared timer now resets after a continuous away interval | Suspended time is untracked; shared reset rules apply to the recorded interval | Mostly aligned; iPhone background evidence remains unavailable |
| During required break, one-second glances, 3-glance penalty, 2× looking-time extension, 3-second sustained-look reset, 10-second settle after peeking | Shared timer now implements these rules | Same while foregrounded; suspension is handled as untracked | Implemented in shared core; confidence depends on Vision estimates |
| Unknown camera/model errors pause away/break calculations; reconnect attempts | Unknown does not advance regular ticks; AVCapture recovery and visible state | Camera stops in background and restarts on return | Implemented in source; disconnect/recovery requires Apple hardware testing |
| Persistent per-day green screen/red short away/blue break/gray unknown timeline, midnight splitting, history | Local daily totals and a proportional activity bar; max 7 days free/90 Pro | Same local history | Partial; no hourly scale, hover/detail timeline, or long history beyond 90 days |
| Today's report, all saved dates, searchable history, HTML daily/period/all reports | Daily report cards and history | Same | Partial; search, HTML export, period/all export are missing |
| Settings validate/save atomically and roll back on failure; presets/tutorial/camera preview | SwiftUI settings, reset confirmation; no tutorial/presets/preview | SwiftUI settings and reset confirmation; no tutorial/presets/preview | Partial; Apple relies on UserDefaults and offers fewer controls |
| Optional Windows login startup, launch minimized, taskbar workflow | Optional `SMAppService` main-app login item | Not applicable | macOS implementation exists; signed install/system permission needs testing |
| Manual report email via optional Google Apps Script in v2.32; no automatic schedule | Not implemented | Not implemented | Missing on Apple; scheduled mail is not a v2.32 requirement |
| Legacy Windows app/installer and source | Repository's `ScreenBreak/` tree | Repository's `ScreenBreak/` tree | Preserved and unchanged by this PR |

## Automated tests and cloud builds

`swift test` covers focus/break timer state, interrupted breaks, daily report splitting and history, and pure subscription entitlement rules (active, paid-through cancellation, expired, revoked, unverified, and grandfathered legacy purchase). The StoreKit configuration is attached to the Xcode scheme for interactive StoreKit testing.

The GitHub Actions workflow runs shared tests and unsigned macOS, iOS device, and iOS Simulator builds on macOS. These do not sign, upload, or publish an app. StoreKit offer eligibility, system purchase sheets, camera permissions and recovery, login items, sleep/resume behavior, and accessibility need Apple simulator/device or sandbox verification. Windows v2.32 can set durations from 1 second to 24 hours for screen time and 1 second to 4 hours for breaks; Apple settings currently expose whole minutes (1–480 focus, 1–120 break).

For local StoreKit scenarios on a Mac, select the ScreenPrecise Xcode scheme (it is attached to `Apple/ScreenPrecise.storekit`) and use Xcode's StoreKit Transaction Manager to reset transactions between cases. Test a new eligible account with the one-week trial, then use a prior subscription in the same group to confirm an ineligible account sees only the annual price. Exercise purchase, turn off renewal in Manage Subscriptions while confirming Pro stays active, advance the subscription to expiration, run Restore Purchases, and refund/revoke a transaction. Configure billing retry and grace-period cases in StoreKit test settings where available. Repeat the purchase and lifecycle checks with an App Store sandbox tester on signed Apple builds; simulator StoreKit results alone do not validate App Store Connect product setup.

## App Store Connect subscription setup

Use App Store Connect for **ScreenPrecise** (bundle ID `com.screenprecise.app`). The user supplied these existing product details: subscription group **ScreenPrecise Premium** (group ID `22635560`), annual subscription **ScreenPrecise Premium Yearly**, product ID `com.screenprecise.premium.yearly` (Apple ID `6840356718`), status **Prepare for Submission**, one-year duration, and a one-week trial. These account details and the displayed U.S. price/availability have not been independently verified here. The app and local StoreKit configuration use that exact product ID; update the existing product if its metadata differs from these notes.

1. Use the existing **ScreenPrecise Premium** subscription group (ID `22635560`). Keep the annual product in this group so introductory-offer eligibility applies correctly.
2. Use the already created auto-renewable subscription with product ID `com.screenprecise.premium.yearly` (Apple ID `6840356718`), duration **1 year**, and the subscription group from the account. Confirm its reference/localized names in App Store Connect; the supplied screenshots label it **ScreenPrecise Premium Yearly** and the group **ScreenPrecise Premium** (group ID `22635560`).
3. Verify or select the U.S. annual price nearest **$1/year** in Apple's price-point picker (the supplied item screenshot showed approximately $1/year; $0.99 in the local StoreKit test configuration is not the App Store Connect price). Confirm the exact customer price and any tax display. Choose U.S. and additional storefront availability as intended; Apple localizes comparable prices in other storefronts.
4. Verify the **Free for 1 week** introductory offer exists in the U.S. storefront and is active. The app asks StoreKit whether the Apple Account is eligible; App Store Connect limits eligibility to one introductory offer per subscription group. Configure other storefronts only if intended.
5. Add at least an **English (U.S.)** localization for the group and subscription. Review the display name, description, and subscription metadata. Make sure the offer dates are active when you expect the offer to appear.
6. Add the subscription **App Review Screenshot** showing where customers see the subscription and terms. In **Review Notes**, state the exact annual price shown in App Store Connect, 7-day eligible free trial, automatic renewal, free features, restore/manage controls, and how App Review can exercise the purchase. Attach or identify the StoreKit configuration for local review if requested; App Review itself uses the App Store Connect product.
7. Preserve the existing non-consumable product `com.screenprecise.app.pro` for customers who already purchased it. The app continues to recognize verified, unrevoked transactions for that product as permanent Pro access.

Before creating paid in-app purchases or receiving proceeds, the Account Holder must accept the **Paid Apps Agreement**. Complete required tax forms (U.S. developers generally provide Form W-9) and banking information in App Store Connect. These steps require the account holder's Apple Developer account and have not been performed here.

## Remaining steps for signed TestFlight and App Store builds

1. On a Mac, generate/open `ScreenPrecise.xcodeproj`, select the correct Apple Developer team, verify signing for `com.screenprecise.app`, and archive for macOS and iOS. CI currently builds unsigned targets only.
2. Configure the subscription and legacy product in App Store Connect as above. Add a sandbox tester and test purchase, eligible and ineligible offers, cancellation, expiration, restore, billing retry/grace period, refund/revocation, and renewal on both iOS and macOS. Exercise camera permission denial/regrant, camera disconnect, minimized/sleep/wake, login item behavior, and VoiceOver on physical Apple hardware.
3. Create or select a ScreenPrecise app record for each supported platform. Complete app privacy details, age rating, support and privacy-policy URLs, localized App Store metadata, platform screenshots, subscription review screenshot and notes. Check the exported archive's privacy manifest, app icon artwork, and generated launch-screen/orientation keys.
4. Archive and upload using an authorized Xcode/App Store Connect workflow. Complete TestFlight internal testing first, then external beta review if desired. Submit the production app and its first subscription for App Review only after all test and metadata requirements are complete.

No Apple Developer account settings, signing credentials, purchases, uploads, or publication were changed as part of this repository work.
