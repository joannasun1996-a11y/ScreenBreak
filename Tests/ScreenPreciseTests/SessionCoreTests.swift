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

    func testBreakReminderPolicySchedulesOnceAtFocusTransitionAndCancelsOnStopOrCompletion() {
        XCTAssertTrue(BreakNotificationPolicy.shouldSchedule(previousPhase: .focusing,
            currentPhase: .breakRequired, sessionIsRunning: true))
        XCTAssertFalse(BreakNotificationPolicy.shouldSchedule(previousPhase: .breakRequired,
            currentPhase: .resting, sessionIsRunning: true))
        XCTAssertFalse(BreakNotificationPolicy.shouldSchedule(previousPhase: .focusing,
            currentPhase: .breakRequired, sessionIsRunning: false))
        XCTAssertTrue(BreakNotificationPolicy.shouldCancel(sessionIsRunning: false,
            previousBreakCount: 1, currentBreakCount: 1))
        XCTAssertTrue(BreakNotificationPolicy.shouldCancel(sessionIsRunning: true,
            previousBreakCount: 1, currentBreakCount: 2))
        XCTAssertFalse(BreakNotificationPolicy.shouldCancel(sessionIsRunning: true,
            previousBreakCount: 1, currentBreakCount: 1))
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
        XCTAssertEqual(session.breaksCompleted, 2, "A later full away period completes a second ordinary break")
        XCTAssertEqual(session.focusSeconds, 0)
    }

    func testShortGlanceAfterOrdinaryAwayResetDoesNotEraseNewFocus() {
        var session = SessionEngine(focusLimit: 100, breakDuration: 3)
        session.start()
        _ = session.tick(seconds: 5, looking: true)
        _ = session.tick(seconds: 3, looking: false)
        XCTAssertEqual(session.focusSeconds, 0)
        XCTAssertEqual(session.breaksCompleted, 1)

        _ = session.tick(seconds: 2, looking: true)
        XCTAssertEqual(session.focusSeconds, 2)
        _ = session.tick(seconds: 1, looking: false)
        XCTAssertEqual(session.focusSeconds, 2, "A short away glance must not erase the new focus interval")
        _ = session.tick(seconds: 1, looking: true)
        XCTAssertEqual(session.focusSeconds, 3)
        _ = session.tick(seconds: 2, looking: false)
        XCTAssertEqual(session.focusSeconds, 3, "A second incomplete away period must preserve focus")
        XCTAssertEqual(session.breaksCompleted, 1)
    }

    func testSecondFullOrdinaryAwayPeriodCanResetFocusAgain() {
        var session = SessionEngine(focusLimit: 100, breakDuration: 3)
        session.start()
        _ = session.tick(seconds: 4, looking: true)
        _ = session.tick(seconds: 3, looking: false)
        _ = session.tick(seconds: 1, looking: true) // stable return confirms the first reset
        _ = session.tick(seconds: 4, looking: true)
        XCTAssertEqual(session.focusSeconds, 5, "The stable return interval contributes to the new focus period")
        _ = session.tick(seconds: 3, looking: false)
        XCTAssertEqual(session.focusSeconds, 0)
        XCTAssertEqual(session.breaksCompleted, 2)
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
        var recordedGlances = 0
        for _ in 0..<3 {
            _ = session.tick(seconds: 1, looking: true)
            recordedGlances += session.takeStrikeEvents()
            XCTAssertEqual(session.takeStrikeEvents(), 0, "Each glance event is consumed once")
            _ = session.tick(seconds: 10, looking: false)
        }
        XCTAssertEqual(session.strikes, 0)
        XCTAssertEqual(recordedGlances, 3)
        XCTAssertEqual(session.breakExtension, 6, accuracy: 0.001)
        XCTAssertEqual(session.restSeconds, 0)
    }

    func testUntrackedIntervalSplitsAndPreservesDailyReportHistory() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let oldReports = (1...10).map { day in
            DailyReport(day: String(format: "2025-01-%02d", day))
        }
        var ledger = DailyReportLedger(reports: oldReports, calendar: calendar)
        let start = calendar.date(from: DateComponents(year: 2025, month: 2, day: 3, hour: 23, minute: 59, second: 30))!
        let end = start.addingTimeInterval(90)
        ledger.record(.untracked, from: start, to: end)
        XCTAssertEqual(ledger.reports.count, 12)
        XCTAssertEqual(ledger.reports.first?.day, "2025-02-04")
        XCTAssertEqual(ledger.reports.first?.total(for: .untracked), 60)
        XCTAssertEqual(ledger.reports[1].day, "2025-02-03")
        XCTAssertEqual(ledger.reports[1].total(for: .untracked), 30)
    }

    func testUntrackedAwayCanResetFocusWithoutCountingBreakCompletion() {
        var session = SessionEngine(focusLimit: 10, breakDuration: 5)
        session.start()
        _ = session.tick(seconds: 3, looking: true)
        session.recordUntrackedInterval(5, qualifiesAsRest: true)
        XCTAssertEqual(session.focusSeconds, 0)
        XCTAssertEqual(session.breaksCompleted, 0)
        XCTAssertEqual(session.phase, .focusing)
    }

    func testSleepAfterFocusLimitCompletesRequiredBreak() {
        var session = SessionEngine(focusLimit: 3, breakDuration: 2)
        session.start()
        _ = session.tick(seconds: 3, looking: true)
        session.recordUntrackedInterval(2, qualifiesAsRest: true)
        XCTAssertEqual(session.phase, .focusing)
        XCTAssertEqual(session.breaksCompleted, 1)
        XCTAssertEqual(session.focusSeconds, 0)
    }

    func testRequiredBreakCanFinishDuringLongSleepInterval() {
        var session = SessionEngine(focusLimit: 10, breakDuration: 5)
        session.start()
        _ = session.tick(seconds: 10, looking: true)
        session.recordUntrackedInterval(5, qualifiesAsRest: true)
        XCTAssertEqual(session.phase, .focusing)
        XCTAssertEqual(session.breaksCompleted, 1)
        XCTAssertEqual(session.focusSeconds, 0)
        _ = session.tick(seconds: 3, looking: true)
        XCTAssertEqual(session.focusSeconds, 3)
        XCTAssertEqual(session.breaksCompleted, 1)
    }

    func testRepeatedStartStopDoesNotDoubleCountOrCarryAnOrdinaryAwayRun() {
        var session = SessionEngine(focusLimit: 20, breakDuration: 3)
        session.start()
        session.start()
        _ = session.tick(seconds: 2, looking: true)
        session.stop()
        session.stop()
        XCTAssertEqual(session.focusSeconds, 2)
        XCTAssertEqual(session.phase, .stopped)
        session.start()
        XCTAssertEqual(session.focusSeconds, 2)
        _ = session.tick(seconds: 1, looking: true)
        XCTAssertEqual(session.focusSeconds, 3)
    }

    func testCameraFailureDoesNotCompleteRequiredBreakOrCountUnknownTimeAsRest() {
        var session = SessionEngine(focusLimit: 10, breakDuration: 10)
        session.start()
        _ = session.tick(seconds: 10, looking: true)
        _ = session.tick(seconds: 9, looking: false)
        session.recordUntrackedInterval(60)
        XCTAssertEqual(session.phase, .resting)
        XCTAssertEqual(session.restSeconds, 9)
        XCTAssertEqual(session.breaksCompleted, 0)
    }

    func testPartialRequiredBreakPlusSleepCompletesOnlyRemainingDuration() {
        var session = SessionEngine(focusLimit: 10, breakDuration: 10)
        session.start()
        _ = session.tick(seconds: 10, looking: true)
        _ = session.tick(seconds: 9, looking: false)
        session.recordUntrackedInterval(1, qualifiesAsRest: true)
        XCTAssertEqual(session.phase, .focusing)
        XCTAssertEqual(session.breaksCompleted, 1)
        XCTAssertEqual(session.focusSeconds, 0)
        session.recordUntrackedInterval(60, qualifiesAsRest: true)
        XCTAssertEqual(session.breaksCompleted, 1, "Extra sleep after the break must not become focus time or another break")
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

    func testDailyStrikeHistoryAccumulatesAndLegacyReportsDefaultToZero() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2025, month: 2, day: 3, hour: 12))!
        var ledger = DailyReportLedger(reports: [DailyReport(day: "2025-02-03", breaksCompleted: 1)], calendar: calendar)
        ledger.recordStrike(at: date)
        ledger.recordStrike(at: date, count: 2)
        XCTAssertEqual(ledger.reports.first?.strikes, 3)

        let oldJSON = #"[{"day":"2025-02-03","breaksCompleted":1,"segments":[]}]"#.data(using: .utf8)!
        let legacy = try JSONDecoder().decode([DailyReport].self, from: oldJSON)
        XCTAssertEqual(legacy.first?.strikes, 0)
        let newRoundTrip = try JSONDecoder().decode([DailyReport].self, from: JSONEncoder().encode(ledger.reports))
        XCTAssertEqual(newRoundTrip, ledger.reports)
    }

    func testReportHistoryIsUnlimitedAndSorted() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var reports: [DailyReport] = []
        reports.reserveCapacity(120)
        for day in 1...120 {
            let zeroBasedDay = day - 1
            let month = zeroBasedDay / 28 + 1
            let dayOfMonth = zeroBasedDay % 28 + 1
            let reportDay = String(format: "2025-%02d-%02d", month, dayOfMonth)
            reports.append(DailyReport(day: reportDay))
        }
        var ledger = DailyReportLedger(reports: reports, calendar: calendar)
        let date = calendar.date(from: DateComponents(year: 2025, month: 6, day: 1, hour: 12))!
        ledger.recordCompletedBreak(at: date)
        XCTAssertEqual(ledger.reports.count, 121)
        XCTAssertEqual(ledger.reports.first?.day, "2025-06-01")
        XCTAssertEqual(ledger.reports.last?.day, "2025-01-01")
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
        XCTAssertEqual(result[1].duration, 5, accuracy: 0.001)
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

    func testConfirmedSleepCanCompleteAnAdjacentRequiredBreakButUnknownTimeCannotJoinIt() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let completedBySleep = DailyReport(day: "2025-01-02", segments: [
            ActivitySegment(kind: .breakTime, startedAt: start, duration: 9,
                            isRequiredBreak: true, breakThresholdSeconds: 20),
            ActivitySegment(kind: .away, startedAt: start.addingTimeInterval(9), duration: 11,
                            isRequiredBreak: true, breakThresholdSeconds: 20)
        ])
        let blue = ReportTimelineProjection.segments(from: completedBySleep, defaultBreakThreshold: 10)
        XCTAssertEqual(blue.count, 1)
        XCTAssertEqual(blue.first?.kind, .breakTime)
        XCTAssertEqual(blue.first?.duration, 20)

        let interruptedByUnknown = DailyReport(day: "2025-01-02", segments: [
            ActivitySegment(kind: .breakTime, startedAt: start, duration: 9,
                            isRequiredBreak: true, breakThresholdSeconds: 20),
            ActivitySegment(kind: .untracked, startedAt: start.addingTimeInterval(9), duration: 1),
            ActivitySegment(kind: .away, startedAt: start.addingTimeInterval(10), duration: 11,
                            isRequiredBreak: true, breakThresholdSeconds: 20)
        ])
        let segments = ReportTimelineProjection.segments(from: interruptedByUnknown, defaultBreakThreshold: 10)
        XCTAssertEqual(segments.map(\.kind), [.away, .untracked, .away])
    }

    func testSearchFindsISOAndLocalizedDateText() {
        let reports = [DailyReport(day: "2025-02-03"), DailyReport(day: "2024-12-31")]
        XCTAssertEqual(DailyReportSearch.filter(reports, query: "2025-02").map(\.day), ["2025-02-03"])
        XCTAssertEqual(DailyReportSearch.filter(reports, query: "December 31, 2024", locale: Locale(identifier: "en_US")).map(\.day), ["2024-12-31"])
        XCTAssertEqual(DailyReportSearch.filter(reports, query: "no match").count, 0)
    }

    func testHTMLReportEscapesNamesAndIncludesMultipleReportDays() {
        let first = DailyReport(day: "2025-02-03", segments: [ActivitySegment(
            kind: .screen, startedAt: Date(timeIntervalSince1970: 1_738_590_000), duration: 120)], strikes: 3)
        let second = DailyReport(day: "2025-02-02")
        let html = HTMLReportRenderer.render(reports: [first, second], reportName: "<script>&'\"", breakThreshold: 600,
                                             generatedAt: Date(timeIntervalSince1970: 1_738_590_000))
        XCTAssertTrue(html.contains("&lt;script&gt;&amp;&#39;&quot;"))
        XCTAssertFalse(html.contains("<script>&'\""))
        XCTAssertTrue(html.contains("2025-02-03"))
        XCTAssertTrue(html.contains("2025-02-02"))
        XCTAssertTrue(html.contains("aria-label=\"Hourly activity timeline\""))
        XCTAssertTrue(html.contains("Peeks during breaks: 3"))
    }

    func testReportExportFilenameIsPortableAndCannotEscapeItsDirectory() {
        XCTAssertEqual(ReportExportFilename.safeBasename("../2025/02:report"), "2025-02-report")
        XCTAssertEqual(ReportExportFilename.safeBasename("../../"), "ScreenPrecise-report")
    }

    func testHTMLHourlyTimelineUsesCalendarHoursAcrossSpringDST() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let start = calendar.date(from: DateComponents(year: 2025, month: 3, day: 9))!
        let end = calendar.dateInterval(of: .day, for: start)!.end
        let report = DailyReport(day: "2025-03-09", segments: [ActivitySegment(
            kind: .screen, startedAt: start, duration: end.timeIntervalSince(start))])
        let html = HTMLReportRenderer.render(reports: [report], breakThreshold: 600,
                                             generatedAt: start, calendar: calendar)
        XCTAssertEqual(html.components(separatedBy: "class=\"hour\"").count - 1, 23)
    }

    func testAttentionClassifierMatchesWindowsOneEyeAndUnknownEvidenceRules() {
        XCTAssertEqual(AttentionClassifier.classify(FaceAttentionEvidence(faceDetected: false)), .away)
        XCTAssertEqual(AttentionClassifier.classify(FaceAttentionEvidence(
            faceDetected: true, facingScreen: false, leftEyeOpenAndCentered: nil,
            rightEyeOpenAndCentered: nil)), .away)
        XCTAssertEqual(AttentionClassifier.classify(FaceAttentionEvidence(
            faceDetected: true, facingScreen: true, leftEyeOpenAndCentered: true,
            rightEyeOpenAndCentered: false)), .looking)
        XCTAssertEqual(AttentionClassifier.classify(FaceAttentionEvidence(
            faceDetected: true, facingScreen: true, leftEyeOpenAndCentered: false,
            rightEyeOpenAndCentered: false)), .away)
        XCTAssertEqual(AttentionClassifier.classify(FaceAttentionEvidence(
            faceDetected: true, facingScreen: true, leftEyeOpenAndCentered: nil,
            rightEyeOpenAndCentered: false)), .untracked)
        XCTAssertEqual(AttentionClassifier.classify(FaceAttentionEvidence(
            faceDetected: true, facingScreen: nil, leftEyeOpenAndCentered: false,
            rightEyeOpenAndCentered: false)), .untracked)
    }

    func testCameraFrameHealthDetectsStartupStaleAndRecoveredFrames() {
        var health = CameraFrameHealth(staleAfter: 3)
        XCTAssertTrue(health.isStale(at: 0), "No first frame is stale after startup")
        health.receivedFrame(at: 10)
        XCTAssertFalse(health.isStale(at: 12.9))
        XCTAssertTrue(health.isStale(at: 13))
        health.receivedFrame(at: 14)
        XCTAssertFalse(health.isStale(at: 14.1))
        XCTAssertTrue(health.isStale(at: 13), "A backward wall-clock jump cannot make an old frame fresh")
    }

    func testCameraRetryBackoffIsBounded() {
        XCTAssertEqual(CameraFrameHealth.retryDelay(attempt: 1), 2)
        XCTAssertEqual(CameraFrameHealth.retryDelay(attempt: 2), 4)
        XCTAssertEqual(CameraFrameHealth.retryDelay(attempt: 100), 30)
    }

    func testSleepDetectionSeparatesSleepFromUIStallAndInvalidClockIntervals() {
        XCTAssertTrue(SystemSleepDetector.isSleep(wallElapsed: 600, monotonicElapsed: 2))
        XCTAssertFalse(SystemSleepDetector.isSleep(wallElapsed: 10, monotonicElapsed: 9))
        XCTAssertFalse(SystemSleepDetector.isSleep(wallElapsed: .infinity, monotonicElapsed: 0))
        XCTAssertFalse(SystemSleepDetector.isSleep(wallElapsed: -1, monotonicElapsed: 0))
    }

    func testPreviousReportDataDecodesWithoutTimelineMetadata() throws {
        let oldJSON = #"[{"day":"2025-02-03","breaksCompleted":1,"segments":[{"id":"00000000-0000-0000-0000-000000000001","kind":"away","startedAt":0,"duration":3}]}]"#.data(using: .utf8)!
        let reports = try JSONDecoder().decode([DailyReport].self, from: oldJSON)
        XCTAssertEqual(reports.first?.segments.first?.isRequiredBreak, false)
        XCTAssertNil(reports.first?.segments.first?.breakThresholdSeconds)
    }

    func testReportPersistenceMigratesLegacyDataAndRoundTrips() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("daily-reports.json")
        let legacy = [DailyReport(day: "2025-02-03", segments: [ActivitySegment(
            kind: .screen, startedAt: Date(timeIntervalSince1970: 100), duration: 30)])]
        let legacyData = try JSONEncoder().encode(legacy)

        let migrated = try DailyReportPersistence.load(from: file, legacyData: legacyData)
        XCTAssertEqual(migrated, legacy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try DailyReportPersistence.load(from: file), legacy)

        let updated = legacy + [DailyReport(day: "2025-02-04")]
        try DailyReportPersistence.save(updated, to: file)
        XCTAssertEqual(try DailyReportPersistence.load(from: file), updated.sorted { $0.day > $1.day })
    }

    func testCorruptReportFileIsNotOverwrittenDuringLoad() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("daily-reports.json")
        let original = Data("not a report file".utf8)
        try original.write(to: file)

        XCTAssertThrowsError(try DailyReportPersistence.load(
            from: file, legacyData: JSONEncoder().encode([DailyReport(day: "2025-02-03")])))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }
}
