import AVFoundation
import Vision
import Combine
import Foundation
import ImageIO
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import ScreenPreciseCore

@MainActor final class CameraAttentionMonitor: NSObject, ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var status = "Camera is off"
    @Published private(set) var looking: Bool?
    @Published private(set) var lastFrameAt: Date?

    /// The capture session and its inputs/outputs are only touched on `queue`.
    /// This box documents the narrow AVFoundation boundary for Swift concurrency.
    private final class SessionBox: @unchecked Sendable {
        let value = AVCaptureSession()
    }

    private let sessionBox = SessionBox()
    private var session: AVCaptureSession { sessionBox.value }
    var previewSession: AVCaptureSession? { isRunning ? session : nil }
    private let queue = DispatchQueue(label: "com.screenprecise.camera")
    private var configured = false
    private var wantsCamera = false
    private var isStarting = false
    private var startGeneration = 0
    private var recoveryAttempt = 0
    private var recoveryTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var notificationTokens: [NSObjectProtocol] = []
    private var lastResultAt = Date.distantPast
    private var currentVideoRotationAngle: CGFloat = 90
    private var configuredDeviceID: String?
    private var frameHealth = CameraFrameHealth(staleAfter: 4)

    override init() {
        super.init()
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
            object: session, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handleCameraFailure("Camera connection interrupted. Reconnecting…") }
            })
        notificationTokens.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification,
            object: session, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handleCameraFailure("Camera temporarily unavailable. Reconnecting…") }
            })
        notificationTokens.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification,
            object: session, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handleCameraFailure("Camera is available. Reconnecting…") }
            })
        notificationTokens.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil, queue: .main) { [weak self] notification in
                Task { @MainActor in
                    guard let self,
                          let device = notification.object as? AVCaptureDevice,
                          self.configuredDeviceID == device.uniqueID else { return }
                    self.handleCameraFailure("Camera disconnected. Waiting to reconnect…")
                }
            })
        notificationTokens.append(center.addObserver(forName: AVCaptureDevice.wasConnectedNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.wantsCamera, self.configuredDeviceID == nil else { return }
                    self.handleCameraFailure("Camera connected. Reconnecting…")
                }
            })
        #if os(macOS)
        notificationTokens.append(center.addObserver(forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handleCameraFailure("Mac woke. Reconnecting to the camera…") }
            })
        #else
        currentVideoRotationAngle = Self.videoRotationAngle(for: UIDevice.current.orientation) ?? 90
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        notificationTokens.append(center.addObserver(forName: UIDevice.orientationDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.updateVideoOrientation() }
            })
        #endif
    }

    deinit {
        recoveryTask?.cancel()
        watchdogTask?.cancel()
        notificationTokens.forEach(NotificationCenter.default.removeObserver)
        #if os(iOS)
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        #endif
    }

    func start() async {
        wantsCamera = true
        guard !isRunning, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        let generation = startGeneration

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                status = "Camera permission was declined. Allow camera access in system settings to track focus."
                looking = nil
                return
            }
        case .denied, .restricted:
            status = "Allow camera access in System Settings"; looking = nil
            return
        @unknown default:
            status = "Camera permission is unavailable"; looking = nil
            return
        }

        guard wantsCamera, generation == startGeneration else { return }
        do {
            if !configured { try configure() }
            status = "Starting on-device attention check…"
            let sessionBox = self.sessionBox
            let didStart = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                queue.async {
                    if !sessionBox.value.isRunning { sessionBox.value.startRunning() }
                    continuation.resume(returning: sessionBox.value.isRunning)
                }
            }
            guard wantsCamera, generation == startGeneration else {
                if didStart { queue.async { sessionBox.value.stopRunning() } }
                return
            }
            isRunning = didStart
            if didStart {
                status = "Waiting for a fresh camera frame…"
                startWatchdog(generation: generation)
            } else {
                handleCameraFailure("Camera could not start. Retrying…")
            }
        } catch {
            status = "Camera unavailable: \(error.localizedDescription)"
            looking = nil; lastFrameAt = nil
            scheduleRecovery()
        }
    }

    func stop() {
        wantsCamera = false
        startGeneration += 1
        recoveryTask?.cancel(); recoveryTask = nil
        watchdogTask?.cancel(); watchdogTask = nil
        let sessionBox = self.sessionBox
        queue.async { if sessionBox.value.isRunning { sessionBox.value.stopRunning() } }
        isRunning = false; looking = nil; lastFrameAt = nil
        frameHealth = CameraFrameHealth(staleAfter: 4); status = "Camera is off"
    }

    private func handleCameraFailure(_ message: String) {
        guard wantsCamera else { return }
        startGeneration += 1
        watchdogTask?.cancel(); watchdogTask = nil
        let sessionBox = self.sessionBox
        queue.async { if sessionBox.value.isRunning { sessionBox.value.stopRunning() } }
        isRunning = false; looking = nil; lastFrameAt = nil
        frameHealth = CameraFrameHealth(staleAfter: 4); status = message
        resetConfiguration()
        scheduleRecovery()
    }

    private func resetConfiguration() {
        let sessionBox = self.sessionBox
        queue.sync {
            let captureSession = sessionBox.value
            if captureSession.isRunning { captureSession.stopRunning() }
            captureSession.beginConfiguration()
            captureSession.inputs.forEach(captureSession.removeInput)
            captureSession.outputs.forEach(captureSession.removeOutput)
            captureSession.commitConfiguration()
        }
        configured = false
        configuredDeviceID = nil
    }

    private func scheduleRecovery() {
        guard wantsCamera, recoveryTask == nil else { return }
        recoveryAttempt += 1
        let delay = CameraFrameHealth.retryDelay(attempt: recoveryAttempt)
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.wantsCamera else { return }
            self.recoveryTask = nil
            await self.start()
        }
    }

    private func startWatchdog(generation: Int) {
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self, self.wantsCamera,
                      self.startGeneration == generation, self.isRunning else { return }
                if self.frameHealth.isStale(at: Date.now.timeIntervalSince1970) {
                    self.handleCameraFailure("No fresh camera frames. Reconnecting…")
                    return
                }
            }
        }
    }

    private func configure() throws {
        let sessionBox = self.sessionBox
        let videoRotationAngle = currentVideoRotationAngle
        let deviceID = try queue.sync { () throws -> String in
            let captureSession = sessionBox.value
            captureSession.beginConfiguration()
            defer { captureSession.commitConfiguration() }
            do {
                captureSession.sessionPreset = .medium
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                        ?? AVCaptureDevice.default(for: .video) else {
                    throw CameraError.noCamera
                }
                let input = try AVCaptureDeviceInput(device: device)
                guard captureSession.canAddInput(input) else { throw CameraError.configuration }
                captureSession.addInput(input)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: queue)
                guard captureSession.canAddOutput(output) else { throw CameraError.configuration }
                captureSession.addOutput(output)
                if let connection = output.connection(with: .video) {
                    #if os(macOS)
                    if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
                    #else
                    if connection.isVideoRotationAngleSupported(videoRotationAngle) {
                        connection.videoRotationAngle = videoRotationAngle
                    }
                    #endif
                }
                return device.uniqueID
            } catch {
                captureSession.inputs.forEach(captureSession.removeInput)
                captureSession.outputs.forEach(captureSession.removeOutput)
                throw error
            }
        }
        configuredDeviceID = deviceID
        configured = true
    }

    private func updateVideoOrientation() {
        #if os(iOS)
        guard let angle = Self.videoRotationAngle(for: UIDevice.current.orientation) else { return }
        currentVideoRotationAngle = angle
        let sessionBox = self.sessionBox
        queue.async {
            guard let output = sessionBox.value.outputs.first as? AVCaptureVideoDataOutput,
                  let connection = output.connection(with: .video),
                  connection.isVideoRotationAngleSupported(angle) else { return }
            connection.videoRotationAngle = angle
        }
        #endif
    }

    #if os(iOS)
    private nonisolated static func videoRotationAngle(for orientation: UIDeviceOrientation) -> CGFloat? {
        switch orientation {
        case .portrait: 90
        case .portraitUpsideDown: 270
        case .landscapeLeft: 180
        case .landscapeRight: 0
        default: nil
        }
    }
    #endif

    func freshLooking(at date: Date = .now) -> Bool? {
        guard isRunning, let lastFrameAt, date.timeIntervalSince(lastFrameAt) >= 0,
              date.timeIntervalSince(lastFrameAt) < 2.5 else { return nil }
        return looking
    }

    nonisolated private static func eyeIsOpenAndCentered(_ eye: VNFaceLandmarkRegion2D,
                                                          pupil: VNFaceLandmarkRegion2D?) -> Bool? {
        let points = eye.normalizedPoints
        guard points.count >= 3 else { return nil }
        let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
        let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
        let width = maxX - minX, height = maxY - minY
        guard width > 0.0001, height.isFinite else { return nil }
        guard height / width > 0.12 else { return false }
        guard let pupils = pupil?.normalizedPoints, !pupils.isEmpty else { return nil }
        let pupilX = pupils.map(\.x).reduce(0, +) / CGFloat(pupils.count)
        let pupilY = pupils.map(\.y).reduce(0, +) / CGFloat(pupils.count)
        let x = (pupilX - minX) / width, y = (pupilY - minY) / height
        guard x.isFinite, y.isFinite else { return nil }
        return (0.2...0.8).contains(x) && (0.2...0.8).contains(y)
    }

    nonisolated private static func attentionEstimate(for face: VNFaceObservation?) -> AttentionEstimate {
        guard let face else { return .away }
        guard let yaw = face.yaw?.doubleValue,
              let pitch = face.pitch?.doubleValue,
              let roll = face.roll?.doubleValue else { return .untracked }
        let box = face.boundingBox
        let faceIsCentered = (0.2...0.8).contains(box.midX) && (0.15...0.85).contains(box.midY)
        let facingScreen = abs(yaw) < 0.32 && abs(pitch) < 0.32 && abs(roll) < 0.38 && faceIsCentered
        guard facingScreen else {
            return AttentionClassifier.classify(FaceAttentionEvidence(faceDetected: true, facingScreen: false))
        }
        guard let landmarks = face.landmarks,
              let leftEye = landmarks.leftEye, let rightEye = landmarks.rightEye else {
            return .untracked
        }
        let evidence = FaceAttentionEvidence(
            faceDetected: true,
            facingScreen: true,
            leftEyeOpenAndCentered: eyeIsOpenAndCentered(leftEye, pupil: landmarks.leftPupil),
            rightEyeOpenAndCentered: eyeIsOpenAndCentered(rightEye, pupil: landmarks.rightPupil))
        return AttentionClassifier.classify(evidence)
    }

    nonisolated private static func visionOrientation(for connection: AVCaptureConnection) -> CGImagePropertyOrientation {
        // Video data output is rotated with its AVCaptureConnection. Preview
        // mirroring is configured separately, so Vision never receives the
        // previous guessed `.leftMirrored` transform.
        _ = connection.videoRotationAngle
        return .up
    }

    private func receive(_ estimate: AttentionEstimate, status resultStatus: String?) {
        guard wantsCamera, isRunning else { return }
        switch estimate {
        case .looking: looking = true
        case .away: looking = false
        case .untracked: looking = nil
        }
        lastFrameAt = .now
        frameHealth.receivedFrame(at: Date.now.timeIntervalSince1970)
        recoveryAttempt = 0
        if let resultStatus, lastResultAt.timeIntervalSinceNow < -0.7 {
            status = resultStatus
            lastResultAt = .now
        }
    }

    private enum CameraError: LocalizedError {
        case noCamera, configuration
        var errorDescription: String? {
            switch self {
            case .noCamera: "No available camera was found."
            case .configuration: "The camera could not be configured."
            }
        }
    }
}

extension CameraAttentionMonitor: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                                   from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            Task { @MainActor [weak self] in
                self?.handleCameraFailure("The camera returned an invalid frame. Reconnecting…")
            }
            return
        }
        let request = VNDetectFaceLandmarksRequest()
        do {
            try VNImageRequestHandler(cvPixelBuffer: buffer,
                                      orientation: Self.visionOrientation(for: connection)).perform([request])
            let face = request.results?.max {
                $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
            }
            let estimate = Self.attentionEstimate(for: face)
            let status: String
            switch estimate {
            case .looking: status = "Screen-facing eyes detected · on-device estimate"
            case .away: status = face == nil ? "No face detected · counted as away" : "Looking away · on-device estimate"
            case .untracked: status = "Face landmarks are unreliable · this time is not counted"
            }
            Task { @MainActor [weak self] in self?.receive(estimate, status: status) }
        } catch {
            Task { @MainActor [weak self] in
                self?.receive(.untracked, status: "Camera frame analysis failed; this interval is not counted")
            }
        }
    }
}
