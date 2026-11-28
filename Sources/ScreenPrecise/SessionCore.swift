import Foundation

public enum ActivityKind: String, Codable, CaseIterable, Identifiable {
    case screen, away, breakTime, untracked
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .screen: "Looking at screen"
        case .away: "Short time away"
        case .breakTime: "Break time"
        case .untracked: "Not tracked"
        }
    }
}
public struct ActivitySegment: Codable, Identifiable, Equatable {
    public var id: UUID
    public var kind: ActivityKind
    public var startedAt: Date
    public var duration: TimeInterval
    public init(id: UUID = UUID(), kind: ActivityKind, startedAt: Date, duration: TimeInterval) {
        self.id = id; self.kind = kind; self.startedAt = startedAt; self.duration = duration
    }
}
public struct DailyReport: Codable, Identifiable, Equatable {
    public var id: String { day }
    public var day: String
    public var segments: [ActivitySegment]
    public var breaksCompleted: Int
    public init(day: String, segments: [ActivitySegment] = [], breaksCompleted: Int = 0) {
        self.day = day; self.segments = segments; self.breaksCompleted = breaksCompleted
    }
    public func total(for kind: ActivityKind) -> TimeInterval {
        segments.filter { $0.kind == kind }.reduce(0) { $0 + $1.duration }
    }
}

/// A StoreKit entitlement reduced to values that can be tested without an Apple account.
public struct ProEntitlementRecord: Equatable {
    public let productID: String
    public let isVerified: Bool
    public let expirationDate: Date?
    public let revocationDate: Date?

    public init(productID: String, isVerified: Bool, expirationDate: Date? = nil, revocationDate: Date? = nil) {
        self.productID = productID
        self.isVerified = isVerified
        self.expirationDate = expirationDate
        self.revocationDate = revocationDate
    }
}

public enum ProEntitlementPolicy {
    public static let legacyProductID = "com.screenprecise.app.pro"
    public static let annualProductID = "com.screenprecise.app.pro.yearly"

    /// Legacy one-time purchases remain permanent. Annual access lasts through its verified expiration,
    /// even if auto-renewal has been canceled; revoked or unverified transactions never grant access.
    public static func grantsAccess(_ records: [ProEntitlementRecord], at date: Date = .now) -> Bool {
        records.contains { record in
            guard record.isVerified, record.revocationDate == nil else { return false }
            if record.productID == legacyProductID { return true }
            guard record.productID == annualProductID, let expiration = record.expirationDate else { return false }
            return expiration > date
        }
    }
}

public enum IntroductoryOfferPolicy {
    /// StoreKit still determines purchase eligibility; this gates only the app's claim that a trial is available.
    public static func shouldAdvertiseFreeTrial(accountEligible: Bool, hasFreeTrialOffer: Bool) -> Bool {
        accountEligible && hasFreeTrialOffer
    }
}

