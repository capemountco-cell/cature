import SwiftUI
import AVFoundation
import UIKit

/// Live QR scanner. Calls `onScan` once per distinct code.
struct QRScannerView: View {
    let onScan: (String) -> Void
    @State private var authorization = AVCaptureDevice.authorizationStatus(for: .video)

    init(onScan: @escaping (String) -> Void) { self.onScan = onScan }

    var body: some View {
        ZStack {
            Theme.background
            switch authorization {
            case .authorized:
                ScannerPreview(onScan: onScan)
                RoundedRectangle(cornerRadius: 24)
                    .stroke(Theme.amber, lineWidth: 3)
                    .padding(48)
                    .aspectRatio(1, contentMode: .fit)
                    .accessibilityHidden(true)
            case .notDetermined:
                ProgressView().tint(Theme.secondary)
            default:
                VStack(spacing: 14) {
                    Image(systemName: "camera.fill").font(.system(size: 30)).foregroundStyle(Theme.champagne)
                    Text("Camera access is off")
                        .font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Allow the camera in Settings to scan a code, or paste the invitation link instead.")
                        .font(Theme.body(14)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                }
                .padding(28)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .task {
            if authorization == .notDetermined {
                let ok = await AVCaptureDevice.requestAccess(for: .video)
                authorization = ok ? .authorized : .denied
            }
        }
        .accessibilityLabel("QR code scanner")
    }
}

private struct ScannerPreview: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController()
        c.onScan = onScan
        return c
    }
    func updateUIViewController(_ controller: ScannerController, context: Context) { controller.onScan = onScan }
    static func dismantleUIViewController(_ controller: ScannerController, coordinator: ()) { controller.stop() }
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onScan: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.cature.qrscanner")
    private var preview: AVCaptureVideoPreviewLayer?
    private var lastCode: String?
    private var lastTime = Date.distantPast

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        preview = layer
        queue.async { [weak self] in self?.configure() }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        if session.canAddInput(input) { session.addInput(input) }
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
            if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
        }
        session.commitConfiguration()
        session.startRunning()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stop()
    }

    func stop() {
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let code = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue, !code.isEmpty else { return }
        // The same code stays in view for many frames; report it once every few seconds.
        if code == lastCode, Date().timeIntervalSince(lastTime) < 3 { return }
        lastCode = code; lastTime = Date()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onScan?(code)
    }
}
