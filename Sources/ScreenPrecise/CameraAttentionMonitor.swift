import AVFoundation
import Vision
import Combine
import Foundation

@MainActor final class CameraAttentionMonitor: NSObject, ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var status = "Camera is off"
    @Published private(set) var looking: Bool?
    @Published private(set) var lastFrameAt: Date?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.screenprecise.camera")
    private var configured = false
    private var lastResultAt = Date.distantPast

    func start() async {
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
            status = "Looking for a face locally…"
            queue.async { [weak self] in self?.session.startRunning() }
            isRunning = true
        } catch {
            status = "Camera unavailable: \(error.localizedDescription)"; looking = nil
        }
    }

    func stop() {
        guard isRunning else { return }
        queue.async { [weak self] in self?.session.stopRunning() }
        isRunning = false; looking = nil; status = "Camera is off"
    }

    private func configure() throws {
        session.beginConfiguration()
        session.sessionPreset = .medium
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(for: .video) else {
            session.commitConfiguration(); throw CameraError.noCamera
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { session.commitConfiguration(); throw CameraError.configuration }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { session.commitConfiguration(); throw CameraError.configuration }
        session.addOutput(output)
        session.commitConfiguration(); configured = true
    }

    func freshLooking(at date: Date = .now) -> Bool? {
        guard isRunning, let lastFrameAt, date.timeIntervalSince(lastFrameAt) < 2.5 else { return nil }
        return looking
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
            let face = request.results?.first
            let result: Bool? = face.map { observation in
                guard abs(observation.yaw?.doubleValue ?? 1) < 0.32,
                      abs(observation.roll?.doubleValue ?? 1) < 0.38,
                      let landmarks = observation.landmarks,
                      landmarks.leftEye != nil, landmarks.rightEye != nil else { return false }
                let centerX = observation.boundingBox.midX
                return (0.2...0.8).contains(centerX)
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.looking = result
                self.lastFrameAt = .now
                if self.lastResultAt.timeIntervalSinceNow < -0.7 {
                    self.status = result == true ? "Face centered · processed on this device" :
                        result == false ? "Looking away or no face · processed on this device" : "No face detected · processed on this device"
                    self.lastResultAt = .now
                }
            }
        } catch {
            Task { @MainActor [weak self] in self?.looking = nil }
        }
    }
}
