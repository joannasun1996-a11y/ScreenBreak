import Foundation
import SwiftUI
import Combine
import ScreenPreciseCore
import UserNotifications
#if os(macOS)
import ServiceManagement
#endif

@MainActor final class ScreenPreciseModel: ObservableObject {
    @Published var focusLimitSeconds: Double { didSet {
        let value = Self.clampedSetting(focusLimitSeconds, range: 1...86_400)
        if value != focusLimitSeconds { focusLimitSeconds = value; return }
        UserDefaults.standard.set(value, forKey: "focusLimitSeconds")
        UserDefaults.standard.set(Int((value / 60).rounded()), forKey: "focusMinutes")
        updateSessionDurations()
    } }
    @Published var breakDurationSeconds: Double { didSet {
        let value = Self.clampedSetting(breakDurationSeconds, range: 1...14_400)
        if value != breakDurationSeconds { breakDurationSeconds = value; return }
        UserDefaults.standard.set(value, forKey: "breakDurationSeconds")
        UserDefaults.standard.set(Int((value / 60).rounded()), forKey: "breakMinutes")
        updateSessionDurations()
    } }
    @Published var reportName: String { didSet { UserDefaults.standard.set(String(reportName.prefix(100)), forKey: "reportName") } }
    @Published var reports: [DailyReport] = []
    @Published var phase: SessionPhase = .stopped
    @Published var focusSeconds: TimeInterval = 0
    @Published var breakSeconds: TimeInterval = 0
    @Published var breaksCompleted = 0
    @Published var backgroundResumeNotice: String?
    @Published var cameraEnabled: Bool { didSet { UserDefaults.standard.set(cameraEnabled, forKey: "cameraEnabled") } }
    @Published var message: String?
    #if os(macOS)
    @Published var launchAtLogin = false
    #endif
    let camera = CameraAttentionMonitor()
    private var timer: Timer?
    private var session = SessionEngine()
    private var sessionInitialized = false
    private var ledger: DailyReportLedger
    private var reportHistoryWritable = true
    private var lastReportPersistAt = Date.distantPast
    private var lastSessionCheckpointAt = Date.distantPast
    private var lastTick = Date.now
    private var lastMonotonicTick = ProcessInfo.processInfo.systemUptime
    private var isBackgrounded = false
    private var didRestoreSession = false
    private var breakNotificationGeneration = 0
    private var breakNotificationActive = false
    #if os(iOS)
    private var didEnterBackgroundAt: Date?
    #endif

