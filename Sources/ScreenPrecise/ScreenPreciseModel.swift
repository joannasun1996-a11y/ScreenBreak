import Foundation
import SwiftUI
import StoreKit
import Combine
import ScreenPreciseCore
#if os(macOS)
import ServiceManagement
#endif

@MainActor final class ScreenPreciseModel: ObservableObject {
    static let legacyProductID = ProEntitlementPolicy.legacyProductID
    static let productID = ProEntitlementPolicy.annualProductID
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
    @Published var exportURL: URL?
    @Published var reports: [DailyReport] = []
    @Published var phase: SessionPhase = .stopped
    @Published var focusSeconds: TimeInterval = 0
    @Published var breakSeconds: TimeInterval = 0
    @Published var breaksCompleted = 0
    @Published var backgroundResumeNotice: String?
    @Published var cameraEnabled: Bool { didSet { UserDefaults.standard.set(cameraEnabled, forKey: "cameraEnabled") } }
    @Published var isPro = false
    @Published var product: Product?
    @Published var isEligibleForTrial = false
    @Published var isLoadingProduct = true
    @Published var purchaseUnavailableMessage: String?
    @Published var subscriptionStatusMessage: String?
    @Published var showingManageSubscriptions = false
    @Published var message: String?
    @Published var isLoadingPurchase = false
    #if os(macOS)
    @Published var launchAtLogin = false
    #endif
    let camera = CameraAttentionMonitor()
    private var timer: Timer?
    private var transactionTask: Task<Void, Never>?
    private var session = SessionEngine()
    private var sessionInitialized = false
    private var ledger: DailyReportLedger
    private var lastTick = Date.now
    private var isBackgrounded = false
    private var didRestoreSession = false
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
        ledger = DailyReportLedger(reports: Self.loadReports())
        ledger.setHistoryLimit(90)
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
            ledger.record(.untracked, from: checkpoint, to: now)
            session.recordUntrackedInterval(now.timeIntervalSince(checkpoint))
            reports = ledger.reports
            phase = session.phase; focusSeconds = session.focusSeconds; breakSeconds = session.restSeconds
            breaksCompleted = session.breaksCompleted
            lastTick = now
            defaults.set(try? JSONEncoder().encode(session), forKey: "activeSession")
            scheduleTimer()
            if cameraEnabled { Task { await camera.start() } }
            persistReport()
        }
        sessionInitialized = true
        #if os(macOS)
        launchAtLogin = SMAppService.mainApp.status == .enabled
        #endif
        transactionTask = Task { await observeTransactions() }
        Task { await refreshEntitlement(); await loadProduct() }
    }

    deinit { timer?.invalidate(); transactionTask?.cancel() }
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
    var purchaseTerms: String? {
        guard let product, let subscription = product.subscription else { return nil }
        let price = product.displayPrice
        let period = Self.periodText(subscription.subscriptionPeriod)
        let renewal = "Automatically renews every \(period) at \(price) unless canceled. Cancel at least 24 hours before renewal in Apple Account → Subscriptions."
        if isEligibleForTrial, let offer = subscription.introductoryOffer {
            return "\(Self.periodText(offer.period)) free, then \(price) every \(period). Your Apple Account is charged when the trial ends. \(renewal)"
        }
        return "\(price) every \(period). No free trial is available for this Apple Account. \(renewal)"
    }
    var purchaseButtonTitle: String {
        guard let product, let subscription = product.subscription else { return "Subscribe" }
        let priceAndPeriod = "\(product.displayPrice)/\(Self.periodText(subscription.subscriptionPeriod))"
        if isEligibleForTrial, let offer = subscription.introductoryOffer {
            return "\(Self.periodText(offer.period)) free, then \(priceAndPeriod)"
        }
        return "Subscribe · \(priceAndPeriod)"
    }
    var requiredBreak: TimeInterval { breakDurationSeconds + session.breakExtension }

    private static func periodText(_ period: Product.SubscriptionPeriod) -> String {
        let unit: String
        switch period.unit {
        case .day: unit = period.value == 1 ? "day" : "days"
        case .week: unit = period.value == 1 ? "week" : "weeks"
        case .month: unit = period.value == 1 ? "month" : "months"
        case .year: unit = period.value == 1 ? "year" : "years"
        @unknown default: unit = "billing period"
        }
        return "\(period.value) \(unit)"
    }

    func start() {
        guard phase == .stopped else { return }
        if didRestoreSession {
            didRestoreSession = false
            lastTick = .now
            if cameraEnabled { Task { await camera.start() } }
            saveSessionCheckpoint()
            return
        }
        session.setDurations(focusLimit: focusLimitSeconds, breakDuration: breakDurationSeconds)
        UserDefaults.standard.removeObject(forKey: "activeSession")
        session.start(); phase = session.phase; lastTick = .now
        scheduleTimer()
        if cameraEnabled { Task { await camera.start() } }
        saveSessionCheckpoint()
    }
    private func scheduleTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }
    private func recordCompletedBreak(at date: Date? = nil, count: Int = 1) {
        guard count > 0 else { return }
        for _ in 0..<count { ledger.recordCompletedBreak(at: date ?? .now) }
        reports = ledger.reports
        message = "Break complete. Your focus timer has reset."
    }
    private func recordUntrackedInterval(from start: Date, to end: Date, restoreRequiredBreak: Bool = false) {
        guard end > start else { return }
        let wasRequiredBreak = phase == .breakRequired || phase == .resting
        let previousBreakCount = session.breaksCompleted
        ledger.record(.untracked, from: start, to: end)
        session.recordUntrackedInterval(end.timeIntervalSince(start))
        let automaticAwayReset = session.takeAwayResetEvent()
        let completed = session.breaksCompleted - previousBreakCount
        if completed > 0 {
            if automaticAwayReset {
                recordCompletedBreak(at: end, count: completed)
            } else {
                recordCompletedBreak(at: end, count: completed)
            }
        } else if restoreRequiredBreak && wasRequiredBreak,
                  end.timeIntervalSince(start) >= requiredBreak {
            session.recordRequiredBreakCompletedDuringInterruption()
            phase = session.phase; focusSeconds = session.focusSeconds; breakSeconds = session.restSeconds
            breaksCompleted = session.breaksCompleted
            recordCompletedBreak(at: end)
        }
        phase = session.phase; focusSeconds = session.focusSeconds; breakSeconds = session.restSeconds
        breaksCompleted = session.breaksCompleted
        reports = ledger.reports
        persistReport()
        saveSessionCheckpoint()
    }
    func stop() {
        timer?.invalidate(); timer = nil; session.stop(); phase = .stopped
        isBackgrounded = false
        camera.stop(); persistReport()
        UserDefaults.standard.removeObject(forKey: "activeSession")
        UserDefaults.standard.removeObject(forKey: "sessionCheckpoint")
    }
    func reset() {
        session.reset(); phase = session.phase; focusSeconds = 0; breakSeconds = 0; breaksCompleted = session.breaksCompleted
        lastTick = .now; persistReport(); saveSessionCheckpoint()
    }
    func setCameraEnabled(_ enabled: Bool) {
        cameraEnabled = enabled
        if enabled && isRunning { Task { await camera.start() } }
        else { camera.stop() }
    }
    func handleScene(_ state: ScenePhase) {
        if state == .active {
            Task {
                await refreshEntitlement()
                if product == nil { await loadProduct() }
            }
        }
        #if os(iOS)
        if state != .active {
            camera.stop()
            if isRunning, !isBackgrounded {
                isBackgrounded = true
                didEnterBackgroundAt = .now
                backgroundResumeNotice = "Session paused in the background; that interval is recorded as not tracked."
                persistReport()
                UserDefaults.standard.set(Date.now, forKey: "sessionCheckpoint")
            }
        } else if isRunning {
            if backgroundResumeNotice != nil { backgroundResumeNotice = "Session resumed. The time while ScreenPrecise was in the background is not tracked." }
            let resumeAt = Date.now
            let gapStart = didEnterBackgroundAt ?? (UserDefaults.standard.object(forKey: "sessionCheckpoint") as? Date ?? lastTick)
            if resumeAt > gapStart { recordUntrackedInterval(from: gapStart, to: resumeAt, restoreRequiredBreak: phase == .breakRequired || phase == .resting) }
            didEnterBackgroundAt = nil
            isBackgrounded = false
            lastTick = resumeAt
            if cameraEnabled { Task { await camera.start() } }
        }
        #endif
    }

    private func tick() {
        let now = Date.now
        let elapsed = now.timeIntervalSince(lastTick)
        let start = lastTick
        lastTick = now
        guard isRunning else { return }
        if elapsed <= 0 { return }
        if elapsed > 5 {
            let shouldRestoreBreak = phase == .breakRequired || phase == .resting
            recordUntrackedInterval(from: start, to: now, restoreRequiredBreak: shouldRestoreBreak)
            return
        }
        let classification = cameraEnabled ? camera.freshLooking(at: now) : nil
        let previousBreakCount = session.breaksCompleted
        let wasRequiredBreak = session.phase == .breakRequired || session.phase == .resting
        let reportThreshold = wasRequiredBreak
            ? requiredBreak + ReportTimelineProjection.requiredBreakSettleDuration
            : breakDurationSeconds
        let kind = session.tick(seconds: elapsed, looking: classification)
        let automaticAwayReset = session.takeAwayResetEvent()
        phase = session.phase; focusSeconds = session.focusSeconds; breakSeconds = session.restSeconds
        breaksCompleted = session.breaksCompleted
        ledger.record(kind, from: start, to: now, isRequiredBreak: wasRequiredBreak,
                      breakThresholdSeconds: reportThreshold)
        if automaticAwayReset {
            ledger.recordCompletedBreak(at: now)
            reports = ledger.reports
        } else if session.breaksCompleted > previousBreakCount {
            let completedCount = session.breaksCompleted - previousBreakCount
            recordCompletedBreak(at: now, count: completedCount)
        }
        reports = ledger.reports
        persistReport()
        saveSessionCheckpoint()
    }
    private func persistReport() {
        reports = ledger.reports
        if let data = try? JSONEncoder().encode(reports) { UserDefaults.standard.set(data, forKey: "dailyReports") }
    }
    private func saveSessionCheckpoint() {
        guard isRunning, let data = try? JSONEncoder().encode(session) else { return }
        UserDefaults.standard.set(data, forKey: "activeSession")
        UserDefaults.standard.set(Date.now, forKey: "sessionCheckpoint")
    }
    private static func loadReports() -> [DailyReport] {
        guard let data = UserDefaults.standard.data(forKey: "dailyReports"),
              let result = try? JSONDecoder().decode([DailyReport].self, from: data) else { return [] }
        return result.sorted { $0.day > $1.day }
    }

    func exportHTML(reports selectedReports: [DailyReport], filename: String) {
        exportURL = nil
        guard !selectedReports.isEmpty else { message = "There is no report data to export yet."; return }
        let safeFilename = filename.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard !safeFilename.isEmpty else { message = "The report filename is not valid."; return }
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
            let directory = documents.appendingPathComponent("ScreenPrecise Reports", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent("\(safeFilename).html")
            let contents = HTMLReportRenderer.render(reports: selectedReports, reportName: reportName,
                breakThreshold: breakDurationSeconds)
            try contents.write(to: destination, atomically: true, encoding: .utf8)
            exportURL = destination
        } catch {
            exportURL = nil
            message = "Could not create the HTML report: \(error.localizedDescription)"
        }
    }

    func loadProduct() async {
        isLoadingProduct = true
        defer { isLoadingProduct = false }
        do {
            let found = try await Product.products(for: [Self.productID]).first {
                $0.id == Self.productID && $0.type == .autoRenewable
            }
            product = found
            guard let found, let subscription = found.subscription else {
                isEligibleForTrial = false
                purchaseUnavailableMessage = "ScreenPrecise Pro is not available in the App Store right now. Free features remain available."
                subscriptionStatusMessage = nil
                return
            }
            let offer = subscription.introductoryOffer
            let accountIsEligible = await subscription.isEligibleForIntroOffer
            isEligibleForTrial = IntroductoryOfferPolicy.shouldAdvertiseFreeTrial(
                accountEligible: accountIsEligible,
                hasFreeTrialOffer: offer?.paymentMode == .freeTrial
            )
            purchaseUnavailableMessage = nil
            await refreshSubscriptionStatus()
        } catch {
            product = nil
            isEligibleForTrial = false
            purchaseUnavailableMessage = "Could not load ScreenPrecise Pro from the App Store. Check your connection and try again. Free features remain available."
            subscriptionStatusMessage = nil
        }
    }
    func purchasePro() async {
        guard let product, product.subscription != nil else {
            message = purchaseUnavailableMessage ?? "ScreenPrecise Pro is not available right now. Free features remain available."; return
        }
        isLoadingPurchase = true; defer { isLoadingPurchase = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let transaction) = result else { message = "Apple could not verify this purchase. Pro access was not granted."; return }
                await refreshEntitlement()
                await transaction.finish()
                message = isPro ? "ScreenPrecise Pro is active." : "Apple confirmed the transaction, but Pro access is not active. Contact Apple Support if this continues."
            case .pending: message = "Purchase approval is pending. Pro will unlock after Apple approves it."
            case .userCancelled: break
            @unknown default: message = "The purchase could not be completed."
            }
        } catch { message = "Purchase failed: \(error.localizedDescription)" }
    }
    func restorePurchases() async {
        do { try await AppStore.sync(); await refreshEntitlement(); message = isPro ? "ScreenPrecise Pro access is restored." : "No active ScreenPrecise Pro purchase was found for this Apple Account." }
        catch { message = "Could not restore purchases: \(error.localizedDescription)" }
    }
    func refreshStoreStatus() async { await refreshEntitlement() }
    private func refreshEntitlement() async {
        var records: [ProEntitlementRecord] = []
        for await result in Transaction.currentEntitlements {
            switch result {
            case .verified(let transaction):
                guard transaction.productID == Self.productID || transaction.productID == Self.legacyProductID else { continue }
                records.append(ProEntitlementRecord(productID: transaction.productID, isVerified: true,
                                                    expirationDate: transaction.expirationDate,
                                                    revocationDate: transaction.revocationDate))
            case .unverified(let transaction, _):
                guard transaction.productID == Self.productID || transaction.productID == Self.legacyProductID else { continue }
                records.append(ProEntitlementRecord(productID: transaction.productID, isVerified: false,
                                                    expirationDate: transaction.expirationDate,
                                                    revocationDate: transaction.revocationDate))
            }
        }
        let wasPro = isPro
        isPro = ProEntitlementPolicy.grantsAccess(records)
        ledger.setHistoryLimit(isPro ? 90 : 7)
        reports = ledger.reports
        persistReport()
        if wasPro != isPro { UserDefaults.standard.set(isPro, forKey: "isPro") }
        await refreshSubscriptionStatus()
    }
    private func refreshSubscriptionStatus() async {
        guard let subscription = product?.subscription else { subscriptionStatusMessage = nil; return }
        do {
            let statuses = try await subscription.status
            for status in statuses {
                guard case .verified(let renewalInfo) = status.renewalInfo else { continue }
                switch status.state {
                case .subscribed:
                    subscriptionStatusMessage = renewalInfo.willAutoRenew
                        ? "Your annual subscription is active and renews automatically."
                        : "Your subscription is active through its paid period. Renewal is canceled; Pro stays active until it expires."
                case .inGracePeriod:
                    subscriptionStatusMessage = "There is a billing issue. Pro remains active during Apple's billing grace period; update your payment method in Subscriptions."
                case .inBillingRetryPeriod:
                    subscriptionStatusMessage = "Apple could not renew your subscription. Update your payment method in Subscriptions to keep Pro active."
                case .expired:
                    subscriptionStatusMessage = "Your subscription expired. Free features are still available."
                case .revoked:
                    subscriptionStatusMessage = "The subscription was refunded or revoked. Pro access is no longer active."
                default:
                    subscriptionStatusMessage = "Apple could not determine the subscription status."
                }
                return
            }
            subscriptionStatusMessage = nil
        } catch {
            subscriptionStatusMessage = "Subscription status is temporarily unavailable. Use Manage Subscription to check your plan."
        }
    }
    private func observeTransactions() async {
        for await result in Transaction.updates {
            guard case .verified(let transaction) = result else {
                message = "Apple sent a transaction that could not be verified. Pro access was not changed."
                continue
            }
            await refreshEntitlement()
            await transaction.finish()
        }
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
