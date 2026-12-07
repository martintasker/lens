import AVFoundation
import CoreVideo

/// Owns the capture session: device discovery, selection, hot-plug and permission.
/// The newest frame is kept behind a lock so the renderer can pull it on its own schedule.
final class CameraManager: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private static let lastDeviceKey = "lastCameraID"

    /// Called on the main queue whenever the device list or selection changes.
    var onChange: (() -> Void)?
    /// Human-readable problem (permission denied, no camera), or nil.
    private(set) var statusMessage: String?

    private(set) var devices: [AVCaptureDevice] = []
    private(set) var current: AVCaptureDevice?

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "lens.camera.session")
    private let frameQueue = DispatchQueue(label: "lens.camera.frames")

    private let lock = NSLock()
    private var latest: CVPixelBuffer?

    override init() {
        super.init()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: frameQueue)

        let nc = NotificationCenter.default
        for name: Notification.Name in [.AVCaptureDeviceWasConnected, .AVCaptureDeviceWasDisconnected] {
            nc.addObserver(self, selector: #selector(devicesChanged), name: name, object: nil)
        }
    }

    // MARK: Frames

    /// The most recent frame, or nil if none has arrived yet.
    func latestFrame() -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return latest
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock(); latest = buffer; lock.unlock()
    }

    // MARK: Lifecycle

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            refreshDevices(selecting: savedDeviceID())
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted { self.refreshDevices(selecting: self.savedDeviceID()) }
                    else { self.fail("Camera access denied. Enable it in System Settings > Privacy & Security > Camera.") }
                }
            }
        default:
            fail("Camera access denied. Enable it in System Settings > Privacy & Security > Camera.")
        }
    }

    func stop() {
        sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    // MARK: Devices

    static func discoverDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .externalUnknown],
            mediaType: .video, position: .unspecified).devices
    }

    @objc private func devicesChanged() {
        DispatchQueue.main.async {
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
            // Keep the current camera if it is still there, otherwise fall back.
            self.refreshDevices(selecting: self.current?.uniqueID ?? self.savedDeviceID())
        }
    }

    private func refreshDevices(selecting id: String?) {
        devices = Self.discoverDevices()
        if let device = devices.first(where: { $0.uniqueID == id }) ?? devices.first {
            select(device)
        } else {
            current = nil
            sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } }
            fail("No camera found.")
        }
    }

    /// Switch to the next camera in the list (wraps around).
    func cycle() {
        guard devices.count > 1, let cur = current,
              let i = devices.firstIndex(where: { $0.uniqueID == cur.uniqueID }) else { return }
        select(devices[(i + 1) % devices.count])
    }

    func select(_ device: AVCaptureDevice) {
        current = device
        statusMessage = nil
        UserDefaults.standard.set(device.uniqueID, forKey: Self.lastDeviceKey)
        lock.lock(); latest = nil; lock.unlock()

        sessionQueue.async {
            self.session.beginConfiguration()
            self.session.inputs.forEach { self.session.removeInput($0) }
            if self.session.canSetSessionPreset(.hd1280x720) { self.session.sessionPreset = .hd1280x720 }
            if let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input) {
                self.session.addInput(input)
            }
            if !self.session.outputs.contains(self.output), self.session.canAddOutput(self.output) {
                self.session.addOutput(self.output)
            }
            self.session.commitConfiguration()
            if !self.session.isRunning { self.session.startRunning() }
        }
        notify()
    }

    private func savedDeviceID() -> String? { UserDefaults.standard.string(forKey: Self.lastDeviceKey) }

    private func fail(_ message: String) {
        statusMessage = message
        notify()
    }

    private func notify() { DispatchQueue.main.async { self.onChange?() } }
}