    init() {
        let defaults = UserDefaults.standard
        let oldFocus = Self.validatedMinutes(defaults.object(forKey: "focusMinutes") as? Int, default: 120, range: 1...1_440)
        let oldBreak = Self.validatedMinutes(defaults.object(forKey: "breakMinutes") as? Int, default: 10, range: 1...240)
        focusLimitSeconds = Self.clampedSetting(defaults.object(forKey: "focusLimitSeconds") as? Double ?? Double(oldFocus * 60), range: 1...86_400)
        breakDurationSeconds = Self.clampedSetting(defaults.object(forKey: "breakDurationSeconds") as? Double ?? Double(oldBreak * 60), range: 1...14_400)
        reportName = String((defaults.string(forKey: "reportName") ?? "").prefix(100))
        cameraEnabled = defaults.object(forKey: "cameraEnabled") as? Bool ?? true
        let legacyReportData = defaults.data(forKey: "dailyReports")
        var loadedReports: [DailyReport] = []
        var reportLoadError: Error?
        do {
            loadedReports = try DailyReportPersistence.load(from: Self.reportFileURL, legacyData: legacyReportData)
            if legacyReportData != nil { defaults.removeObject(forKey: "dailyReports") }
        } catch {
            loadedReports = (try? JSONDecoder().decode([DailyReport].self, from: legacyReportData ?? Data())) ?? []
            reportHistoryWritable = false
            reportLoadError = error
        }
        ledger = DailyReportLedger(reports: loadedReports)
        reports = ledger.reports
        session = SessionEngine(focusLimit: focusLimitSeconds, breakDuration: breakDurationSeconds)
        sessionInitialized = true
        if let data = defaults.data(forKey: "activeSession"),
           let restored = try? JSONDecoder().decode(SessionEngine.self, from: data), restored.phase != .stopped {
            didRestoreSession = true
            session = restored
            session.setDurations(focusLimit: focusLimitSeconds, breakDuration: breakDurationSeconds)
            let checkpoint = defaults.object(forKey: "sessionCheckpoint") as? Date ?? .now
            let now = Date.now
            let wallElapsed = now.timeIntervalSince(checkpoint)
            #if os(macOS)
            let previousUptime = defaults.object(forKey: "sessionCheckpointUptime") as? TimeInterval
                ?? ProcessInfo.processInfo.systemUptime
            let qualifiesAsRest = SystemSleepDetector.isSleep(
                wallElapsed: wallElapsed,
                monotonicElapsed: ProcessInfo.processInfo.systemUptime - previousUptime)
            #else
            let qualifiesAsRest = false
            #endif
            let wasRequiredBreak = restored.phase == .breakRequired || restored.phase == .resting
            session.recordUntrackedInterval(wallElapsed, qualifiesAsRest: qualifiesAsRest)
            // Confirmed Mac sleep is known away time, matching Windows report
            // coloring and allowing adjacent partial break intervals to join.
            // Process loss/background time without sleep evidence remains gray.
            ledger.record(qualifiesAsRest ? .away : .untracked, from: checkpoint, to: now,
                          isRequiredBreak: wasRequiredBreak,
                          breakThresholdSeconds: wasRequiredBreak
                            ? breakDurationSeconds + restored.breakExtension + ReportTimelineProjection.requiredBreakSettleDuration
                            : breakDurationSeconds)
            reports = ledger.reports
            phase = session.phase; focusSeconds = session.focusSeconds; breakSeconds = session.restSeconds
            breaksCompleted = session.breaksCompleted
            lastTick = now
            lastMonotonicTick = ProcessInfo.processInfo.systemUptime
            defaults.set(try? JSONEncoder().encode(session), forKey: "activeSession")
            scheduleTimer()
            if cameraEnabled { Task { await camera.start() } }
            persistReport(force: true)
            saveSessionCheckpoint(force: true)
            if phase == .breakRequired || phase == .resting { scheduleBreakDueNotification() }
        }
        sessionInitialized = true
        #if os(macOS)
        launchAtLogin = SMAppService.mainApp.status == .enabled
        #endif
        if let reportLoadError {
            message = "Saved reports could not be loaded or migrated. The original data was left untouched. \(reportLoadError.localizedDescription)"
        }
    }

    deinit { timer?.invalidate() }
    private static func validatedMinutes(_ value: Int?, default fallback: Int, range: ClosedRange<Int>) -> Int {
        guard let value, range.contains(value) else { return fallback }
        return value
    }
    private static func clampedSetting(_ value: Double, range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(range.upperBound, max(range.lowerBound, value.rounded()))
    }
    private func updateSessionDurations() {
        guard sessionInitialized else { return }
        session.setDurations(focusLimit: focusLimitSeconds, breakDuration: breakDurationSeconds)
    }
    var cameraState: String { camera.status }
    var isRunning: Bool { phase != .stopped }
    var requiredBreak: TimeInterval { breakDurationSeconds + session.breakExtension }

