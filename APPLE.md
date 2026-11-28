# ScreenPrecise Apple apps

This branch contains shared SwiftUI apps for macOS 14+ and iOS 17+ alongside the existing Windows application. The Apple app keeps bundle identifier `com.screenprecise.app`. New Pro purchases use StoreKit 2 auto-renewable subscription `com.screenprecise.app.pro.yearly`, duration one year. The previous non-consumable `com.screenprecise.app.pro` remains recognized as a permanent, verified entitlement for existing customers; keep that App Store Connect product available and do not delete it.

## Subscription behavior

- StoreKit supplies the localized product price. The app displays a free introductory period only after StoreKit reports that the Apple Account is eligible and the product contains a free-trial offer.
- Eligible accounts see the configured trial duration, the localized annual price after the trial, automatic renewal, and cancellation instructions. Ineligible accounts see the annual price and renewal terms without a free-trial claim.
- Purchases are granted only for verified transactions. Active annual entitlements continue through their expiration date even when auto-renewal is off. Expired, revoked, and unverified transactions do not grant Pro access.
- The app processes current entitlements and transaction updates, reports pending purchases and billing states, and includes Restore Purchases and Apple's Manage Subscription sheet.
- Free timer and the latest seven days of locally stored reports remain usable without a subscription. Pro extends report history to 90 days.
- `Apple/ScreenPrecise.storekit` configures a one-year $0.99 test subscription and a one-week free trial. $0.99 is the closest test price point used here; set the actual U.S. price to the closest available price point in App Store Connect. The app never hardcodes that price in its UI.

## Privacy, camera, and lifecycle

- Vision face direction and eye landmarks estimate attention on-device. Frames are not saved or uploaded. The estimate can be inaccurate and is not precise eye tracking.
- iPhone suspends ordinary apps in the background. The camera stops and timer progression pauses while suspended; that interval is recorded as untracked when the app resumes.
- macOS uses the camera usage description, App Sandbox camera entitlement, and optional `SMAppService` login item. Camera behavior while minimized or after sleep depends on macOS and hardware availability; reconnect attempts are bounded and the UI reports unavailable states.
- The generated Xcode project includes the privacy manifest, iOS launch-screen metadata, supported interface orientations, app icons for iOS and macOS, bundle ID, and version settings. Review the privacy nutrition answers against the final product behavior before submission.

## Automated tests and cloud builds

`swift test` covers focus/break timer state, interrupted breaks, daily report splitting and history, and pure subscription entitlement rules (active, paid-through cancellation, expired, revoked, unverified, and grandfathered legacy purchase). The StoreKit configuration is attached to the Xcode scheme for interactive StoreKit testing.

The GitHub Actions workflow runs shared tests and unsigned macOS, iOS device, and iOS Simulator builds on macOS. These do not sign, upload, or publish an app. StoreKit offer eligibility, system purchase sheets, camera permissions and recovery, login items, sleep/resume behavior, and accessibility need Apple simulator/device or sandbox verification.

For local StoreKit scenarios on a Mac, select the ScreenPrecise Xcode scheme (it is attached to `Apple/ScreenPrecise.storekit`) and use Xcode's StoreKit Transaction Manager to reset transactions between cases. Test a new eligible account with the one-week trial, then use a prior subscription in the same group to confirm an ineligible account sees only the annual price. Exercise purchase, turn off renewal in Manage Subscriptions while confirming Pro stays active, advance the subscription to expiration, run Restore Purchases, and refund/revoke a transaction. Configure billing retry and grace-period cases in StoreKit test settings where available. Repeat the purchase and lifecycle checks with an App Store sandbox tester on signed Apple builds; simulator StoreKit results alone do not validate App Store Connect product setup.

## App Store Connect subscription setup

Use App Store Connect for **ScreenPrecise** (bundle ID `com.screenprecise.app`):

1. Create one subscription group named **ScreenPrecise Pro**. Add a localized customer-facing group display name such as **ScreenPrecise Pro**.
2. In the group, create an auto-renewable subscription with product ID `com.screenprecise.app.pro.yearly`, duration **1 year**, reference name **ScreenPrecise Pro Annual**, localized display name **ScreenPrecise Pro Annual**, and a concise description such as **One year of ScreenPrecise Pro report history and features.**
3. Set the U.S. subscription price to **$0.99/year** if that is the closest available Apple price point to the intended $1/year. Confirm the final U.S. customer price and any tax display in App Store Connect. Choose availability for the U.S. and any other storefronts you plan to support; Apple localizes comparable prices in other storefronts.
4. Add a **Free** introductory offer for **1 week** in the U.S. storefront. The app asks StoreKit whether the Apple Account is eligible; App Store Connect limits eligibility to one introductory offer per subscription group. Decide whether to offer the trial in additional storefronts.
5. Add at least an **English (U.S.)** localization for the group and subscription. Review the display name, description, and subscription metadata. Make sure the offer dates are active when you expect the offer to appear.
6. Add the subscription **App Review Screenshot** showing where customers see the subscription and terms. In **Review Notes**, describe the 7-day eligible free trial, $0.99 annual renewal, free features, restore/manage controls, and how App Review can exercise the purchase. Attach or identify the StoreKit configuration for local review if requested; App Review itself uses the App Store Connect product.
7. Preserve the existing non-consumable product `com.screenprecise.app.pro` for customers who already purchased it. The app continues to recognize verified, unrevoked transactions for that product as permanent Pro access.

Before creating paid in-app purchases or receiving proceeds, the Account Holder must accept the **Paid Apps Agreement**. Complete required tax forms (U.S. developers generally provide Form W-9) and banking information in App Store Connect. These steps require the account holder's Apple Developer account and have not been performed here.

## Remaining steps for signed TestFlight and App Store builds

1. On a Mac, generate/open `ScreenPrecise.xcodeproj`, select the correct Apple Developer team, verify signing for `com.screenprecise.app`, and archive for macOS and iOS. CI currently builds unsigned targets only.
2. Configure the subscription and legacy product in App Store Connect as above. Add a sandbox tester and test purchase, eligible and ineligible offers, cancellation, expiration, restore, billing retry/grace period, refund/revocation, and renewal on both iOS and macOS. Exercise camera permission denial/regrant, camera disconnect, minimized/sleep/wake, login item behavior, and VoiceOver on physical Apple hardware.
3. Create or select a ScreenPrecise app record for each supported platform. Complete app privacy details, age rating, support and privacy-policy URLs, localized App Store metadata, and platform screenshots. Check the exported archive's privacy manifest and generated launch-screen/orientation keys.
4. Archive and upload using an authorized Xcode/App Store Connect workflow. Complete TestFlight internal testing first, then external beta review if desired. Submit the production app and its first subscription for App Review only after all test and metadata requirements are complete.

No Apple Developer account settings, signing credentials, purchases, uploads, or publication were changed as part of this repository work.
