import AVFoundation
import SwiftUI
#if os(macOS)
import AppKit

struct CameraPreviewView: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> CameraPreviewHost {
        let view = CameraPreviewHost()
        view.previewLayer.session = session
        view.updatePreviewConnection()
        return view
    }

    func updateNSView(_ view: CameraPreviewHost, context: Context) {
        if view.previewLayer.session !== session { view.previewLayer.session = session }
        view.updatePreviewConnection()
    }
}

final class CameraPreviewHost: NSView {
    let previewLayer = AVCaptureVideoPreviewLayer()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = previewLayer
        previewLayer.videoGravity = .resizeAspectFill
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override func layout() { super.layout(); previewLayer.frame = bounds; updatePreviewConnection() }
    func updatePreviewConnection() {
        guard let connection = previewLayer.connection else { return }
        if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
        if connection.isVideoMirroringSupported { connection.isVideoMirrored = true }
    }
}
#else
import UIKit

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewHost {
        let view = CameraPreviewHost()
        view.previewLayer.session = session
        view.updatePreviewConnection()
        return view
    }

    func updateUIView(_ view: CameraPreviewHost, context: Context) {
        if view.previewLayer.session !== session { view.previewLayer.session = session }
        view.updatePreviewConnection()
    }
}

final class CameraPreviewHost: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    override init(frame: CGRect) {
        super.init(frame: frame)
        previewLayer.videoGravity = .resizeAspectFill
    }
    override func layoutSubviews() { super.layoutSubviews(); updatePreviewConnection() }
    func updatePreviewConnection() {
        guard let connection = previewLayer.connection else { return }
        if let orientation = window?.windowScene?.interfaceOrientation {
            let angle: CGFloat
            switch orientation {
            case .portrait: angle = 90
            case .portraitUpsideDown: angle = 270
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            @unknown default: angle = 90
            }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
        if connection.isVideoMirroringSupported { connection.isVideoMirrored = true }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}
#endif
