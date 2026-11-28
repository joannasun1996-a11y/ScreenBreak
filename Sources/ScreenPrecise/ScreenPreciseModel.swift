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
    private var ledger: DailyReportLedger
    private var lastTick = Date.now

    init() {
        let defaults = UserDefaults.standard
        focusMinutes = defaults.object(forKey: "focusMinutes") as? Int ?? 120
        breakMinutes = defaults.object(forKey: "breakMinutes") as? Int ?? 10
        cameraEnabled = defaults.object(forKey: "cameraEnabled") as? Bool ?? true
        ledger = DailyReportLedger(reports: Self.loadReports())
        reports = ledger.reports
        session = SessionEngine(focusLimit: TimeInterval(focusMinutes * 60), breakDuration: TimeInterval(breakMinutes * 60))
        if let data = defaults.data(forKey: "activeSession"),
           let restored = try? JSONDecoder().decode(SessionEngine.self, from: data), restored.phase != .stopped {
            session = restored
            let checkpoint = defaults.object(forKey: "sessionCheckpoint") as? Date ?? .now
            ledger.record(.untracked, from: checkpoint, to: .now)
            reports = ledger.reports
            phase = session.phase; focusSeconds = session.focusSeconds; breakSeconds = session.restSeconds
            breaksCompleted = session.breaksCompleted
            lastTick = .now
            scheduleTimer()
            if cameraEnabled { Task { await camera.start() } }
            persistReport()
        }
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
    func stop() {
        timer?.invalidate(); timer = nil; session.stop(); phase = .stopped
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
        #if os(iOS)
        if state != .active {
            camera.stop()
            if isRunning { persistReport(); saveSessionCheckpoint() }
        } else if isRunning {
            lastTick = UserDefaults.standard.object(forKey: "sessionCheckpoint") as? Date ?? lastTick
            if cameraEnabled { Task { await camera.start() } }
            tick()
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
            ledger.record(.untracked, from: start, to: now)
            reports = ledger.reports
            persistReport(); saveSessionCheckpoint()
            return
        }
        let classification = cameraEnabled ? camera.freshLooking(at: now) : nil
        let previousBreakCount = session.breaksCompleted
        let kind = session.tick(seconds: elapsed, looking: classification)
        phase = session.phase; focusSeconds = session.focusSeconds; breakSeconds = session.restSeconds
        breaksCompleted = session.breaksCompleted
        ledger.record(kind, from: start, to: now)
        if session.breaksCompleted > previousBreakCount {
            ledger.recordCompletedBreak(at: now)
            message = "Break complete. Your focus timer has reset."
        }
        reports = ledger.reports
        if Int(now.timeIntervalSince1970) % 15 == 0 { persistReport() }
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
