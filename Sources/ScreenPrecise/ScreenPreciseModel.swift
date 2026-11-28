import Foundation
import SwiftUI
import StoreKit
import Combine
import ScreenPreciseCore
#if os(macOS)
import ServiceManagement
#endif

@MainActor final class ScreenPreciseModel: ObservableObject {
    static let productID = "com.screenprecise.app.pro"
    @Published var focusMinutes: Int { didSet { UserDefaults.standard.set(focusMinutes, forKey: "focusMinutes") } }
    @Published var breakMinutes: Int { didSet { UserDefaults.standard.set(breakMinutes, forKey: "breakMinutes") } }
    @Published var reports: [DailyReport] = []
    @Published var phase: SessionPhase = .stopped
    @Published var focusSeconds: TimeInterval = 0
    @Published var breakSeconds: TimeInterval = 0
    @Published var breaksCompleted = 0
    @Published var cameraEnabled: Bool { didSet { UserDefaults.standard.set(cameraEnabled, forKey: "cameraEnabled") } }
    @Published var isPro = false
    @Published var product: Product?
    @Published var message: String?
    @Published var isLoadingPurchase = false
    #if os(macOS)
    @Published var launchAtLogin = false
    #endif
    let camera = CameraAttentionMonitor()
    private var timer: Timer?
    private var transactionTask: Task<Void, Never>?
    private var session = SessionEngine()
    private var report: DailyReport
    private var currentSegment: ActivityKind?
    private var currentSegmentStart = Date.now
    private var currentSegmentDuration: TimeInterval = 0
    private var lastTick = Date.now

    init() {
        let defaults = UserDefaults.standard
        focusMinutes = defaults.object(forKey: "focusMinutes") as? Int ?? 120
        breakMinutes = defaults.object(forKey: "breakMinutes") as? Int ?? 10
        cameraEnabled = defaults.object(forKey: "cameraEnabled") as? Bool ?? true
        reports = Self.loadReports()
        report = DailyReport(day: Self.dayKey(.now))
        session = SessionEngine(focusLimit: TimeInterval(focusMinutes * 60), breakDuration: TimeInterval(breakMinutes * 60))
        #if os(macOS)
        launchAtLogin = SMAppService.mainApp.status == .enabled
        #endif
        transactionTask = Task { await observeTransactions() }
        Task { await refreshEntitlement(); await loadProduct() }
    }

    deinit { timer?.invalidate(); transactionTask?.cancel() }
    var requiredBreak: TimeInterval { TimeInterval(breakMinutes * 60) + session.breakExtension }
    var cameraState: String { camera.status }
    var isRunning: Bool { phase != .stopped }

    func start() {
        guard phase == .stopped else { return }
        session.focusLimit = TimeInterval(focusMinutes * 60)
        session.breakDuration = TimeInterval(breakMinutes * 60)
        session.start(); phase = session.phase; lastTick = .now
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        if cameraEnabled { Task { await camera.start() } }
    }
    func stop() {
        timer?.invalidate(); timer = nil; session.stop(); phase = .stopped
        camera.stop(); flushSegment(); persistReport()
    }
    func reset() {
        session.reset(); phase = session.phase; focusSeconds = 0; breakSeconds = 0
        flushSegment(); persistReport(); lastTick = .now
    }
    func setCameraEnabled(_ enabled: Bool) {
        cameraEnabled = enabled
        if enabled && isRunning { Task { await camera.start() } }
        else { camera.stop() }
    }
    func handleScene(_ state: ScenePhase) {
        #if os(iOS)
        if state != .active { camera.stop() }
        else if isRunning && cameraEnabled { Task { await camera.start() } }
        #endif
    }

    private func tick() {
        let now = Date.now
        let elapsed = min(max(now.timeIntervalSince(lastTick), 0), 5)
        lastTick = now
        guard isRunning else { return }
        let classification = cameraEnabled ? camera.freshLooking(at: now) : nil
        let previousBreakCount = session.breaksCompleted
        let kind = session.tick(seconds: elapsed, looking: classification)
        phase = session.phase; focusSeconds = session.focusSeconds; breakSeconds = session.restSeconds
        breaksCompleted = session.breaksCompleted
        record(kind, elapsed: elapsed, at: now)
        if session.breaksCompleted > previousBreakCount {
            message = "Break complete. Your focus timer has reset."
        }
        if Int(now.timeIntervalSince1970) % 15 == 0 { persistReport() }
    }
    private func record(_ kind: ActivityKind, elapsed: TimeInterval, at date: Date) {
        let key = Self.dayKey(date)
        if report.day != key { flushSegment(); persistReport(); report = DailyReport(day: key) }
        if currentSegment != kind { flushSegment(); currentSegment = kind; currentSegmentStart = date.addingTimeInterval(-elapsed) }
        currentSegmentDuration += elapsed
    }
    private func flushSegment() {
        if let kind = currentSegment, currentSegmentDuration > 0 {
            report.segments.append(ActivitySegment(kind: kind, startedAt: currentSegmentStart, duration: currentSegmentDuration))
            currentSegment = nil; currentSegmentDuration = 0
        }
    }
    private func persistReport() {
        flushSegment()
        if report.segments.isEmpty { return }
        report.breaksCompleted = breaksCompleted
        if let index = reports.firstIndex(where: { $0.day == report.day }) { reports[index] = report }
        else { reports.insert(report, at: 0) }
        reports = Array(reports.sorted { $0.day > $1.day }.prefix(90))
        if let data = try? JSONEncoder().encode(reports) { UserDefaults.standard.set(data, forKey: "dailyReports") }
    }
    private static func loadReports() -> [DailyReport] {
        guard let data = UserDefaults.standard.data(forKey: "dailyReports"),
              let result = try? JSONDecoder().decode([DailyReport].self, from: data) else { return [] }
        return result.sorted { $0.day > $1.day }
    }
    private static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.calendar = Calendar.current; formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func loadProduct() async {
        do { product = try await Product.products(for: [Self.productID]).first }
        catch { message = "The Pro purchase is unavailable right now." }
    }
    func purchasePro() async {
        guard let product else { message = "The Pro product is not available yet. Configure it in App Store Connect."; return }
        isLoadingPurchase = true; defer { isLoadingPurchase = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let transaction) = result else { message = "Apple could not verify this purchase."; return }
                await transaction.finish(); await refreshEntitlement(); message = isPro ? "ScreenPrecise Pro is unlocked." : nil
            case .pending: message = "Purchase approval is pending."
            case .userCancelled: break
            @unknown default: message = "The purchase could not be completed."
            }
        } catch { message = "Purchase failed: \(error.localizedDescription)" }
    }
    func restorePurchases() async {
        do { try await AppStore.sync(); await refreshEntitlement(); message = isPro ? "Purchases restored." : "No Pro purchase was found for this Apple Account." }
        catch { message = "Could not restore purchases: \(error.localizedDescription)" }
    }
    private func refreshEntitlement() async {
        var entitled = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.productID == Self.productID,
               transaction.revocationDate == nil { entitled = true }
        }
        isPro = entitled
    }
    private func observeTransactions() async {
        for await result in Transaction.updates {
            guard case .verified(let transaction) = result else { continue }
            await transaction.finish(); await refreshEntitlement()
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
