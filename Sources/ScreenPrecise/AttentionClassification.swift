import Foundation

/// A conservative, on-device attention estimate. `.away` is reserved for a
/// valid frame with a confirmed absent or away-facing face; missing evidence
/// and camera failures remain `.untracked`.
public enum AttentionEstimate: Equatable {
    case looking
    case away
    case untracked
}

public struct FaceAttentionEvidence: Equatable {
    public var faceDetected: Bool
    public var facingScreen: Bool?
    public var leftEyeOpenAndCentered: Bool?
    public var rightEyeOpenAndCentered: Bool?

    public init(faceDetected: Bool, facingScreen: Bool? = nil,
                leftEyeOpenAndCentered: Bool? = nil, rightEyeOpenAndCentered: Bool? = nil) {
        self.faceDetected = faceDetected
        self.facingScreen = facingScreen
        self.leftEyeOpenAndCentered = leftEyeOpenAndCentered
        self.rightEyeOpenAndCentered = rightEyeOpenAndCentered
    }
}

public enum AttentionClassifier {
    /// A valid frame with no face follows the established Windows away policy.
    /// A frontal face only counts as looking when at least one eye supplies
    /// usable open-and-centered evidence, matching Windows' one-eye tolerance.
    public static func classify(_ evidence: FaceAttentionEvidence) -> AttentionEstimate {
        guard evidence.faceDetected else { return .away }
        guard let facingScreen = evidence.facingScreen else { return .untracked }
        guard facingScreen else { return .away }

        if evidence.leftEyeOpenAndCentered == true || evidence.rightEyeOpenAndCentered == true {
            return .looking
        }
        if evidence.leftEyeOpenAndCentered == false && evidence.rightEyeOpenAndCentered == false {
            return .away
        }
        return .untracked
    }
}

/// Pure frame-age state used by the camera watchdog and unit tests.
public struct CameraFrameHealth: Equatable {
    public private(set) var lastFrameAt: TimeInterval?
    public let staleAfter: TimeInterval

    public init(staleAfter: TimeInterval = 3) {
        self.staleAfter = max(0.1, staleAfter.isFinite ? staleAfter : 3)
    }

    public mutating func receivedFrame(at timestamp: TimeInterval) {
        guard timestamp.isFinite else { return }
        lastFrameAt = timestamp
    }

    public func isStale(at timestamp: TimeInterval) -> Bool {
        guard timestamp.isFinite, let lastFrameAt,
              timestamp >= lastFrameAt else { return true }
        return timestamp - lastFrameAt >= staleAfter
    }

    public static func retryDelay(attempt: Int) -> TimeInterval {
        let exponent = min(5, max(0, attempt - 1))
        return min(30, 2 * pow(2, Double(exponent)))
    }
}

public enum SystemSleepDetector {
    /// Wall-clock time advances during system sleep. Monotonic process time
    /// also advances during UI stalls, so only their substantial difference
    /// corroborates a sleep interval.
    public static func isSleep(wallElapsed: TimeInterval, monotonicElapsed: TimeInterval,
                               minimumSleep: TimeInterval = 5) -> Bool {
        guard wallElapsed.isFinite, monotonicElapsed.isFinite,
              wallElapsed >= minimumSleep, monotonicElapsed >= 0 else { return false }
        return wallElapsed - monotonicElapsed >= minimumSleep
    }
}
