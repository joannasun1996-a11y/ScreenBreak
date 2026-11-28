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
        XCTAssertEqual(session.tick(looking: false), .breakTime)
        XCTAssertEqual(session.tick(looking: false), .breakTime)
        XCTAssertEqual(session.phase, .focusing)
        XCTAssertEqual(session.breaksCompleted, 1); XCTAssertEqual(session.tick(looking: false), .away); XCTAssertEqual(session.breaksCompleted, 1)
    }

    func testShortAwayDoesNotCompleteBreakAndLookingInterruptsRest() {
        var session = SessionEngine(focusLimit: 1, breakDuration: 3)
        session.start()
        _ = session.tick(looking: true)
        XCTAssertEqual(session.phase, .breakRequired)
        XCTAssertEqual(session.tick(looking: false), .breakTime)
        XCTAssertEqual(session.restSeconds, 1)
        XCTAssertEqual(session.tick(looking: true), .screen)
        XCTAssertEqual(session.restSeconds, 1)
        XCTAssertEqual(session.phase, .breakRequired)
        XCTAssertEqual(session.tick(looking: false), .away) // gaze settling interval
        for _ in 0..<9 { _ = session.tick(looking: false) }
        XCTAssertEqual(session.restSeconds, 1)
        XCTAssertEqual(session.tick(looking: false), .breakTime)
        XCTAssertEqual(session.restSeconds, 2)
        XCTAssertEqual(session.breaksCompleted, 0)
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
}