    func start() {
        guard phase == .stopped else { return }
        if didRestoreSession {
            didRestoreSession = false
            lastTick = .now
            lastMonotonicTick = ProcessInfo.processInfo.systemUptime
            if cameraEnabled { Task { await camera.start() } }
            saveSessionCheckpoint(force: true)
            return
        }
        session.setDurations(focusLimit: focusLimitSeconds, breakDuration: breakDurationSeconds)
        UserDefaults.standard.removeObject(forKey: "activeSession")
        session.start(); phase = session.phase; lastTick = .now
        lastMonotonicTick = ProcessInfo.processInfo.systemUptime
        scheduleTimer()
        if cameraEnabled { Task { await camera.start() } }
        saveSessionCheckpoint(force: true)
    }
    private func scheduleTimer() {
        timer?.invalidate()
        let scheduledTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(scheduledTimer, forMode: .common)
        timer = scheduledTimer
    }
    private func recordCompletedBreak(at date: Date? = nil, count: Int = 1) {
        guard count > 0 else { return }
        for _ in 0..<count { ledger.recordCompletedBreak(at: date ?? .now) }
        reports = ledger.reports
        message = "Break complete. Your focus timer has reset."
    }
    private func recordUntrackedInterval(from start: Date, to end: Date, qualifiesAsRest: Bool = false) {
        guard end > start else { return }
        let wasRequiredBreak = phase == .breakRequired || phase == .resting
        let reportThreshold = wasRequiredBreak
            ? requiredBreak + ReportTimelineProjection.requiredBreakSettleDuration
            : breakDurationSeconds
        let previousBreakCount = session.breaksCompleted
        session.recordUntrackedInterval(end.timeIntervalSince(start), qualifiesAsRest: qualifiesAsRest)
        ledger.record(qualifiesAsRest ? .away : .untracked, from: start, to: end,
                      isRequiredBreak: wasRequiredBreak,
                      breakThresholdSeconds: reportThreshold)
        _ = session.takeAwayResetEvent()
        let completed = session.breaksCompleted - previousBreakCount
        if completed > 0 {
            recordCompletedBreak(at: end, count: completed)
            clearBreakDueNotification()
        }
        let strikeEvents = session.takeStrikeEvents()
        if strikeEvents > 0 { ledger.recordStrike(at: end, count: strikeEvents) }
        phase = session.phase; focusSeconds = session.focusSeconds; breakSeconds = session.restSeconds
        breaksCompleted = session.breaksCompleted
        reports = ledger.reports
        persistReport(force: true)
        saveSessionCheckpoint(force: true)
    }
    func stop() {
        timer?.invalidate(); timer = nil; session.stop(); phase = .stopped
        clearBreakDueNotification()
        isBackgrounded = false
        camera.stop(); persistReport(force: true)
        UserDefaults.standard.removeObject(forKey: "activeSession")
        UserDefaults.standard.removeObject(forKey: "sessionCheckpoint")
        UserDefaults.standard.removeObject(forKey: "sessionCheckpointUptime")
    }
    func reset() {
        clearBreakDueNotification()
        session.reset(); phase = session.phase; focusSeconds = 0; breakSeconds = 0; breaksCompleted = session.breaksCompleted
        lastTick = .now; lastMonotonicTick = ProcessInfo.processInfo.systemUptime
        persistReport(force: true); saveSessionCheckpoint(force: true)
    }
    func setCameraEnabled(_ enabled: Bool) {
        cameraEnabled = enabled
        if enabled && isRunning { Task { await camera.start() } }
        else { camera.stop() }
    }
    func handleScene(_ state: ScenePhase) {
        #if os(iOS)
        if state != .active {
            camera.stop()
            if isRunning, !isBackgrounded {
                isBackgrounded = true
                didEnterBackgroundAt = .now
                backgroundResumeNotice = "Session paused in the background; that interval is recorded as not tracked."
                persistReport(force: true)
            }
        } else if isRunning {
            if backgroundResumeNotice != nil { backgroundResumeNotice = "Session resumed. The time while ScreenPrecise was in the background is not tracked." }
            let resumeAt = Date.now
            let gapStart = didEnterBackgroundAt ?? (UserDefaults.standard.object(forKey: "sessionCheckpoint") as? Date ?? lastTick)
            if resumeAt > gapStart { recordUntrackedInterval(from: gapStart, to: resumeAt, qualifiesAsRest: false) }
            didEnterBackgroundAt = nil
            isBackgrounded = false
            lastTick = resumeAt
            lastMonotonicTick = ProcessInfo.processInfo.systemUptime
            if cameraEnabled { Task { await camera.start() } }
        }
        #elseif os(macOS)
        if state == .active, isRunning, cameraEnabled, !camera.isRunning {
            Task { await camera.start() }
        }
        #endif
    }

