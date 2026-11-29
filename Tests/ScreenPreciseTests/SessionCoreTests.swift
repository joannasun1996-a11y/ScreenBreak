import XCTest
@testable import ScreenPreciseCore

final class SessionCoreTests: XCTestCase {
    func testFocusLimitRequiresConfiguredBreak() {
        var session = SessionEngine(focusLimit: 3, breakDuration: 2)
        session.start()
        XCTAssertEqual(session.tick(looking: true), .screen)
        XCTAssertEqual(session.tick(looking: true), .screen)
        XCTAssertEqual(session.tick(looking: true), .screen)
        XCTAssertEqual(session.phase, .breakRequired)
        XCTAssertEqual(session.tick(looking: false), .away)
        XCTAssertEqual(session.tick(looking: false), .breakTime)
        XCTAssertEqual(session.phase, .focusing)
        XCTAssertEqual(session.breaksCompleted, 1); XCTAssertEqual(session.tick(looking: false), .away); XCTAssertEqual(session.breaksCompleted, 1)
    }

    func testShortAwayDoesNotCompleteBreakAndLookingInterruptsRest() {
        var session = SessionEngine(focusLimit: 1, breakDuration: 3)
        session.start()
        _ = session.tick(looking: true)
        XCTAssertEqual(session.phase, .breakRequired)
        XCTAssertEqual(session.tick(looking: false), .away)
        XCTAssertEqual(session.restSeconds, 1)
        XCTAssertEqual(session.tick(looking: true), .screen)
        XCTAssertEqual(session.restSeconds, 1)
        XCTAssertEqual(session.phase, .breakRequired)
        XCTAssertEqual(session.tick(looking: false), .away) // gaze settling interval
        for _ in 0..<9 { _ = session.tick(looking: false) }
        XCTAssertEqual(session.restSeconds, 1)
        XCTAssertEqual(session.tick(looking: false), .breakTime)
        // One additional second is still short of the configured three-second break.
        XCTAssertEqual(session.restSeconds, 2)
        XCTAssertEqual(session.breaksCompleted, 0)
    }

    func testProductIdentifierMatchesTheCreatedAppStoreConnectProduct() {
        XCTAssertEqual(ProEntitlementPolicy.annualProductID, "com.screenprecise.premium.yearly")
        XCTAssertEqual(ProEntitlementPolicy.legacyProductID, "com.screenprecise.app.pro")
    }

    func testOrdinaryAwayForConfiguredBreakResetsFocusOnce() {
        var session = SessionEngine(focusLimit: 10, breakDuration: 3)
        session.start()
        _ = session.tick(seconds: 5, looking: true)
        XCTAssertEqual(session.tick(seconds: 2, looking: false), .away)
        XCTAssertEqual(session.focusSeconds, 5)
        XCTAssertEqual(session.tick(seconds: 1, looking: false), .breakTime)
        XCTAssertEqual(session.focusSeconds, 0)
        XCTAssertEqual(session.breaksCompleted, 1)
        _ = session.tick(seconds: 1, looking: true)
        _ = session.tick(seconds: 8, looking: false)
        XCTAssertEqual(session.breaksCompleted, 1)
        XCTAssertEqual(session.focusSeconds, 0)
    }

    func testRequiredBreakSettlingDoesNotDiscardTimeAfterSettle() {
        var session = SessionEngine(focusLimit: 1, breakDuration: 3)
        session.start()
        _ = session.tick(looking: true)
        // A glance triggers a ten second settle interval.
        _ = session.tick(seconds: 1, looking: true)
        // One second of looking triggers the glance rule; returning away requires settling.
        XCTAssertEqual(session.strikes, 1)
        _ = session.tick(seconds: 10, looking: false)
        XCTAssertEqual(session.restSeconds, 0)
        _ = session.tick(seconds: 10, looking: false)
        XCTAssertEqual(session.restSeconds, 0)
        _ = session.tick(seconds: 3, looking: false)
        XCTAssertEqual(session.phase, .focusing)
        XCTAssertEqual(session.breaksCompleted, 1)
    }

