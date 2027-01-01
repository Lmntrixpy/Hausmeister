import AVFoundation
import HACore

/// Watches the front camera for motion, to wake the kiosk screen. Pictures are reduced to a
/// coarse grid of brightness values right away (`MotionDetector`); nothing is stored or sent.
///
/// `@unchecked Sendable`: everything mutable is only touched on `queue`.
nonisolated final class KioskMotionCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private static var device: AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
    }

    /// False in the simulator, for example.
    static var isAvailable: Bool { device != nil }

    static var isAuthorized: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }

    /// Asks once; afterwards iOS only answers with the earlier decision.
    static func requestAccess() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) }

    private let queue = DispatchQueue(label: "Hausmeister.kiosk-motion", qos: .utility)
    private let onMotion: @MainActor @Sendable () -> Void
    private var session: AVCaptureSession?
    private var detector = MotionDetector()
    private var lastChecked = 0.0
    /// Exposure and focus settle after the start, which would look like motion.
    private var ignoredUntil = 0.0

    /// How often pictures are compared, in seconds.
    private static let interval = 0.4
    private static let warmUp = 2.0

    init(onMotion: @escaping @MainActor @Sendable () -> Void) {
        self.onMotion = onMotion
    }

    func start(sensitivity: MotionDetector.Sensitivity) {
        queue.async { [self] in
            detector.sensitivity = sensitivity
            guard session == nil, Self.isAuthorized, let device = Self.device,
                  let input = try? AVCaptureDeviceInput(device: device) else { return }
            let session = AVCaptureSession()
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddInput(input), session.canAddOutput(output) else { return }
            session.beginConfiguration()
            if session.canSetSessionPreset(.low) { session.sessionPreset = .low }
            session.addInput(input)
            session.addOutput(output)
            session.commitConfiguration()
            slowDown(device)
            detector = MotionDetector(sensitivity: sensitivity)
            lastChecked = 0
            ignoredUntil = 0
            session.startRunning()
            self.session = session
        }
    }

    func stop() {
        queue.async { [self] in
            session?.stopRunning()
            session = nil
        }
    }

    /// Few pictures per second save power on a screen that runs all day.
    private func slowDown(_ device: AVCaptureDevice) {
        guard let slowest = device.activeFormat.videoSupportedFrameRateRanges.map(\.minFrameRate).min(),
              (try? device.lockForConfiguration()) != nil else { return }
        let duration = CMTime(seconds: 1 / max(slowest, 5), preferredTimescale: 600)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        device.unlockForConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        // Also after an interruption (background, another app's camera).
        if lastChecked == 0 || time - lastChecked > 5 { ignoredUntil = time + Self.warmUp }
        guard time - lastChecked >= Self.interval, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastChecked = time
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return }
        let height = CVPixelBufferGetHeightOfPlane(pixels, 0), row = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let cells = MotionDetector.cells(luma: UnsafeRawBufferPointer(start: base, count: height * row),
                                         width: CVPixelBufferGetWidthOfPlane(pixels, 0), height: height, bytesPerRow: row)
        guard detector.detect(cells), time >= ignoredUntil else { return }
        Task { @MainActor [onMotion] in onMotion() }
    }
}