/// Accumulates persisted reports and splits intervals at local midnight.
public struct DailyReportLedger {
    public private(set) var reports: [DailyReport]
    private let calendar: Calendar
    private let historyLimit: Int
    public init(reports: [DailyReport] = [], calendar: Calendar = .current, historyLimit: Int = 90) {
        self.reports = reports; self.calendar = calendar; self.historyLimit = max(1, historyLimit); normalize()
    }
    public mutating func record(_ kind: ActivityKind, from start: Date, to end: Date) {
        guard end > start else { return }
        var cursor = start
        while cursor < end {
            guard let interval = calendar.dateInterval(of: .day, for: cursor) else { break }
            let sliceEnd = min(end, interval.end)
            let key = Self.dayKey(cursor, calendar: calendar)
            if let index = reports.firstIndex(where: { $0.day == key }) {
                var report = reports[index]
                if let last = report.segments.last, last.kind == kind,
                   abs(last.startedAt.addingTimeInterval(last.duration).timeIntervalSince(cursor)) < 0.001 {
                    report.segments[report.segments.count - 1].duration += sliceEnd.timeIntervalSince(cursor)
                } else {
                    report.segments.append(ActivitySegment(kind: kind, startedAt: cursor, duration: sliceEnd.timeIntervalSince(cursor)))
                }
                reports[index] = report
            } else {
                reports.append(DailyReport(day: key, segments: [ActivitySegment(kind: kind, startedAt: cursor, duration: sliceEnd.timeIntervalSince(cursor))]))
            }
            cursor = sliceEnd
        }
        normalize()
    }
    public mutating func recordCompletedBreak(at date: Date) {
        let key = Self.dayKey(date, calendar: calendar)
        if let index = reports.firstIndex(where: { $0.day == key }) { reports[index].breaksCompleted += 1 }
        else { reports.append(DailyReport(day: key, breaksCompleted: 1)) }
        normalize()
    }
    private mutating func normalize() { reports = Array(reports.sorted { $0.day > $1.day }.prefix(historyLimit)) }
    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

public enum SessionPhase: String, Codable, Equatable { case stopped, focusing, breakRequired, resting }
public struct SessionEngine: Codable {
    public private(set) var phase: SessionPhase = .stopped
    public private(set) var focusSeconds: TimeInterval = 0
    public private(set) var restSeconds: TimeInterval = 0
    public private(set) var breaksCompleted = 0
    public private(set) var strikes = 0
    public private(set) var breakExtension: TimeInterval = 0
    private var lookRun: TimeInterval = 0
    private var awayRun: TimeInterval = 0
    private var settleRemaining: TimeInterval = 0
    private var lookSincePenalty: TimeInterval = 0
    private var glanceCounted = false
    private var prolongedLookHandled = false
    public var focusLimit: TimeInterval
    public var breakDuration: TimeInterval
    public init(focusLimit: TimeInterval = 7_200, breakDuration: TimeInterval = 600) {
        self.focusLimit = max(1, focusLimit); self.breakDuration = max(1, breakDuration)
    }
    public mutating func start() { phase = SessionPhase.focusing }
    public mutating func stop() { phase = .stopped }
    public mutating func reset() {
        focusSeconds = 0; restSeconds = 0; breaksCompleted = 0; strikes = 0; breakExtension = 0
        lookRun = 0; awayRun = 0; settleRemaining = 0; lookSincePenalty = 0
        glanceCounted = false; prolongedLookHandled = false; phase = .focusing
    }
    /// Unknown camera time never counts as focus or break time.
    @discardableResult public mutating func tick(seconds raw: TimeInterval = 1, looking: Bool?) -> ActivityKind {
        guard raw.isFinite else { return .untracked }
        let seconds = min(max(0, raw), 10)
        guard phase != .stopped else { return .untracked }
        guard let looking else { return .untracked }
        if phase == .focusing {
            if looking {
                focusSeconds += seconds; awayRun = 0
                if focusSeconds >= focusLimit { phase = .breakRequired; restSeconds = 0; lookRun = 0 }
                return .screen
            }
            awayRun += seconds
            if awayRun >= breakDuration {
                focusSeconds = 0; awayRun = 0; breaksCompleted += 1
                return .breakTime
            }
            return .away
        }
        guard phase == .breakRequired || phase == .resting else { return .untracked }
        if looking {
            phase = .breakRequired; lookRun += seconds; lookSincePenalty += seconds; awayRun = 0
            if lookRun >= 3 {
                restSeconds = 0; settleRemaining = 10; strikes = 0; prolongedLookHandled = true
            } else if lookRun >= 1 && !glanceCounted {
                strikes += 1; glanceCounted = true
                if strikes >= 3 { breakExtension += 2 * lookSincePenalty; lookSincePenalty = 0; strikes = 0 }
            }
            return .screen
        }
        let justLooked = lookRun > 0
        if justLooked && !prolongedLookHandled { settleRemaining = 10 }
        lookRun = 0; glanceCounted = false; prolongedLookHandled = false; phase = SessionPhase.resting
        if settleRemaining > 0 { settleRemaining = max(0, settleRemaining - seconds); return .away }
        awayRun += seconds; restSeconds += seconds
        if restSeconds >= breakDuration + breakExtension {
            phase = .focusing; focusSeconds = 0; restSeconds = 0; breakExtension = 0; awayRun = 0; strikes = 0; lookSincePenalty = 0; lookRun = 0; settleRemaining = 0; glanceCounted = false; prolongedLookHandled = false
            breaksCompleted += 1
            return .breakTime
        }
        return .breakTime
    }
}
public enum DurationText {
    public static func string(_ value: TimeInterval) -> String {
        let total = max(0, Int(value.rounded()))
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