    func testThirdBreakGlanceAddsPenaltyAndRestartsBreakProgress() {
        var session = SessionEngine(focusLimit: 1, breakDuration: 2)
        session.start()
        _ = session.tick(looking: true)
        for _ in 0..<3 {
            _ = session.tick(seconds: 1, looking: true)
            _ = session.tick(seconds: 10, looking: false)
        }
        XCTAssertEqual(session.strikes, 0)
        XCTAssertEqual(session.breakExtension, 6, accuracy: 0.001)
        XCTAssertEqual(session.restSeconds, 0)
    }

    func testUntrackedIntervalSplitsAndPreservesDailyReportHistory() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let oldReports = (1...10).map { day in
            DailyReport(day: String(format: "2025-01-%02d", day))
        }
        var ledger = DailyReportLedger(reports: oldReports, calendar: calendar, historyLimit: 90)
        let start = calendar.date(from: DateComponents(year: 2025, month: 2, day: 3, hour: 23, minute: 59, second: 30))!
        let end = start.addingTimeInterval(90)
        ledger.record(.untracked, from: start, to: end)
        XCTAssertEqual(ledger.reports.count, 12)
        XCTAssertEqual(ledger.reports.first?.day, "2025-02-04")
        XCTAssertEqual(ledger.reports.first?.total(for: .untracked), 60)
        XCTAssertEqual(ledger.reports[1].day, "2025-02-03")
        XCTAssertEqual(ledger.reports[1].total(for: .untracked), 30)
        ledger.setHistoryLimit(7)
        XCTAssertEqual(ledger.reports.count, 7)
        XCTAssertEqual(ledger.reports.first?.day, "2025-02-04")
    }

    func testUntrackedAwayCanResetFocusWithoutCountingBreakCompletion() {
        var session = SessionEngine(focusLimit: 10, breakDuration: 5)
        session.start()
        _ = session.tick(seconds: 3, looking: true)
        session.recordUntrackedInterval(5)
        XCTAssertEqual(session.focusSeconds, 0)
        XCTAssertEqual(session.breaksCompleted, 0)
        XCTAssertEqual(session.phase, .focusing)
    }

    func testUntrackedTimeAfterFocusLimitCompletesRequiredBreak() {
        var session = SessionEngine(focusLimit: 3, breakDuration: 2)
        session.start()
        _ = session.tick(seconds: 3, looking: true)
        session.recordUntrackedInterval(2)
        XCTAssertEqual(session.phase, .focusing)
        XCTAssertEqual(session.breaksCompleted, 1)
        XCTAssertEqual(session.focusSeconds, 0)
    }

    func testRequiredBreakCanFinishDuringLongUnknownInterval() {
        var session = SessionEngine(focusLimit: 10, breakDuration: 5)
        session.start()
        _ = session.tick(seconds: 10, looking: true)
        session.recordUntrackedInterval(5)
        XCTAssertEqual(session.phase, .focusing)
        XCTAssertEqual(session.breaksCompleted, 1)
        XCTAssertEqual(session.focusSeconds, 0)
        _ = session.tick(seconds: 3, looking: true)
        XCTAssertEqual(session.focusSeconds, 3)
        XCTAssertEqual(session.breaksCompleted, 1)
    }

    func testRequiredBreakCanBeCompletedByExplicitInterruptionRecovery() {
        var session = SessionEngine(focusLimit: 10, breakDuration: 5)
        session.start()
        _ = session.tick(seconds: 10, looking: true)
        session.recordRequiredBreakCompletedDuringInterruption()
        XCTAssertEqual(session.phase, .focusing)
        XCTAssertEqual(session.breaksCompleted, 1)
        XCTAssertEqual(session.focusSeconds, 0)
        XCTAssertEqual(session.restSeconds, 0)
    }

    func testChangingDurationsUpdatesPersistedSessionEngine() {
        var session = SessionEngine(focusLimit: 10, breakDuration: 5)
        session.start()
        session.setDurations(focusLimit: 20, breakDuration: 7)
        _ = session.tick(seconds: 10, looking: true)
        XCTAssertEqual(session.phase, .focusing)
        _ = session.tick(seconds: 10, looking: true)
        XCTAssertEqual(session.phase, .breakRequired)
    }

    func testFreeTrialIsNotAdvertisedWhenEligibilityCannotBeConfirmed() {
        XCTAssertFalse(IntroductoryOfferPolicy.shouldAdvertiseFreeTrial(accountEligible: false, hasFreeTrialOffer: true))
        XCTAssertFalse(IntroductoryOfferPolicy.shouldAdvertiseFreeTrial(accountEligible: true, hasFreeTrialOffer: false))
    }

    func testUnknownCameraAndInvalidTicksDoNotAdvanceFocus() {
        var session = SessionEngine(focusLimit: 2, breakDuration: 1)
        session.start()
        XCTAssertEqual(session.tick(looking: nil), .untracked)
        XCTAssertEqual(session.tick(seconds: .infinity, looking: true), .untracked)
        XCTAssertEqual(session.tick(seconds: -1, looking: true), .screen)
        XCTAssertEqual(session.tick(seconds: 20, looking: true), .screen)
        XCTAssertEqual(session.focusSeconds, 10)
        XCTAssertEqual(session.phase, .breakRequired)
    }

    func testCodableSessionCheckpointRoundTrip() throws {
        var session = SessionEngine(focusLimit: 10, breakDuration: 5)
        session.start()
        _ = session.tick(seconds: 4, looking: true)
        let restored = try JSONDecoder().decode(SessionEngine.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(restored.phase, .focusing)
        XCTAssertEqual(restored.focusSeconds, 4)
    }

    func testSessionCheckpointFromPreviousVersionDecodesWithNewStateDefaults() throws {
        let previousVersionJSON = #"{"phase":"focusing","focusSeconds":42,"restSeconds":0,"breaksCompleted":1,"strikes":0,"breakExtension":0,"lookRun":0,"awayRun":0,"settleRemaining":0,"lookSincePenalty":0,"glanceCounted":false,"prolongedLookHandled":false,"focusLimit":100,"breakDuration":30}"#.data(using: .utf8)!
        var restored = try JSONDecoder().decode(SessionEngine.self, from: previousVersionJSON)
        XCTAssertEqual(restored.phase, .focusing)
        XCTAssertEqual(restored.focusSeconds, 42)
        XCTAssertEqual(restored.breaksCompleted, 1)
        XCTAssertEqual(restored.tick(looking: true), .screen)
    }

    func testReportIntervalSplitsAtMidnightAndMergesExistingDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let firstDayStart = calendar.date(from: DateComponents(year: 2025, month: 2, day: 3))!
        let midnight = calendar.date(byAdding: .day, value: 1, to: firstDayStart)!
        let existingSegment = ActivitySegment(kind: .screen, startedAt: midnight.addingTimeInterval(-240), duration: 60)
        let existing = DailyReport(day: "2025-02-03", segments: [existingSegment], breaksCompleted: 2)
        var ledger = DailyReportLedger(reports: [existing], calendar: calendar)
        ledger.record(.screen, from: midnight.addingTimeInterval(-120), to: midnight.addingTimeInterval(30))
        XCTAssertEqual(ledger.reports.count, 2)
        let dayOne = try! XCTUnwrap(ledger.reports.first { $0.day == "2025-02-03" })
        let dayTwo = try! XCTUnwrap(ledger.reports.first { $0.day == "2025-02-04" })
        XCTAssertEqual(dayOne.total(for: .screen), 180)
        XCTAssertEqual(dayOne.breaksCompleted, 2)
        XCTAssertEqual(dayTwo.total(for: .screen), 30)
        XCTAssertEqual(dayTwo.segments.first?.startedAt, midnight)
    }

    func testCompletedBreakCountPersistsWithExistingDailyReport() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2025, month: 2, day: 3, hour: 12))!
        let existing = DailyReport(day: "2025-02-03", breaksCompleted: 3)
        var ledger = DailyReportLedger(reports: [existing], calendar: calendar)
        ledger.recordCompletedBreak(at: date)
        XCTAssertEqual(ledger.reports.first?.breaksCompleted, 4)
    }

    func testReportHistoryIsSortedAndLimited() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var ledger = DailyReportLedger(reports: [DailyReport(day: "2025-02-01"), DailyReport(day: "2025-02-03")], calendar: calendar, historyLimit: 2)
        let date = calendar.date(from: DateComponents(year: 2025, month: 2, day: 4, hour: 12))!
        ledger.recordCompletedBreak(at: date)
        XCTAssertEqual(ledger.reports.map(\.day), ["2025-02-04", "2025-02-03"])
    }

    func testResetClearsSessionBreakCounter() {
        var session = SessionEngine(focusLimit: 1, breakDuration: 1)
        session.start()
        _ = session.tick(looking: true)
        _ = session.tick(looking: false)
        XCTAssertEqual(session.breaksCompleted, 1)
        session.reset()
        XCTAssertEqual(session.breaksCompleted, 0)
        XCTAssertEqual(session.phase, .focusing)
    }

    func testDurationFormatting() {
        XCTAssertEqual(DurationText.string(65), "01:05")
        XCTAssertEqual(DurationText.string(3661), "1:01:01")
    }

    func testVerifiedAnnualSubscriptionGrantsAccessUntilExpiration() {
        let now = Date(timeIntervalSince1970: 1_000)
        let active = ProEntitlementRecord(productID: ProEntitlementPolicy.annualProductID, isVerified: true,
                                          expirationDate: now.addingTimeInterval(60))
        XCTAssertTrue(ProEntitlementPolicy.grantsAccess([active], at: now))
        XCTAssertFalse(ProEntitlementPolicy.grantsAccess([active], at: now.addingTimeInterval(60)))
    }

    func testCanceledRenewalDoesNotAffectPaidEntitlementPeriod() {
        let now = Date(timeIntervalSince1970: 1_000)
        let stillPaid = ProEntitlementRecord(productID: ProEntitlementPolicy.annualProductID, isVerified: true,
                                              expirationDate: now.addingTimeInterval(1_000))
        XCTAssertTrue(ProEntitlementPolicy.grantsAccess([stillPaid], at: now))
    }

    func testExpiredRevokedAndUnverifiedTransactionsNeverGrantAccess() {
        let now = Date(timeIntervalSince1970: 1_000)
        let expired = ProEntitlementRecord(productID: ProEntitlementPolicy.annualProductID, isVerified: true,
                                           expirationDate: now)
        let revoked = ProEntitlementRecord(productID: ProEntitlementPolicy.annualProductID, isVerified: true,
                                           expirationDate: now.addingTimeInterval(1_000), revocationDate: now)
        let unverified = ProEntitlementRecord(productID: ProEntitlementPolicy.annualProductID, isVerified: false,
                                              expirationDate: now.addingTimeInterval(1_000))
        XCTAssertFalse(ProEntitlementPolicy.grantsAccess([expired, revoked, unverified], at: now))
    }

    func testLegacyOneTimePurchaseIsGrandfatheredUnlessRevoked() {
        let active = ProEntitlementRecord(productID: ProEntitlementPolicy.legacyProductID, isVerified: true)
        let revoked = ProEntitlementRecord(productID: ProEntitlementPolicy.legacyProductID, isVerified: true,
                                           revocationDate: Date())
        XCTAssertTrue(ProEntitlementPolicy.grantsAccess([active]))
        XCTAssertFalse(ProEntitlementPolicy.grantsAccess([revoked]))
    }

    func testFreeTrialIsAdvertisedOnlyForEligibleAccountsWithConfiguredOffer() {
        XCTAssertTrue(IntroductoryOfferPolicy.shouldAdvertiseFreeTrial(accountEligible: true, hasFreeTrialOffer: true))
        XCTAssertFalse(IntroductoryOfferPolicy.shouldAdvertiseFreeTrial(accountEligible: false, hasFreeTrialOffer: true))
        XCTAssertFalse(IntroductoryOfferPolicy.shouldAdvertiseFreeTrial(accountEligible: true, hasFreeTrialOffer: false))
    }

    func testReportTimelineUsesGreenRedBlueAndUnknownWithWindowsThresholds() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let report = DailyReport(day: "2025-01-02", segments: [
            ActivitySegment(kind: .screen, startedAt: start, duration: 60),
            ActivitySegment(kind: .away, startedAt: start.addingTimeInterval(60), duration: 1),
            ActivitySegment(kind: .away, startedAt: start.addingTimeInterval(61), duration: 4,
                            breakThresholdSeconds: 10),
            ActivitySegment(kind: .untracked, startedAt: start.addingTimeInterval(65), duration: 8),
            ActivitySegment(kind: .away, startedAt: start.addingTimeInterval(73), duration: 12,
                            isRequiredBreak: true, breakThresholdSeconds: 12)
        ])
        let result = ReportTimelineProjection.segments(from: report, defaultBreakThreshold: 10)
        XCTAssertEqual(result.map(\.kind), [.screen, .away, .untracked, .breakTime])
        XCTAssertEqual(result[1].duration, 4, accuracy: 0.001)
        XCTAssertEqual(result[3].duration, 12, accuracy: 0.001)
    }

    func testTimelineUsesTheThresholdCapturedWithEachAwayInterval() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let report = DailyReport(day: "2025-01-02", segments: [
            ActivitySegment(kind: .away, startedAt: start, duration: 6, isRequiredBreak: true,
                            breakThresholdSeconds: 18),
            ActivitySegment(kind: .breakTime, startedAt: start.addingTimeInterval(6), duration: 6,
                            isRequiredBreak: true, breakThresholdSeconds: 18)
        ])
        let result = ReportTimelineProjection.segments(from: report, defaultBreakThreshold: 1)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.kind, .away)
        XCTAssertEqual(result.first?.duration, 12)
    }

    func testSearchFindsISOAndLocalizedDateText() {
        let reports = [DailyReport(day: "2025-02-03"), DailyReport(day: "2024-12-31")]
        XCTAssertEqual(DailyReportSearch.filter(reports, query: "2025-02").map(\.day), ["2025-02-03"])
        XCTAssertEqual(DailyReportSearch.filter(reports, query: "December 31, 2024", locale: Locale(identifier: "en_US")).map(\.day), ["2024-12-31"])
        XCTAssertEqual(DailyReportSearch.filter(reports, query: "no match").count, 0)
    }

    func testHTMLReportEscapesNamesAndIncludesMultipleReportDays() {
        let first = DailyReport(day: "2025-02-03", segments: [ActivitySegment(
            kind: .screen, startedAt: Date(timeIntervalSince1970: 1_738_590_000), duration: 120)])
        let second = DailyReport(day: "2025-02-02")
        let html = HTMLReportRenderer.render(reports: [first, second], reportName: "<script>&'\"", breakThreshold: 600,
                                             generatedAt: Date(timeIntervalSince1970: 1_738_590_000))
        XCTAssertTrue(html.contains("&lt;script&gt;&amp;&#39;&quot;"))
        XCTAssertFalse(html.contains("<script>&'\""))
        XCTAssertTrue(html.contains("2025-02-03"))
        XCTAssertTrue(html.contains("2025-02-02"))
        XCTAssertTrue(html.contains("aria-label=\"Hourly activity timeline\""))
    }

    func testPreviousReportDataDecodesWithoutTimelineMetadata() throws {
        let oldJSON = #"[{"day":"2025-02-03","breaksCompleted":1,"segments":[{"id":"00000000-0000-0000-0000-000000000001","kind":"away","startedAt":0,"duration":3}]}]"#.data(using: .utf8)!
        let reports = try JSONDecoder().decode([DailyReport].self, from: oldJSON)
        XCTAssertEqual(reports.first?.segments.first?.isRequiredBreak, false)
        XCTAssertNil(reports.first?.segments.first?.breakThresholdSeconds)
    }
}
