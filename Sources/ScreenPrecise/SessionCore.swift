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
    public var isRequiredBreak: Bool
    public var breakThresholdSeconds: TimeInterval?
    public init(id: UUID = UUID(), kind: ActivityKind, startedAt: Date, duration: TimeInterval,
                isRequiredBreak: Bool = false, breakThresholdSeconds: TimeInterval? = nil) {
        self.id = id; self.kind = kind; self.startedAt = startedAt; self.duration = duration
        self.isRequiredBreak = isRequiredBreak; self.breakThresholdSeconds = breakThresholdSeconds
    }
    private enum CodingKeys: String, CodingKey { case id, kind, startedAt, duration, isRequiredBreak, breakThresholdSeconds }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try values.decode(ActivityKind.self, forKey: .kind)
        startedAt = try values.decode(Date.self, forKey: .startedAt)
        duration = try values.decode(TimeInterval.self, forKey: .duration)
        isRequiredBreak = try values.decodeIfPresent(Bool.self, forKey: .isRequiredBreak) ?? false
        breakThresholdSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .breakThresholdSeconds)
    }
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id); try values.encode(kind, forKey: .kind)
        try values.encode(startedAt, forKey: .startedAt); try values.encode(duration, forKey: .duration)
        try values.encode(isRequiredBreak, forKey: .isRequiredBreak)
        try values.encodeIfPresent(breakThresholdSeconds, forKey: .breakThresholdSeconds)
    }
}
public struct DailyReport: Codable, Identifiable, Equatable {
    public var id: String { day }
    public var day: String
    public var segments: [ActivitySegment]
    public var breaksCompleted: Int
    public var strikes: Int
    public init(day: String, segments: [ActivitySegment] = [], breaksCompleted: Int = 0, strikes: Int = 0) {
        self.day = day; self.segments = segments; self.breaksCompleted = breaksCompleted
        self.strikes = max(0, strikes)
    }
    private enum CodingKeys: String, CodingKey { case day, segments, breaksCompleted, strikes }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        day = try values.decode(String.self, forKey: .day)
        segments = try values.decodeIfPresent([ActivitySegment].self, forKey: .segments) ?? []
        breaksCompleted = max(0, try values.decodeIfPresent(Int.self, forKey: .breaksCompleted) ?? 0)
        strikes = max(0, try values.decodeIfPresent(Int.self, forKey: .strikes) ?? 0)
    }
    public func total(for kind: ActivityKind) -> TimeInterval {
        segments.filter { $0.kind == kind }.reduce(0) { $0 + $1.duration }
    }
}

