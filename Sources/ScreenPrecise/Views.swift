import SwiftUI
import StoreKit
import ScreenPreciseCore
#if os(macOS)
import ServiceManagement
#endif

@main struct ScreenPreciseApp: App {
    @StateObject private var model = ScreenPreciseModel()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            MainView(model: model)
                #if os(macOS)
                .frame(minWidth: 360, minHeight: 600)
                #endif
                .onChange(of: scenePhase) { _, value in model.handleScene(value) }
        }
        #if os(macOS)
        .defaultSize(width: 700, height: 760)
        #endif
    }
}

struct MainView: View {
    @ObservedObject var model: ScreenPreciseModel
    @Environment(\.openURL) private var openURL
    @State private var selectedTab = 0
    @State private var showingSettings = false
    @State private var showingResetConfirmation = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                HStack {
                    Image(systemName: "eye")
                        .font(.title2.bold()).foregroundStyle(.tint)
                    Text("ScreenPrecise").font(.title2.bold())
                    Spacer()
                    if model.isPro { Label("Pro", systemImage: "sparkles").font(.subheadline.bold()).foregroundStyle(.orange) }
                    Button { showingSettings = true } label: { Image(systemName: "gearshape").font(.title3) }
                        .accessibilityLabel("Settings")
                }
                Picker("ScreenPrecise", selection: $selectedTab) {
                    Text("Timer").tag(0); Text("Reports").tag(1)
                }.pickerStyle(.segmented)
                if selectedTab == 0 { ScrollView { timerContent } } else { ReportsView(model: model) }
                if let notice = model.backgroundResumeNotice {
                    HStack(alignment: .top, spacing: 8) {
                        Label(notice, systemImage: "pause.circle.fill").font(.caption).foregroundStyle(.secondary)
                        Button("Dismiss") { model.backgroundResumeNotice = nil }.font(.caption)
                            .accessibilityLabel("Dismiss background session notice")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Circle().fill(model.camera.freshLooking() == nil ? .gray : model.camera.freshLooking() == true ? .green : .orange)
                        .frame(width: 8, height: 8)
                    Text(model.cameraState).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text("Camera images stay on this device. Attention estimates can be imperfect.")
                    .font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding()
            .sheet(isPresented: $showingSettings) {
                SettingsView(model: model)
                    #if os(macOS)
                    .frame(minWidth: 340, minHeight: 430)
                    #endif
            }
            #if os(iOS)
            .manageSubscriptionsSheet(isPresented: $model.showingManageSubscriptions)
            #endif
            .onChange(of: model.showingManageSubscriptions) { wasShowing, isShowing in
                if wasShowing && !isShowing { Task { await model.refreshStoreStatus() } }
            }
            .alert("ScreenPrecise", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
                Button("OK") { model.message = nil }
            } message: { Text(model.message ?? "") }
            .confirmationDialog("Reset this session?", isPresented: $showingResetConfirmation, titleVisibility: .visible) {
                Button("Reset session data", role: .destructive) { model.reset() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This clears the current session timers and completed-break count. Your saved daily reports will remain.")
            }
        }
    }

    private var timerContent: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text(phaseTitle).font(.headline)
                Text(DurationText.string(model.phase == .resting || model.phase == .breakRequired ? model.breakSeconds : model.focusSeconds))
                    .font(.system(size: 54, weight: .light, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                Text(model.phase == .breakRequired || model.phase == .resting
                     ? "Break goal: \(DurationText.string(model.requiredBreak))"
                     : "Focus goal: \(model.focusMinutes) min")
                    .font(.subheadline).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 22))
            if model.phase == .breakRequired || model.phase == .resting {
                Label("Look away from the screen for your break to count.", systemImage: "eye.slash")
                    .font(.subheadline).multilineTextAlignment(.center).padding(.horizontal)
            } else if model.phase == .focusing {
                Label("Keep ScreenPrecise open and the camera available for attention tracking.", systemImage: "camera")
                    .font(.subheadline).multilineTextAlignment(.center).padding(.horizontal)
            } else {
                Text("Start a focus session when you are ready.").foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Button(model.isRunning ? "Stop session" : "Start focus") {
                    model.isRunning ? model.stop() : model.start()
                }.buttonStyle(.borderedProminent).controlSize(.large)
                if model.isRunning {
                    Button("Reset", role: .destructive) { showingResetConfirmation = true }.buttonStyle(.bordered).controlSize(.large)
                }
            }
            HStack(spacing: 10) {
                metric("Focus", DurationText.string(model.focusSeconds), icon: "hourglass")
                metric("Breaks", "\(model.breaksCompleted)", icon: "checkmark.circle")
            }
            VStack(alignment: .leading, spacing: 7) {
                Label("Camera tracking", systemImage: "camera.fill").font(.subheadline.bold())
                Toggle("Use camera while this session is active", isOn: Binding(
                    get: { model.cameraEnabled }, set: { model.setCameraEnabled($0) }))
                    .font(.subheadline)
                #if os(iOS)
                Text("On iPhone, both the timer and camera pause while ScreenPrecise is suspended. The elapsed background interval is recorded as not tracked when you return.")
                    .font(.caption).foregroundStyle(.secondary)
                #else
                Text("On Mac, tracking can continue while the app is in the background if camera access remains available.")
                    .font(.caption).foregroundStyle(.secondary)
                #endif
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 16))
            if model.cameraEnabled && model.isRunning && model.camera.freshLooking() == nil {
                Label(model.cameraState, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private var phaseTitle: String {
        switch model.phase {
        case .stopped: "Ready"
        case .focusing: "Focus session"
        case .breakRequired: "Break due · look away"
        case .resting: "Taking a break"
        }
    }
    private func manageSubscription() {
        #if os(iOS)
        model.showingManageSubscriptions = true
        #else
        if let url = URL(string: "https://apps.apple.com/account/subscriptions") { openURL(url) }
        #endif
    }
    private func metric(_ title: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit())
        }.frame(maxWidth: .infinity, alignment: .leading).padding()
            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct ReportsView: View {
    @ObservedObject var model: ScreenPreciseModel
    @Environment(\.openURL) private var openURL
    private var visibleReports: [DailyReport] { model.isPro ? model.reports : Array(model.reports.prefix(7)) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Daily reports").font(.title2.bold())
                Text("Screen time is green, short time away is red, completed breaks are blue, and camera downtime is gray.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if visibleReports.isEmpty {
                    ContentUnavailableView("No reports yet", systemImage: "chart.bar.xaxis", description: Text("Start a session to create today's report."))
                }
                ForEach(visibleReports) { report in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack { Text(report.day).font(.headline); Spacer(); Text("\(report.breaksCompleted) breaks").font(.caption).foregroundStyle(.secondary) }
                        ActivityBar(report: report).frame(height: 15)
                        HStack(spacing: 10) {
                            reportTotal("Screen", report.total(for: .screen), color: .green)
                            reportTotal("Away", report.total(for: .away), color: .red)
                        }
                        HStack(spacing: 10) {
                            reportTotal("Break", report.total(for: .breakTime), color: .blue)
                            reportTotal("Untracked", report.total(for: .untracked), color: .gray)
                        }
                    }.padding().background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 16))
                }
                if !model.isPro {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Unlock up to 90 days of reports", systemImage: "sparkles").font(.headline)
                        Text("Pro unlocks up to 90 days of report history. Your reports remain stored locally.").font(.subheadline).foregroundStyle(.secondary)
                        if let terms = model.purchaseTerms { Text(terms).font(.caption).foregroundStyle(.secondary) }
                        else if let unavailable = model.purchaseUnavailableMessage { Text(unavailable).font(.caption).foregroundStyle(.secondary) }
                        else if model.isLoadingProduct { ProgressView("Loading subscription…").font(.caption) }
                        else { Text("Subscription details are unavailable. Free features remain usable.").font(.caption).foregroundStyle(.secondary) }
                        if !model.isPro {
                            Button(model.purchaseButtonTitle) { Task { await model.purchasePro() } }
                                .buttonStyle(.borderedProminent).disabled(model.product == nil || model.isLoadingPurchase)
                        }
                        Button("Restore Purchases") { Task { await model.restorePurchases() } }
                            .buttonStyle(.bordered).disabled(model.isLoadingPurchase)
                        Button("Manage Subscription", action: manageSubscription).buttonStyle(.bordered)
                    }.padding().frame(maxWidth: .infinity, alignment: .leading).background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                }
            }.padding(.vertical, 4)
        }
    }
    private func reportTotal(_ label: String, _ seconds: TimeInterval, color: Color) -> some View {
        HStack(spacing: 4) { Circle().fill(color).frame(width: 7, height: 7); Text("\(label): \(DurationText.string(seconds))") }
            .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func manageSubscription() {
        #if os(iOS)
        model.showingManageSubscriptions = true
        #else
        if let url = URL(string: "https://apps.apple.com/account/subscriptions") { openURL(url) }
        #endif
    }
}

