import AVFoundation
import SwiftUI

/// Webcam mirror inside the island.
final class CameraMirror: ObservableObject {
    static let shared = CameraMirror()
    let session = AVCaptureSession()
    @Published private(set) var running = false
    @Published private(set) var denied = false
    @Published private(set) var noCamera = false
    private let queue = DispatchQueue(label: "rynamic.camera")
    private var configured = false
    /// Bumped on every start/stop so a late start can't override a newer stop.
    private var generation = 0

    func toggle() { running ? stop() : start() }

    func start() {
        generation += 1
        let gen = generation
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run(gen)
        case .notDetermined:
            Log.write("camera: requesting access")
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    guard let self else { return }
                    Log.write("camera: access \(ok ? "granted" : "denied")")
                    self.denied = !ok
                    if ok { self.run(gen) }
                }
            }
        default:
            Log.write("camera: access denied")
            denied = true
        }
    }

    private func run(_ gen: Int) {
        denied = false
        queue.async {
            if !self.configured {
                self.session.beginConfiguration()
                if self.session.canSetSessionPreset(.high) { self.session.sessionPreset = .high }
                let discovery = AVCaptureDevice.DiscoverySession(
                    deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                    mediaType: .video, position: .unspecified)
                let device = discovery.devices.first { $0.deviceType == .builtInWideAngleCamera }
                    ?? discovery.devices.first ?? AVCaptureDevice.default(for: .video)
                if let device {
                    do {
                        let input = try AVCaptureDeviceInput(device: device)
                        if self.session.canAddInput(input) { self.session.addInput(input) }
                        Log.write("camera: using \(device.localizedName)")
                    } catch {
                        Log.write("camera: input failed: \(error.localizedDescription)")
                    }
                } else {
                    Log.write("camera: no camera found")
                }
                self.session.commitConfiguration()
                self.configured = !self.session.inputs.isEmpty
            }
            guard self.configured else {
                DispatchQueue.main.async { self.noCamera = true }
                return
            }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async {
                guard gen == self.generation else { return }
                self.noCamera = false
                withAnimation(NotchView.morph) { self.running = true }
            }
        }
    }

    func stop() {
        generation += 1
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
        withAnimation(NotchView.morph) { running = false }
    }
}

/// Hosts the preview layer as a sublayer so it follows the view's size and can be mirrored
/// around its own center (a view's backing layer is anchored at its corner).
final class CameraPreviewView: NSView {
    let preview: AVCaptureVideoPreviewLayer

    init(session: AVCaptureSession) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        preview.videoGravity = .resizeAspectFill
        layer?.addSublayer(preview)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = bounds
        if let c = preview.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true
        }
        CATransaction.commit()
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> CameraPreviewView { CameraPreviewView(session: session) }
    func updateNSView(_ nsView: CameraPreviewView, context: Context) { nsView.needsLayout = true }
}

/// Mirror tab: the camera turns on when the tab opens and off when it closes.
struct MirrorView: View {
    let fg: Color
    @ObservedObject var cam = CameraMirror.shared

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(fg.opacity(0.07))
            if cam.running {
                CameraPreview(session: cam.session)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if cam.denied {
                VStack(spacing: 6) {
                    Image(systemName: "video.slash.fill").font(.system(size: 22))
                    Text("No camera access").font(.system(size: 12, weight: .semibold))
                    Text("Click to open Privacy settings").font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.55))
                }
                .foregroundStyle(fg.opacity(0.75))
            } else if cam.noCamera {
                VStack(spacing: 6) {
                    Image(systemName: "web.camera").font(.system(size: 22))
                    Text("No camera found").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(fg.opacity(0.75))
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(height: 230)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture {
            if cam.denied {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
            }
        }
        .onAppear { cam.start() }
        .onDisappear { cam.stop() }
        .padding(.vertical, 4)
    }
}