/// Accumulates persisted reports and splits intervals at local midnight.
public struct DailyReportLedger {
    public private(set) var reports: [DailyReport]
    private let calendar: Calendar
    public init(reports: [DailyReport] = [], calendar: Calendar = .current) {
        self.reports = reports; self.calendar = calendar; normalize()
    }
    public mutating func record(_ kind: ActivityKind, from start: Date, to end: Date,
                                isRequiredBreak: Bool = false, breakThresholdSeconds: TimeInterval? = nil) {
        guard end > start else { return }
        var cursor = start
        while cursor < end {
            guard let interval = calendar.dateInterval(of: .day, for: cursor) else { break }
            let sliceEnd = min(end, interval.end)
            let key = Self.dayKey(cursor, calendar: calendar)
            if let index = reports.firstIndex(where: { $0.day == key }) {
                var report = reports[index]
                if let last = report.segments.last, last.kind == kind,
                   last.isRequiredBreak == isRequiredBreak,
                   last.breakThresholdSeconds == breakThresholdSeconds,
                   abs(last.startedAt.addingTimeInterval(last.duration).timeIntervalSince(cursor)) < 0.001 {
                    report.segments[report.segments.count - 1].duration += sliceEnd.timeIntervalSince(cursor)
                } else {
                    report.segments.append(ActivitySegment(kind: kind, startedAt: cursor,
                        duration: sliceEnd.timeIntervalSince(cursor), isRequiredBreak: isRequiredBreak,
                        breakThresholdSeconds: breakThresholdSeconds))
                }
                reports[index] = report
            } else {
                reports.append(DailyReport(day: key, segments: [ActivitySegment(kind: kind, startedAt: cursor,
                    duration: sliceEnd.timeIntervalSince(cursor), isRequiredBreak: isRequiredBreak,
                    breakThresholdSeconds: breakThresholdSeconds)]))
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
    public mutating func recordStrike(at date: Date, count: Int = 1) {
        guard count > 0 else { return }
        let key = Self.dayKey(date, calendar: calendar)
        if let index = reports.firstIndex(where: { $0.day == key }) { reports[index].strikes += count }
        else { reports.append(DailyReport(day: key, strikes: count)) }
        normalize()
    }
    private mutating func normalize() { reports.sort { $0.day > $1.day } }
    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// Atomic local storage for full report history. Legacy reports are migrated from the existing
/// UserDefaults payload once, without removing that payload until the file write succeeds.
public enum DailyReportPersistence {
    public static func load(from fileURL: URL, legacyData: Data? = nil) throws -> [DailyReport] {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            return try JSONDecoder().decode([DailyReport].self, from: data).sorted { $0.day > $1.day }
        }
        guard let legacyData else { return [] }
        let reports = try JSONDecoder().decode([DailyReport].self, from: legacyData).sorted { $0.day > $1.day }
        try save(reports, to: fileURL)
        return reports
    }

    public static func save(_ reports: [DailyReport], to fileURL: URL) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true, attributes: nil)
        let data = try JSONEncoder().encode(reports.sorted { $0.day > $1.day })
        try data.write(to: fileURL, options: .atomic)
    }
}

public enum SessionPhase: String, Codable, Equatable { case stopped, focusing, breakRequired, resting }
public enum BreakNotificationPolicy {
    public static func shouldSchedule(previousPhase: SessionPhase, currentPhase: SessionPhase,
                                      sessionIsRunning: Bool) -> Bool {
        sessionIsRunning && previousPhase == .focusing && currentPhase == .breakRequired
    }