    private func tick() {
        let now = Date.now
        let elapsed = now.timeIntervalSince(lastTick)
        let monotonicNow = ProcessInfo.processInfo.systemUptime
        let monotonicElapsed = monotonicNow - lastMonotonicTick
        let start = lastTick
        lastTick = now
        lastMonotonicTick = monotonicNow
        guard isRunning else { return }
        if elapsed <= 0 { return }
        if elapsed > 5 {
            let sleepConfirmed = SystemSleepDetector.isSleep(wallElapsed: elapsed,
                                                              monotonicElapsed: monotonicElapsed)
            recordUntrackedInterval(from: start, to: now, qualifiesAsRest: sleepConfirmed)
            return
        }
        let classification = cameraEnabled ? camera.freshLooking(at: now) : nil
        let previousPhase = session.phase
        let previousBreakCount = session.breaksCompleted
        let wasRequiredBreak = session.phase == .breakRequired || session.phase == .resting
        let reportThreshold = wasRequiredBreak
            ? requiredBreak + ReportTimelineProjection.requiredBreakSettleDuration
            : breakDurationSeconds
        let kind = session.tick(seconds: elapsed, looking: classification)
        let automaticAwayReset = session.takeAwayResetEvent()
        let strikeEvents = session.takeStrikeEvents()
        phase = session.phase; focusSeconds = session.focusSeconds; breakSeconds = session.restSeconds
        breaksCompleted = session.breaksCompleted
        ledger.record(kind, from: start, to: now, isRequiredBreak: wasRequiredBreak,
                      breakThresholdSeconds: reportThreshold)
        if strikeEvents > 0 { ledger.recordStrike(at: now, count: strikeEvents) }
        if BreakNotificationPolicy.shouldSchedule(previousPhase: previousPhase,
                                                  currentPhase: session.phase,
                                                  sessionIsRunning: session.phase != .stopped) {
            scheduleBreakDueNotification()
        }
        if automaticAwayReset {
            ledger.recordCompletedBreak(at: now)
            reports = ledger.reports
        } else if session.breaksCompleted > previousBreakCount {
            let completedCount = session.breaksCompleted - previousBreakCount
            recordCompletedBreak(at: now, count: completedCount)
        }
        if BreakNotificationPolicy.shouldCancel(sessionIsRunning: session.phase != .stopped,
                                                 previousBreakCount: previousBreakCount,
                                                 currentBreakCount: session.breaksCompleted) {
            clearBreakDueNotification()
        }
        reports = ledger.reports
        persistReport(force: automaticAwayReset || session.breaksCompleted > previousBreakCount || strikeEvents > 0)
        saveSessionCheckpoint()
    }

    private func scheduleBreakDueNotification() {
        guard !breakNotificationActive else { return }
        breakNotificationActive = true
        breakNotificationGeneration += 1
        let generation = breakNotificationGeneration
        Task { @MainActor [weak self] in
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            var authorized = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
            #if os(iOS)
            authorized = authorized || settings.authorizationStatus == .ephemeral
            #endif
            if settings.authorizationStatus == .notDetermined {
                authorized = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            }
            guard let self, self.breakNotificationGeneration == generation,
                  self.isRunning, (self.phase == .breakRequired || self.phase == .resting) else { return }
            guard authorized else {
                self.breakNotificationActive = false
                self.message = "Break reminders are off. Allow ScreenPrecise notifications in System Settings or Settings to receive alerts when a break is due."
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "ScreenPrecise break due"
            content.body = "Your focus limit is reached. Look away from the screen for your configured break."
            content.sound = .default
            let request = UNNotificationRequest(identifier: "com.screenprecise.break-due",
                                                content: content, trigger: nil)
            do { try await center.add(request) }
            catch {
                self.breakNotificationActive = false
                self.message = "ScreenPrecise could not schedule the break reminder. \(error.localizedDescription)"
            }
        }
    }

    private func clearBreakDueNotification() {
        breakNotificationGeneration += 1
        breakNotificationActive = false
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["com.screenprecise.break-due"])
        center.removeDeliveredNotifications(withIdentifiers: ["com.screenprecise.break-due"])
    }
    private func persistReport(force: Bool = false) {
        reports = ledger.reports
        guard reportHistoryWritable else { return }
        let now = Date.now
        guard force || now.timeIntervalSince(lastReportPersistAt) >= 15 else { return }
        do {
            try DailyReportPersistence.save(reports, to: Self.reportFileURL)
            lastReportPersistAt = now
        } catch {
            if message == nil { message = "Report history could not be saved. Check available device storage. \(error.localizedDescription)" }
        }
    }
    private func saveSessionCheckpoint(force: Bool = false) {
        guard isRunning, let data = try? JSONEncoder().encode(session) else { return }
        let now = Date.now
        guard force || now.timeIntervalSince(lastSessionCheckpointAt) >= 15 else { return }
        UserDefaults.standard.set(data, forKey: "activeSession")
        UserDefaults.standard.set(now, forKey: "sessionCheckpoint")
        UserDefaults.standard.set(ProcessInfo.processInfo.systemUptime, forKey: "sessionCheckpointUptime")
        lastSessionCheckpointAt = now
    }
    private static var reportFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("ScreenPrecise", isDirectory: true)
            .appendingPathComponent("daily-reports.json")
    }

    func htmlReport(reports selectedReports: [DailyReport]) -> String? {
        guard !selectedReports.isEmpty else { message = "There is no report data to export yet."; return nil }
        return HTMLReportRenderer.render(reports: selectedReports, reportName: reportName,
                                         breakThreshold: breakDurationSeconds)
    }
    #if os(macOS)
    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch { message = "Could not change the login item: \(error.localizedDescription)" }
    }
    #endif
}
