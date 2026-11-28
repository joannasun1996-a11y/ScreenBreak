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
public enum SessionPhase: Equatable { case stopped, focusing, breakRequired, resting }

/// Platform-neutral session state so timer and break accounting can be unit tested.
public struct SessionEngine {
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
        focusSeconds = 0; restSeconds = 0; strikes = 0; breakExtension = 0
        lookRun = 0; awayRun = 0; settleRemaining = 0; lookSincePenalty = 0
        glanceCounted = false; prolongedLookHandled = false; phase = SessionPhase.focusing
    }
    /// `looking == nil` means the camera could not reliably classify this interval.
    /// Unknown camera time never counts as focus or as a break.
    @discardableResult public mutating func tick(seconds raw: TimeInterval = 1, looking: Bool?) -> ActivityKind {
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
            phase = SessionPhase.focusing; focusSeconds = 0; restSeconds = 0; breakExtension = 0
            breaksCompleted += 1
            return .breakTime
        }
        return .away
    }
}
public enum DurationText {
    public static func string(_ value: TimeInterval) -> String {
        let total = max(0, Int(value.rounded()))
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}import Foundation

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
public enum SessionPhase: Equatable { case stopped, focusing, breakRequired, resting }

/// Platform-neutral session state so timer and break accounting can be unit tested.
public struct SessionEngine {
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
        focusSeconds = 0; restSeconds = 0; strikes = 0; breakExtension = 0
        lookRun = 0; awayRun = 0; settleRemaining = 0; lookSincePenalty = 0
        glanceCounted = false; prolongedLookHandled = false; phase = SessionPhase.focusing
    }
    /// `looking == nil` means the camera could not reliably classify this interval.
    /// Unknown camera time never counts as focus or as a break.
    @discardableResult public mutating func tick(seconds raw: TimeInterval = 1, looking: Bool?) -> ActivityKind {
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
            phase = SessionPhase.focusing; focusSeconds = 0; restSeconds = 0; breakExtension = 0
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
}import Foundation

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
public enum SessionPhase: Equatable { case stopped, focusing, breakRequired, resting }

/// Platform-neutral session state so timer and break accounting can be unit tested.
public struct SessionEngine {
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
    public mutating func start() { phase = .focusing }
    public mutating func stop() { phase = .stopped }
    public mutating func reset() {
        focusSeconds = 0; restSeconds = 0; strikes = 0; breakExtension = 0
        lookRun = 0; awayRun = 0; settleRemaining = 0; lookSincePenalty = 0
        glanceCounted = false; prolongedLookHandled = false; phase = .focusing
    }
    /// `looking == nil` means the camera could not reliably classify this interval.
    /// Unknown camera time never counts as focus or as a break.
    @discardableResult public mutating func tick(seconds raw: TimeInterval = 1, looking: Bool?) -> ActivityKind {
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
        lookRun = 0; glanceCounted = false; prolongedLookHandled = false; phase = .resting
        if settleRemaining > 0 { settleRemaining = max(0, settleRemaining - seconds); return .away }
        awayRun += seconds; restSeconds += seconds
        if restSeconds >= breakDuration + breakExtension {
            phase = .focusing; focusSeconds = 0; restSeconds = 0; breakExtension = 0
            breaksCompleted += 1
            return .breakTime
        }
        return .away
    }
}
public enum DurationText {
    public static func string(_ value: TimeInterval) -> String {
        let total = max(0, Int(value.rounded()))
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}import Foundation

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
public enum SessionPhase: Equatable { case stopped, focusing, breakRequired, resting }

/// Platform-neutral session state so timer and break accounting can be unit tested.
public struct SessionEngine {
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
    public mutating func start() { phase = .focusing }
    public mutating func stop() { phase = .stopped }
    public mutating func reset() {
        focusSeconds = 0; restSeconds = 0; strikes = 0; breakExtension = 0
        lookRun = 0; awayRun = 0; settleRemaining = 0; lookSincePenalty = 0
        glanceCounted = false; prolongedLookHandled = false; phase = .focusing
    }
    /// `looking == nil` means the camera could not reliably classify this interval.
    /// Unknown camera time never counts as focus or as a break.
    @discardableResult public mutating func tick(seconds raw: TimeInterval = 1, looking: Bool?) -> ActivityKind {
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
        lookRun = 0; glanceCounted = false; prolongedLookHandled = false; phase = .resting
        if settleRemaining > 0 { settleRemaining = max(0, settleRemaining - seconds); return .away }
        awayRun += seconds; restSeconds += seconds
        if restSeconds >= breakDuration + breakExtension {
            phase = .focusing; focusSeconds = 0; restSeconds = 0; breakExtension = 0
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