    public static func shouldCancel(sessionIsRunning: Bool, previousBreakCount: Int,
                                    currentBreakCount: Int) -> Bool {
        !sessionIsRunning || currentBreakCount > previousBreakCount
    }
}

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
    private var lookSincePenaltyAtLastPenalty: TimeInterval = 0
    private var glanceCounted = false
    private var prolongedLookHandled = false
    private var awayResetDone = false
    private var awayLookConfirm: TimeInterval = 0
    private var awayResetEventPending = false
    private var strikeEventsPending = 0
    public var focusLimit: TimeInterval
    public var breakDuration: TimeInterval
    public init(focusLimit: TimeInterval = 7_200, breakDuration: TimeInterval = 600) {
        self.focusLimit = max(1, focusLimit); self.breakDuration = max(1, breakDuration)
    }
    private enum CodingKeys: String, CodingKey {
        case phase, focusSeconds, restSeconds, breaksCompleted, strikes, breakExtension
        case lookRun, awayRun, settleRemaining, lookSincePenalty, lookSincePenaltyAtLastPenalty
        case glanceCounted, prolongedLookHandled, awayResetDone, awayLookConfirm, awayResetEventPending
        case focusLimit, breakDuration, strikeEventsPending
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        phase = try values.decodeIfPresent(SessionPhase.self, forKey: .phase) ?? .stopped
        focusSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .focusSeconds) ?? 0
        restSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .restSeconds) ?? 0
        breaksCompleted = try values.decodeIfPresent(Int.self, forKey: .breaksCompleted) ?? 0
        strikes = try values.decodeIfPresent(Int.self, forKey: .strikes) ?? 0
        breakExtension = try values.decodeIfPresent(TimeInterval.self, forKey: .breakExtension) ?? 0
        lookRun = try values.decodeIfPresent(TimeInterval.self, forKey: .lookRun) ?? 0
        awayRun = try values.decodeIfPresent(TimeInterval.self, forKey: .awayRun) ?? 0
        settleRemaining = try values.decodeIfPresent(TimeInterval.self, forKey: .settleRemaining) ?? 0
        lookSincePenalty = try values.decodeIfPresent(TimeInterval.self, forKey: .lookSincePenalty) ?? 0
        lookSincePenaltyAtLastPenalty = try values.decodeIfPresent(TimeInterval.self, forKey: .lookSincePenaltyAtLastPenalty) ?? 0
        glanceCounted = try values.decodeIfPresent(Bool.self, forKey: .glanceCounted) ?? false
        prolongedLookHandled = try values.decodeIfPresent(Bool.self, forKey: .prolongedLookHandled) ?? false
        awayResetDone = try values.decodeIfPresent(Bool.self, forKey: .awayResetDone) ?? false
        awayLookConfirm = try values.decodeIfPresent(TimeInterval.self, forKey: .awayLookConfirm) ?? 0
        awayResetEventPending = try values.decodeIfPresent(Bool.self, forKey: .awayResetEventPending) ?? false
        strikeEventsPending = max(0, try values.decodeIfPresent(Int.self, forKey: .strikeEventsPending) ?? 0)
        focusLimit = max(1, try values.decodeIfPresent(TimeInterval.self, forKey: .focusLimit) ?? 7_200)
        breakDuration = max(1, try values.decodeIfPresent(TimeInterval.self, forKey: .breakDuration) ?? 600)
    }
    public mutating func start() { phase = SessionPhase.focusing }
    public mutating func stop() { phase = .stopped }
    public mutating func reset() {
        focusSeconds = 0; restSeconds = 0; breaksCompleted = 0; strikes = 0; breakExtension = 0
        lookRun = 0; awayRun = 0; settleRemaining = 0; lookSincePenalty = 0
        lookSincePenaltyAtLastPenalty = 0
        awayResetDone = false; awayLookConfirm = 0
        awayResetEventPending = false
        strikeEventsPending = 0
        glanceCounted = false; prolongedLookHandled = false; phase = .focusing
    }
    /// Unknown camera time never counts as focus or break time.
    @discardableResult public mutating func tick(seconds raw: TimeInterval = 1, looking: Bool?) -> ActivityKind {
        guard raw.isFinite else { return .untracked }
        // A delayed timer callback must not turn a single stale camera sample into an
        // arbitrarily long focus or break interval. Longer gaps are handled by the
        // app as untracked time using its wall-clock checkpoint.
        let seconds = min(10, max(0, raw))
        guard phase != .stopped else { return .untracked }
        guard let looking else { return .untracked }
        if phase == .focusing {
            if looking {
                awayLookConfirm += seconds
                if awayLookConfirm >= 0.35 {
                    // A stable return ends this away run. It also allows a later
                    // complete away period to reset focus again. A brief glance
                    // never erases focus accumulated after a prior reset.
                    awayRun = 0
                    awayResetDone = false
                    awayResetEventPending = false
                }
                focusSeconds += seconds
                if focusSeconds >= focusLimit {
                    phase = .breakRequired; restSeconds = 0; lookRun = 0
                    awayResetDone = false; awayRun = 0
                }
                return .screen
            }
            awayLookConfirm = 0
            if awayResetDone {
                return .away
            }
            awayRun += seconds
            if awayRun >= breakDuration {
                let extraAway = awayRun - breakDuration
                focusSeconds = 0; awayRun = extraAway; breaksCompleted += 1; awayResetEventPending = true
                awayResetDone = true
                return .breakTime
            }
            return .away
        }
        guard phase == .breakRequired || phase == .resting else { return .untracked }
        if phase == .breakRequired, looking == false {
            let wasInterruptedByLooking = lookRun > 0
            phase = .resting; lookRun = 0; glanceCounted = false; prolongedLookHandled = false
            if wasInterruptedByLooking && settleRemaining <= 0 { settleRemaining = 10 }
            let settling = min(settleRemaining, seconds)
            settleRemaining -= settling
            let countable = seconds - settling
            awayRun += countable; restSeconds += countable
            if restSeconds >= breakDuration + breakExtension {
                let extraAway = max(0, restSeconds - (breakDuration + breakExtension))
                completeRequiredBreak()
                if extraAway > 0 { awayResetDone = true }
                return .breakTime
            }
            return .away
        }
        if looking {
            phase = .breakRequired; lookRun += seconds; lookSincePenalty += seconds; awayRun = 0
            if lookRun >= 3 && !prolongedLookHandled {
                restSeconds = 0; settleRemaining = 0; strikes = 0; prolongedLookHandled = true
                return .screen
            }
            if lookRun >= 1 && !glanceCounted {
                strikes += 1; glanceCounted = true
                strikeEventsPending += 1
                if strikes >= 3 {
                    breakExtension += 2 * max(0, lookSincePenalty - lookSincePenaltyAtLastPenalty)
                    lookSincePenaltyAtLastPenalty = lookSincePenalty
                    restSeconds = 0; settleRemaining = 10; awayRun = 0; strikes = 0
                } else if strikes == 2 {
                    restSeconds = 0; settleRemaining = 10; awayRun = 0
                }
            }
            return .screen
        }
        let justLooked = lookRun > 0
        if justLooked && !prolongedLookHandled { settleRemaining = 10 }
        lookRun = 0; glanceCounted = false; prolongedLookHandled = false; phase = SessionPhase.resting
        if settleRemaining > 0 {
            let settling = min(settleRemaining, seconds)
            settleRemaining -= settling
            if settleRemaining > 0 { return .away }
            let countable = seconds - settling
            awayRun += countable; restSeconds += countable
            if restSeconds >= breakDuration + breakExtension {
                let extraAway = max(0, restSeconds - (breakDuration + breakExtension))
                completeRequiredBreak()
                if extraAway > 0 { awayResetDone = true }
                return .breakTime
            }
            return .away
        }
        awayRun += seconds; restSeconds += seconds
        if restSeconds >= breakDuration + breakExtension {
            let extraAway = max(0, restSeconds - (breakDuration + breakExtension))
            completeRequiredBreak()
            if extraAway > 0 { awayResetDone = true }
            return .breakTime
        }
        return .breakTime
    }
    public mutating func takeAwayResetEvent() -> Bool {
        let pending = awayResetEventPending
        awayResetEventPending = false
        return pending
    }
    public mutating func recordUntrackedInterval(_ seconds: TimeInterval, qualifiesAsRest: Bool = false) {
        guard phase != .stopped, seconds.isFinite, seconds > 0 else { return }
        guard phase == .focusing || phase == .breakRequired || phase == .resting else { return }
        // Unknown camera/background time is never proof of a break. The model
        // opts in only for a wall-clock interval corroborated as system sleep.
        guard qualifiesAsRest else { return }
        if phase == .breakRequired || phase == .resting {
            let required = breakDuration + breakExtension
            let remaining = max(0, required - restSeconds)
            if seconds >= remaining {
                completeRequiredBreak()
                awayResetEventPending = false
            } else {
                settleRemaining = 0
                phase = .resting
                restSeconds += seconds
                awayRun += seconds
            }
            return
        }
        if awayResetDone { return }
        awayRun += seconds
        if focusSeconds >= focusLimit, awayRun >= breakDuration {
            completeRequiredBreak()
            awayResetEventPending = false
        } else if awayRun >= breakDuration && !awayResetDone {
            let extraAway = awayRun - breakDuration
            // Missing camera time can reset the focus streak, but cannot prove that
            // the user completed an intentional break.
            focusSeconds = 0; awayRun = extraAway; awayResetDone = true; awayResetEventPending = true
        }
    }
    public mutating func setDurations(focusLimit: TimeInterval, breakDuration: TimeInterval) {
        self.focusLimit = max(1, focusLimit)
        self.breakDuration = max(1, breakDuration)
    }
    public mutating func takeStrikeEvents() -> Int {
        let pending = strikeEventsPending
        strikeEventsPending = 0
        return pending
    }
    private mutating func completeRequiredBreak() {
        phase = .focusing; focusSeconds = 0; restSeconds = 0; breakExtension = 0; awayRun = 0
        strikes = 0; lookSincePenalty = 0; lookSincePenaltyAtLastPenalty = 0; lookRun = 0
        settleRemaining = 0; glanceCounted = false; prolongedLookHandled = false
        awayResetDone = false; awayLookConfirm = 0; strikeEventsPending = 0
        awayResetEventPending = false
        breaksCompleted += 1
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