struct ActivityBar: View {
    let report: DailyReport
    private let colors: [ActivityKind: Color] = [.screen: .green, .away: .red, .breakTime: .blue, .untracked: .gray]
    var body: some View {
        GeometryReader { geometry in
            let total = max(report.segments.reduce(0) { $0 + $1.duration }, 1)
            HStack(spacing: 1) {
                ForEach(report.segments) { segment in
                    Rectangle().fill(colors[segment.kind] ?? .gray)
                        .frame(width: max(1, geometry.size.width * segment.duration / total))
                        .accessibilityLabel("\(segment.kind.title), \(DurationText.string(segment.duration))")
                }
            }.clipShape(Capsule())
        }
        .accessibilityElement(children: .contain)
    }
}

struct SettingsView: View {
    @ObservedObject var model: ScreenPreciseModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var body: some View {
        NavigationStack {
            Form {
                Section("Timer") {
                    Stepper("Focus limit: \(model.focusMinutes) minutes", value: $model.focusMinutes, in: 1...480, step: 5)
                        .disabled(model.isRunning)
                    Stepper("Break duration: \(model.breakMinutes) minutes", value: $model.breakMinutes, in: 1...120)
                        .disabled(model.isRunning)
                    Text("A break resets focus time after you look away continuously for the selected duration.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Camera and privacy") {
                    Text("ScreenPrecise checks face direction and eye landmarks on this device. It does not save or upload camera frames. Detection is an estimate, not medical or precise eye tracking.")
                        .font(.subheadline)
                    #if os(iOS)
                    Text("iOS suspends ordinary apps in the background. Camera detection stops when ScreenPrecise is backgrounded and resumes only while it is open in the foreground.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    #else
                    Toggle("Open ScreenPrecise when you sign in", isOn: Binding(
                        get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                    Text("macOS asks permission before camera use. Camera operation while the app is minimized depends on system camera availability and user permission. The app uses the App Sandbox and camera entitlement.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    #endif
                }
                Section("ScreenPrecise Pro") {
                    Label(model.isPro ? "Pro is active" : "Annual subscription", systemImage: model.isPro ? "checkmark.seal.fill" : "sparkles")
                    if let terms = model.purchaseTerms { Text(terms).font(.subheadline) }
                    else if model.isLoadingProduct { ProgressView("Loading subscription…") }
                    if let status = model.subscriptionStatusMessage { Text(status).font(.subheadline).foregroundStyle(.secondary) }
                    if let unavailable = model.purchaseUnavailableMessage { Text(unavailable).font(.subheadline).foregroundStyle(.secondary) }
                    if !model.isPro {
                        Button(model.purchaseButtonTitle) { Task { await model.purchasePro() } }
                            .disabled(model.product == nil || model.isLoadingPurchase)
                    }
                    Button("Restore purchases") { Task { await model.restorePurchases() } }
                    Button("Manage Subscription", action: manageSubscription)
                    Text("Annual plan product: \(ScreenPreciseModel.productID). Any existing one-time purchase under \(ScreenPreciseModel.legacyProductID) remains grandfathered.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
    private func manageSubscription() {
        #if os(iOS)
        model.showingManageSubscriptions = true
        #else
        if let url = URL(string: "https://apps.apple.com/account/subscriptions") { openURL(url) }
        #endif
    }
}
