import AVFoundation
import Vision
import Combine
import Foundation

@MainActor final class CameraAttentionMonitor: NSObject, ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var status = "Camera is off"
    @Published private(set) var looking: Bool?
    @Published private(set) var lastFrameAt: Date?
    /// AVCaptureSession is started/stopped on `queue`; Xcode 16 otherwise reports actor-isolated
    /// access from DispatchQueue's Sendable closures. Configuration occurs before the first start.
    private final class SessionBox: @unchecked Sendable {
        let value = AVCaptureSession()
    }
    private let sessionBox = SessionBox()
    private var session: AVCaptureSession { sessionBox.value }
    var previewSession: AVCaptureSession? { isRunning ? session : nil }
    private let queue = DispatchQueue(label: "com.screenprecise.camera")
    private var configured = false
    private var wantsCamera = false
    private var startGeneration = 0
    private var recoveryTask: Task<Void, Never>?
    private var notificationTokens: [NSObjectProtocol] = []
    private var lastResultAt = Date.distantPast

    override init() {
        super.init()
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleCameraFailure("Camera connection interrupted. Reconnecting…") }
        })
        notificationTokens.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isRunning = false; self.looking = nil; self.lastFrameAt = nil
                self.status = "Camera temporarily unavailable"
                self.scheduleRecovery()
            }
        })
        notificationTokens.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleCameraFailure("Camera available. Reconnecting…") }
        })
    }

    deinit {
        recoveryTask?.cancel()
        notificationTokens.forEach(NotificationCenter.default.removeObserver)
    }

    func start() async {
        wantsCamera = true
        startGeneration += 1
        let generation = startGeneration
        guard !isRunning else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                status = "Camera permission was declined"; looking = nil; return
            }
        case .denied, .restricted:
            status = "Allow camera access in System Settings"; looking = nil; return
        @unknown default:
            status = "Camera permission is unavailable"; looking = nil; return
        }
        do {
            if !configured { try configure() }
            status = "Starting on-device attention check…"
            let sessionBox = self.sessionBox
            let didStart = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                queue.async {
                    sessionBox.value.startRunning()
                    continuation.resume(returning: sessionBox.value.isRunning)
                }
            }
            guard wantsCamera, generation == startGeneration else {
                if didStart { queue.async { sessionBox.value.stopRunning() } }
                return
            }
            isRunning = didStart
            if didStart { status = "Waiting for a fresh camera frame…"; scheduleStaleFrameCheck(generation: generation) }
            else { handleCameraFailure("Camera could not start. Retrying…") }
        } catch {
            status = "Camera unavailable: \(error.localizedDescription)"; looking = nil; lastFrameAt = nil
            scheduleRecovery()
        }
    }

    func stop() {
        wantsCamera = false
        startGeneration += 1
        recoveryTask?.cancel(); recoveryTask = nil
        let sessionBox = self.sessionBox
        queue.async { sessionBox.value.stopRunning() }
        isRunning = false; looking = nil; lastFrameAt = nil; status = "Camera is off"
    }

    private func handleCameraFailure(_ message: String) {
        guard wantsCamera else { return }
        let sessionBox = self.sessionBox
        queue.async { sessionBox.value.stopRunning() }
        isRunning = false; looking = nil; lastFrameAt = nil; status = message
        scheduleRecovery()
    }

    private func scheduleRecovery() {
        guard wantsCamera else { return }
        recoveryTask?.cancel()
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self, self.wantsCamera else { return }
            await self.start()
        }
    }

    private func scheduleStaleFrameCheck(generation: Int) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled, self.wantsCamera,
                  self.startGeneration == generation, self.isRunning,
                  self.freshLooking() == nil else { return }
            self.handleCameraFailure("No fresh camera frames. Reconnecting…")
        }
    }

    private func configure() throws {
        try queue.sync {
            session.beginConfiguration()
            session.sessionPreset = .medium
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                    ?? AVCaptureDevice.default(for: .video) else {
                session.commitConfiguration(); throw CameraError.noCamera
            }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(input) else { session.commitConfiguration(); throw CameraError.configuration }
                session.addInput(input)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: queue)
                guard session.canAddOutput(output) else { session.commitConfiguration(); throw CameraError.configuration }
                session.addOutput(output)
                session.commitConfiguration(); configured = true
            } catch {
                session.commitConfiguration()
                throw error
            }
        }
    }

    func freshLooking(at date: Date = .now) -> Bool? {
        guard isRunning, let lastFrameAt, date.timeIntervalSince(lastFrameAt) >= 0,
              date.timeIntervalSince(lastFrameAt) < 2.5 else { return nil }
        return looking
    }

    nonisolated private static func eyeIsOpenAndCentered(_ eye: VNFaceLandmarkRegion2D, pupil: VNFaceLandmarkRegion2D) -> Bool {
        let points = eye.normalizedPoints
        let pupils = pupil.normalizedPoints
        guard !points.isEmpty, !pupils.isEmpty else { return false }
        let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
        let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
        let width = maxX - minX, height = maxY - minY
        guard width > 0, height / width > 0.12 else { return false }
        let pupilX = pupils.map(\.x).reduce(0, +) / CGFloat(pupils.count)
        let pupilY = pupils.map(\.y).reduce(0, +) / CGFloat(pupils.count)
        let x = (pupilX - minX) / width, y = (pupilY - minY) / height
        return (0.2...0.8).contains(x) && (0.2...0.8).contains(y)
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
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNDetectFaceLandmarksRequest()
        do {
            try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .leftMirrored).perform([request])
            let face = request.results?.max { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }
            let result: Bool = face.map { observation in
                guard abs(observation.yaw?.doubleValue ?? 1) < 0.32,
                      abs(observation.roll?.doubleValue ?? 1) < 0.38,
                      (0.2...0.8).contains(observation.boundingBox.midX),
                      (0.15...0.85).contains(observation.boundingBox.midY),
                      let landmarks = observation.landmarks,
                      let leftEye = landmarks.leftEye, let rightEye = landmarks.rightEye,
                      let leftPupil = landmarks.leftPupil, let rightPupil = landmarks.rightPupil else { return false }
                return Self.eyeIsOpenAndCentered(leftEye, pupil: leftPupil)
                    && Self.eyeIsOpenAndCentered(rightEye, pupil: rightPupil)
            } ?? false
            let resultStatus = face == nil ? "No face detected · counted as away" :
                result ? "Eyes centered · on-device estimate" : "Looking away · on-device estimate"
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.looking = result
                self.lastFrameAt = .now
                if self.lastResultAt.timeIntervalSinceNow < -0.7 {
                    self.status = resultStatus
                    self.lastResultAt = .now
                }
            }
        } catch {
            Task { @MainActor [weak self] in
                self?.looking = nil
                self?.lastFrameAt = nil
                self?.handleCameraFailure("Camera frame could not be analyzed. Retrying…")
            }
        }
    }
}
