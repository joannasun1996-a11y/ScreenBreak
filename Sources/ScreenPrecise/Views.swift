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
    @State private var activeSheet: MainSheet?
    @State private var showingResetConfirmation = false
    @State private var showingCameraPreview = false
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false
    private enum MainSheet: String, Identifiable, Equatable { case settings, tutorial; var id: String { rawValue } }
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                HStack {
                    Image(systemName: "eye")
                        .font(.title2.bold()).foregroundStyle(.tint)
                    Text("ScreenPrecise").font(.title2.bold())
                    Spacer()
                    if model.isPro { Label("Pro", systemImage: "sparkles").font(.subheadline.bold()).foregroundStyle(.orange) }
                    Button { activeSheet = .tutorial } label: { Image(systemName: "questionmark.circle").font(.title3) }
                        .accessibilityLabel("How ScreenPrecise works")
                    Button { activeSheet = .settings } label: { Image(systemName: "gearshape").font(.title3) }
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
            .sheet(item: $activeSheet) { page in
                Group {
                    if page == .settings { SettingsView(model: model) }
                    else { WelcomeView { hasSeenWelcome = true; activeSheet = nil } }
                }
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
            .onAppear { if !hasSeenWelcome { activeSheet = .tutorial } }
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
                     : "Focus goal: \(DurationText.string(model.focusLimitSeconds))")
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
            if model.cameraEnabled {
                Button(showingCameraPreview ? "Hide camera preview" : "Show camera preview") {
                    showingCameraPreview.toggle()
                    if showingCameraPreview && !model.isRunning { Task { await model.camera.start() } }
                    if !showingCameraPreview && !model.isRunning { model.camera.stop() }
                }
                .accessibilityHint("Shows a live camera preview on this device only. The preview is not saved or uploaded.")
                if showingCameraPreview {
                    if let capture = model.camera.previewSession {
                        CameraPreviewView(session: capture)
                            .frame(height: 210)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .accessibilityLabel("Live camera preview, processed on this device")
                    } else {
                        Label(model.cameraState, systemImage: "camera.badge.ellipsis")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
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
    @State private var searchText = ""
    @State private var selectedReport: DailyReport?
    @State private var shareURL: URL?
    private var visibleReports: [DailyReport] { model.isPro ? model.reports : Array(model.reports.prefix(7)) }
    private var matchingReports: [DailyReport] { DailyReportSearch.filter(visibleReports, query: searchText) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Daily reports").font(.title2.bold())
                Text("Green is screen time, red is short time away, blue is a completed break, and gray is untracked.")
                    .font(.subheadline).foregroundStyle(.secondary)
                TextField("Search report dates", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Search report history by date")
                HStack {
                    Menu("Export HTML") {
                        Button("Today") { export(reports: visibleReports.filter { $0.day == todayKey }, filename: "ScreenPrecise-report-\(todayKey)") }
                        Button("Last 7 available days") { export(reports: Array(visibleReports.prefix(7)), filename: "ScreenPrecise-reports-last-7-days") }
                        Button("All available reports") { export(reports: visibleReports, filename: "ScreenPrecise-reports-all") }
                    }
                    .disabled(visibleReports.isEmpty)
                    if let shareURL {
                        ShareLink(item: shareURL, preview: SharePreview("ScreenPrecise HTML report")) {
                            Label("Share or email", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityHint("Use the system share sheet to save the report or send it with an email account configured on this device.")
                    }
                }
                if visibleReports.isEmpty {
                    ContentUnavailableView("No reports yet", systemImage: "chart.bar.xaxis", description: Text("Start a session to create today's report."))
                } else if matchingReports.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
                ForEach(matchingReports) { report in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(report.day).font(.headline)
                            Spacer()
                            Text("\(report.breaksCompleted) breaks").font(.caption).foregroundStyle(.secondary)
                        }
                        ActivityBar(report: report, breakThreshold: model.breakDurationSeconds).frame(height: 16)
                        HStack(spacing: 10) {
                            reportTotal("Screen", projectedTotal(report, .screen), color: .green)
                            reportTotal("Away", projectedTotal(report, .away), color: .red)
                        }
                        HStack(spacing: 10) {
                            reportTotal("Break", projectedTotal(report, .breakTime), color: .blue)
                            reportTotal("Untracked", projectedTotal(report, .untracked), color: .gray)
                        }
                        HStack {
                            Button("View hourly details") { selectedReport = report }
                                .accessibilityHint("Opens a horizontally scrollable hourly timeline and detailed activity list.")
                            Spacer()
                            Button("Export this day") { export(reports: [report], filename: "ScreenPrecise-report-\(report.day)") }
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
        .sheet(item: $selectedReport) { report in
            ReportDetailView(report: report, breakThreshold: model.breakDurationSeconds,
                             reportName: model.reportName) {
                model.exportHTML(reports: [report], filename: "ScreenPrecise-report-\(report.day)")
                return model.exportURL
            }
            #if os(macOS)
            .frame(minWidth: 600, minHeight: 650)
            #endif
        }
    }
    private func reportTotal(_ label: String, _ seconds: TimeInterval, color: Color) -> some View {
        HStack(spacing: 4) { Circle().fill(color).frame(width: 7, height: 7); Text("\(label): \(DurationText.string(seconds))") }
            .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var todayKey: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    private func projectedTotal(_ report: DailyReport, _ kind: ActivityKind) -> TimeInterval {
        ReportTimelineProjection.segments(from: report, defaultBreakThreshold: model.breakDurationSeconds)
            .filter { $0.kind == kind }.reduce(0) { $0 + $1.duration }
    }
    private func export(reports: [DailyReport], filename: String) {
        guard !reports.isEmpty else { model.message = "There is no report data to export yet."; return }
        model.exportHTML(reports: reports, filename: filename)
        shareURL = model.exportURL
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
    let breakThreshold: TimeInterval
    private let colors: [ActivityKind: Color] = [.screen: .green, .away: .red, .breakTime: .blue, .untracked: .gray]
    var body: some View {
        GeometryReader { geometry in
            let segments = ReportTimelineProjection.segments(from: report, defaultBreakThreshold: breakThreshold)
            let rangeStart = segments.first?.startedAt ?? .now
            let rangeEnd = segments.last?.endedAt ?? rangeStart.addingTimeInterval(1)
            let total = max(rangeEnd.timeIntervalSince(rangeStart), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                ForEach(segments) { segment in
                    Rectangle().fill(colors[segment.kind] ?? .gray)
                        .frame(width: max(1, geometry.size.width * segment.duration / total))
                        .offset(x: geometry.size.width * segment.startedAt.timeIntervalSince(rangeStart) / total)
                        .accessibilityLabel("\(segment.kind.title), \(DurationText.string(segment.duration))")
                }
            }.clipShape(Capsule())
        }
        .accessibilityElement(children: .contain)
    }
}

struct ReportDetailView: View {
    let report: DailyReport
    let breakThreshold: TimeInterval
    let reportName: String
    let onExport: () -> URL?
    @Environment(\.dismiss) private var dismiss
    @State private var shareURL: URL?
    private var segments: [ReportTimelineSegment] {
        ReportTimelineProjection.segments(from: report, defaultBreakThreshold: breakThreshold)
    }
    private let colors: [ActivityKind: Color] = [.screen: .green, .away: .red, .breakTime: .blue, .untracked: .gray]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("\(reportName.isEmpty ? "ScreenPrecise" : reportName) · \(report.day)")
                        .font(.title2.bold())
                    Text("Hourly timeline · swipe or scroll sideways to review the day. Green = screen, red = short away, blue = full break, gray = not tracked.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ReportHourlyTimeline(segments: segments)
                    Text("Activity details").font(.headline)
                    if segments.isEmpty {
                        ContentUnavailableView("No activity recorded", systemImage: "chart.bar.xaxis")
                    } else {
                        ForEach(segments) { segment in
                            HStack(alignment: .top, spacing: 10) {
                                Circle().fill(colors[segment.kind] ?? .gray).frame(width: 10, height: 10).padding(.top, 5)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(segment.kind.title).font(.subheadline.bold())
                                    Text("\(segment.startedAt.formatted(date: .omitted, time: .shortened)) – \(segment.endedAt.formatted(date: .omitted, time: .shortened)) · \(DurationText.string(segment.duration))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    HStack {
                        Button("Export HTML") { shareURL = onExport() }
                        if let shareURL {
                            ShareLink(item: shareURL, preview: SharePreview("ScreenPrecise report for \(report.day)")) {
                                Label("Share or email", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                    Text("Manual sharing uses the Apple system share sheet. Choose Mail to send the HTML report with an email account configured on this device, or choose Files to save it. ScreenPrecise does not store email passwords or send messages in the background.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding()
            }
            .navigationTitle("Report details")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ReportHourlyTimeline: View {
    let segments: [ReportTimelineSegment]
    private let colors: [ActivityKind: Color] = [.screen: .green, .away: .red, .breakTime: .blue, .untracked: .gray]
    private var hours: [Date] {
        guard let first = segments.first?.startedAt,
              let last = segments.last?.endedAt.addingTimeInterval(-0.001) else { return [] }
        let calendar = Calendar.current
        var cursor = calendar.dateInterval(of: .hour, for: first)?.start ?? first
        let lastHour = calendar.dateInterval(of: .hour, for: last)?.start ?? last
        var result: [Date] = []
        while cursor <= lastHour && result.count < 48 {
            result.append(cursor)
            guard let next = calendar.date(byAdding: .hour, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        return result
    }

    var body: some View {
        GeometryReader { geometry in
            let pageWidth = max(320, geometry.size.width)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(hours.enumerated()), id: \.offset) { index, hour in
                        hourPage(hour, index: index, width: pageWidth)
                    }
                }.scrollTargetLayout()
            }
            .scrollIndicators(.visible)
            .scrollTargetBehavior(.paging)
        }
        .frame(height: 115)
        .accessibilityLabel("Scrollable hourly activity timeline")
    }

    private func hourPage(_ hour: Date, index: Int, width: CGFloat) -> some View {
        let end = Calendar.current.date(byAdding: .hour, value: 1, to: hour) ?? hour.addingTimeInterval(3600)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(hour.formatted(date: .omitted, time: .shortened)).font(.headline)
                Spacer()
                Text("Hour \(index + 1) of \(hours.count)").font(.caption).foregroundStyle(.secondary)
            }
            HStack { Text("\(hour.formatted(date: .omitted, time: .shortened))"); Spacer(); Text("\(hour.addingTimeInterval(1800).formatted(date: .omitted, time: .shortened))"); Spacer(); Text("\(end.formatted(date: .omitted, time: .shortened))") }
                .font(.caption2).foregroundStyle(.secondary)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                    Rectangle().fill(.secondary.opacity(0.55)).frame(width: 1).offset(x: geometry.size.width / 2)
                    ForEach(segments) { segment in
                        let clippedStart = max(segment.startedAt, hour)
                        let clippedEnd = min(segment.endedAt, end)
                        if clippedEnd > clippedStart {
                            let left = geometry.size.width * CGFloat(clippedStart.timeIntervalSince(hour) / 3600)
                            let width = max(2, geometry.size.width * CGFloat(clippedEnd.timeIntervalSince(clippedStart) / 3600))
                            Rectangle().fill(colors[segment.kind] ?? .gray)
                                .frame(width: width, height: 32).offset(x: left)
                                .accessibilityLabel("\(segment.kind.title), \(DurationText.string(clippedEnd.timeIntervalSince(clippedStart)))")
                                .help("\(segment.kind.title): \(clippedStart.formatted(date: .omitted, time: .shortened))–\(clippedEnd.formatted(date: .omitted, time: .shortened))")
                        }
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 6))
            }.frame(height: 32)
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct WelcomeView: View {
    let onFinish: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("ScreenPrecise", systemImage: "eye").font(.largeTitle.bold())
                    Text("A simple guide to sessions, breaks, and your reports.").foregroundStyle(.secondary)
                    guide("1. Focus time", "On-device camera analysis estimates whether your face and eyes are oriented toward the screen. It is an approximation, not medical or precise eye tracking.")
                    guide("2. Required breaks", "When your focus limit is reached, look away continuously for the configured break. A glance can interrupt required break progress; longer glances can add time.")
                    guide("3. Report colors", "Green means looking at the screen. Red means a short away interval. Blue means the configured break threshold was reached. Gray means the camera or app could not track that period.")
                    guide("4. Camera privacy", "Camera frames are analyzed on this device and are not saved or uploaded by ScreenPrecise. The preview appears only when you choose to show it.")
                    #if os(iOS)
                    guide("5. iPhone background limits", "iOS suspends ordinary apps. Camera monitoring stops in the background; that interval is marked not tracked when you return.")
                    #else
                    guide("5. Mac background behavior", "macOS may keep the session and camera active while the app is minimized, subject to camera permission, system availability, and login-item settings.")
                    #endif
                    guide("6. Reports", "Search saved days, inspect the hourly timeline, and export HTML. Use the system share sheet to save a report or send it with your configured Mail account.")
                }.padding()
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Get started", action: onFinish) } }
        }
        #if os(iOS)
        .presentationDetents([.large])
        #endif
    }
    private func guide(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            Text(body).font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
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
                    HStack {
                        Text("Focus limit")
                        Spacer()
                        TextField("Seconds", value: $model.focusLimitSeconds,
                                  format: .number.precision(.fractionLength(0)))
                            .multilineTextAlignment(.trailing).frame(maxWidth: 115)
                        Text("seconds").foregroundStyle(.secondary)
                    }.disabled(model.isRunning)
                    HStack {
                        Text("Break duration")
                        Spacer()
                        TextField("Seconds", value: $model.breakDurationSeconds,
                                  format: .number.precision(.fractionLength(0)))
                            .multilineTextAlignment(.trailing).frame(maxWidth: 115)
                        Text("seconds").foregroundStyle(.secondary)
                    }.disabled(model.isRunning)
                    Text("Focus: 1 second–24 hours. Break: 1 second–4 hours. Changes apply to the next timer interval; stop the session before editing.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("20 min / 20 sec") { model.focusLimitSeconds = 1_200; model.breakDurationSeconds = 20 }
                        Button("2 hr / 10 min") { model.focusLimitSeconds = 7_200; model.breakDurationSeconds = 600 }
                        Button("50 min / 10 min") { model.focusLimitSeconds = 3_000; model.breakDurationSeconds = 600 }
                    }.disabled(model.isRunning)
                    Text("A required break resets focus after you look away continuously for the configured duration. Camera-unavailable time is treated as unknown.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Reports") {
                    TextField("Report name (optional)", text: $model.reportName)
                        .accessibilityLabel("Name shown on exported reports")
                    Text("Reports stay on this device. Export HTML and use the system share sheet to save a file or manually email it using an account configured in Mail. ScreenPrecise does not store mail passwords, send scheduled email, or send in the background.")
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
