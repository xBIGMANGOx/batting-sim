import AVFoundation
import Vision
import UIKit
import QuartzCore

/// Runs the back camera at the highest frame rate it can, checks the light,
/// feeds every frame to the ball tracker, and optionally runs live body-pose detection.
final class CameraManager: NSObject, ObservableObject {

    // MARK: - Capture objects
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "batsim.camera.session")
    private let videoQueue = DispatchQueue(label: "batsim.camera.video", qos: .userInteractive)
    private let poseQueue = DispatchQueue(label: "batsim.camera.pose", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var configured = false

    // MARK: - Published state (always set on the main thread)
    @Published var authorized = false
    @Published var statusText = "Starting camera…"
    @Published var availableFPS: [Double] = []
    @Published var targetFPS: Double = 240
    @Published var formatLabel = "—"
    @Published var measuredFPS: Double = 0
    @Published var droppedLastSecond = 0
    @Published var totalDropped = 0
    @Published var shutterDenominator: Double = 1000     // shutter = 1/x second
    @Published var currentISO: Float = 0
    @Published var isoRatio: Double = 0                  // current ISO / max ISO
    @Published var lightTooDark = false                  // even max ISO can't keep brightness
    @Published var brightness: Double = 0                // 0-1 average luma
    @Published var focusLocked = false
    @Published var poseEnabled = false { didSet { let v = poseEnabled; videoQueue.async { self.poseOn = v } } }
    @Published var joints: [VNHumanBodyPoseObservation.JointName: CGPoint] = [:]
    @Published var poseFPS: Double = 0
    @Published var thermal: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState

    // Ball tracking
    @Published var trackerState: BallTracker.State = .needsSetup
    @Published var overlay = LiveOverlay()
    @Published var message: String?
    @Published var teeDistanceInches: Double?
    @Published var measuringDistance = false
    @Published var autoReducedFPS = false
    private let tracker = BallTracker()
    private let lidar = LiDARMeasurer()

    /// A real hit was tracked (called on the main thread).
    var onTrackedHit: ((TrackedHit) -> Void)?

    // MARK: - Video-queue-only state
    private var frameCount = 0
    private var dropCount = 0
    private var windowStart: CFTimeInterval = 0
    private var frameIndex = 0
    private var poseStride = 8
    private var poseOn = false
    private let poseLock = NSLock()
    private var poseBusy = false
    private var poseCount = 0
    private var poseWindowStart: CFTimeInterval = 0

    // Light level measured in auto-exposure mode: ISO x exposure seconds.
    private var autoExposureProduct: Double = 0

    override init() {
        super.init()
        tracker.onState = { [weak self] s in DispatchQueue.main.async { self?.trackerState = s } }
        tracker.onOverlay = { [weak self] o in DispatchQueue.main.async { self?.overlay = o } }
        tracker.onMessage = { [weak self] m in DispatchQueue.main.async { self?.show(m) } }
        tracker.onHit = { [weak self] h in DispatchQueue.main.async { self?.onTrackedHit?(h) } }
        tracker.onTeeSet = { [weak self] s in
            DispatchQueue.main.async {
                guard let self else { return }
                self.teeDistanceInches = s.distanceInches
                // New tee position: measure its distance with LiDAR automatically.
                if s.distanceInches == nil && LiDARMeasurer.isAvailable {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.measureTeeDistance() }
                }
            }
        }
        teeDistanceInches = tracker.setup?.distanceInches
        NotificationCenter.default.addObserver(
            self, selector: #selector(thermalChanged),
            name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
    }

    @objc private func thermalChanged() {
        let state = ProcessInfo.processInfo.thermalState
        DispatchQueue.main.async {
            self.thermal = state
            // Protect the phone: drop the frame rate when it gets hot.
            if state == .serious, self.targetFPS > 120, self.availableFPS.contains(120) {
                self.autoReducedFPS = true
                self.setFPS(120)
                self.show("Phone is hot: switched to 120 fps")
            } else if state == .critical, self.targetFPS > 60, self.availableFPS.contains(60) {
                self.autoReducedFPS = true
                self.setFPS(60)
                self.show("Phone is very hot: switched to 60 fps. Give it a break.")
            }
        }
    }

    // MARK: - Start / stop

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorized = true
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    self.authorized = granted
                    if granted { self.configureAndRun() } else { self.statusText = "Camera access denied. Allow it in Settings → MAG Batting Simulator." }
                }
            }
        default:
            statusText = "Camera access denied. Allow it in Settings → MAG Batting Simulator."
        }
    }

    func stop() {
        sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func configureAndRun() {
        sessionQueue.async {
            if !self.configured {
                guard self.configureSession() else { return }
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
            self.meterLight()
        }
    }

    private func configureSession() -> Bool {
        session.beginConfiguration()
        session.sessionPreset = .inputPriority

        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: dev),
              session.canAddInput(input) else {
            session.commitConfiguration()
            publish { $0.statusText = "Couldn't open the back camera." }
            return false
        }
        session.addInput(input)

        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(videoOutput) else {
            session.commitConfiguration()
            publish { $0.statusText = "Couldn't start video output." }
            return false
        }
        session.addOutput(videoOutput)

        if let conn = videoOutput.connection(with: .video) {
            if conn.isVideoRotationAngleSupported(0) { conn.videoRotationAngle = 0 }   // sensor native = landscape right
            if conn.isVideoStabilizationSupported { conn.preferredVideoStabilizationMode = .off }
        }
        session.commitConfiguration()
        device = dev

        // Which frame rates can this camera do at up to 1080p?
        let options = [60.0, 120.0, 240.0].filter { bestFormat(for: $0, on: dev) != nil }
        let start = options.last ?? 60
        publish { $0.availableFPS = options; $0.targetFPS = start }
        applyFormat(fps: start)
        return true
    }

    // MARK: - Format / frame rate

    func setFPS(_ fps: Double) {
        targetFPS = fps
        sessionQueue.async {
            self.applyFormat(fps: fps)
            self.meterLight()
        }
    }

    private func dims(_ f: AVCaptureDevice.Format) -> CMVideoDimensions {
        CMVideoFormatDescriptionGetDimensions(f.formatDescription)
    }

    private func bestFormat(for fps: Double, on dev: AVCaptureDevice) -> AVCaptureDevice.Format? {
        let okTypes: Set<FourCharCode> = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                          kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        let candidates = dev.formats.filter { f in
            let d = dims(f)
            let sub = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            return okTypes.contains(sub) && d.height <= 1080 &&
                f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= fps - 0.5 }
        }
        // Highest resolution first; prefer full-range when tied.
        return candidates.max { a, b in
            let da = dims(a), db = dims(b)
            let pa = Int(da.width) * Int(da.height), pb = Int(db.width) * Int(db.height)
            if pa != pb { return pa < pb }
            return CMFormatDescriptionGetMediaSubType(a.formatDescription) != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        }
    }

    private func applyFormat(fps: Double) {
        guard let dev = device, let fmt = bestFormat(for: fps, on: dev) else {
            publish { $0.statusText = "This camera can't do \(Int(fps)) fps." }
            return
        }
        do {
            try dev.lockForConfiguration()
            dev.activeFormat = fmt
            let frame = CMTime(value: 1, timescale: CMTimeScale(fps.rounded()))
            dev.activeVideoMinFrameDuration = frame
            dev.activeVideoMaxFrameDuration = frame
            dev.unlockForConfiguration()
        } catch {
            publish { $0.statusText = "Couldn't set \(Int(fps)) fps: \(error.localizedDescription)" }
            return
        }
        let d = dims(fmt)
        let stride = max(1, Int((fps / 30).rounded()))   // run pose ~30 times a second
        let fov = Double(fmt.videoFieldOfView)
        videoQueue.async {
            self.tracker.setFieldOfView(fov)
            self.poseStride = stride
            self.frameCount = 0; self.dropCount = 0; self.windowStart = 0
        }
        publish {
            $0.formatLabel = "\(d.width)×\(d.height) @ \(Int(fps)) fps"
            $0.statusText = "Running"
            $0.totalDropped = 0
        }
    }

    // MARK: - Exposure (fast shutter + light check)

    /// Let auto-exposure settle, note how much light there is, then lock a fast shutter.
    func meterLight() {
        sessionQueue.async {
            guard let dev = self.device else { return }
            do {
                try dev.lockForConfiguration()
                if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
                dev.unlockForConfiguration()
            } catch { return }
            self.sessionQueue.asyncAfter(deadline: .now() + 1.2) {
                self.autoExposureProduct = Double(dev.iso) * dev.exposureDuration.seconds
                self.applyShutterOnQueue()
            }
        }
    }

    func setShutter(_ denominator: Double) {
        shutterDenominator = denominator
        sessionQueue.async {
            self.shutterOnQueue = denominator
            self.applyShutterOnQueue()
        }
    }

    private var shutterOnQueue: Double = 1000   // session-queue copy of shutterDenominator

    private func applyShutterOnQueue() {
        guard let dev = device, autoExposureProduct > 0 else { return }
        let fmt = dev.activeFormat
        let denom = shutterOnQueue

        // Shutter can't be longer than one frame or outside the format's limits.
        var seconds = 1.0 / denom
        let frameSeconds = dev.activeVideoMinFrameDuration.seconds
        seconds = min(seconds, frameSeconds, fmt.maxExposureDuration.seconds)
        seconds = max(seconds, fmt.minExposureDuration.seconds)

        // Keep the same brightness auto-exposure chose, if ISO allows it.
        let wantedISO = autoExposureProduct / seconds
        let iso = Float(min(max(wantedISO, Double(fmt.minISO)), Double(fmt.maxISO)))
        let tooDark = wantedISO > Double(fmt.maxISO) * 1.05

        do {
            try dev.lockForConfiguration()
            if dev.isExposureModeSupported(.custom) {
                dev.setExposureModeCustom(duration: CMTime(seconds: seconds, preferredTimescale: 1_000_000), iso: iso, completionHandler: nil)
            }
            dev.unlockForConfiguration()
        } catch { return }

        publish {
            $0.currentISO = iso
            $0.isoRatio = Double(iso / fmt.maxISO)
            $0.lightTooDark = tooDark
        }
    }

    // MARK: - Focus

    /// Tap-to-focus at a point in capture-device coordinates (0-1), then hold it.
    func focus(at devicePoint: CGPoint) {
        sessionQueue.async {
            guard let dev = self.device else { return }
            do {
                try dev.lockForConfiguration()
                if dev.isFocusPointOfInterestSupported { dev.focusPointOfInterest = devicePoint }
                if dev.isFocusModeSupported(.autoFocus) { dev.focusMode = .autoFocus }   // focuses once, then holds
                dev.unlockForConfiguration()
                self.publish { $0.focusLocked = true }
            } catch {}
        }
    }

    func toggleFocusLock() {
        sessionQueue.async {
            guard let dev = self.device else { return }
            do {
                try dev.lockForConfiguration()
                let lock = dev.focusMode != .locked
                if lock, dev.isFocusModeSupported(.locked) {
                    dev.focusMode = .locked
                } else if dev.isFocusModeSupported(.continuousAutoFocus) {
                    dev.focusMode = .continuousAutoFocus
                }
                dev.unlockForConfiguration()
                let locked = dev.focusMode != .continuousAutoFocus
                self.publish { $0.focusLocked = locked }
            } catch {}
        }
    }

    // MARK: - Ball tracking

    /// Tap point in capture-device coordinates (0-1, same as the tracker's image).
    func setTee(at devicePoint: CGPoint) {
        videoQueue.async { self.tracker.requestTeeSetup(at: devicePoint) }
    }

    func setRequireSound(_ on: Bool) {
        videoQueue.async { self.tracker.requireSound = on }
    }

    /// Microphone crack, host-time seconds.
    func crackHeard(at time: Double) {
        videoQueue.async { self.tracker.addCrack(at: time) }
    }

    /// Stop the 240 fps camera briefly, measure the tee distance with LiDAR, restart.
    func measureTeeDistance() {
        guard let center = overlay.teeCenter else { show("Set the tee first"); return }
        guard LiDARMeasurer.isAvailable else { show("No LiDAR on this phone; ball size is used instead"); return }
        measuringDistance = true
        let fov = tracker.fieldOfView
        let aspect = Double(tracker.W) / Double(max(tracker.H, 1))
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.lidar.measure(at: center, mainFOV: fov, mainAspect: aspect) { inches in
                self.measuringDistance = false
                if let d = inches {
                    let toCenter = d + BallTracker.ballRadiusInches     // LiDAR sees the front of the ball
                    self.videoQueue.async { self.tracker.setTeeDistance(toCenter) }
                    self.teeDistanceInches = toCenter
                    self.show(String(format: "Tee is %.1f ft from the camera", toCenter / 12))
                } else {
                    self.show("LiDAR couldn't measure; ball size is used instead")
                }
                self.sessionQueue.async {
                    if !self.session.isRunning { self.session.startRunning() }
                    self.meterLight()
                }
            }
        }
    }

    private var messageToken = 0
    func show(_ text: String) {
        message = text
        messageToken += 1
        let token = messageToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if self.messageToken == token { self.message = nil }
        }
    }

    // MARK: - Helpers

    private func publish(_ change: @escaping (CameraManager) -> Void) {
        DispatchQueue.main.async { change(self) }
    }
}

// MARK: - Frames

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        countFrame()
        frameIndex &+= 1

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        // Timestamps on the host clock, so they line up with the microphone.
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let host = CMClockGetHostTimeClock()
        let time = CMSyncConvertTime(pts, from: session.synchronizationClock ?? host, to: host).seconds
        tracker.process(pixelBuffer, time: time)

        if frameIndex % 15 == 0 {
            let b = averageLuma(pixelBuffer)
            publish { $0.brightness = b }
        }

        if poseOn, frameIndex % poseStride == 0 {
            runPoseIfIdle(pixelBuffer)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        dropCount += 1
    }

    private func countFrame() {
        let now = CACurrentMediaTime()
        if windowStart == 0 { windowStart = now; frameCount = 0; dropCount = 0; return }
        frameCount += 1
        let elapsed = now - windowStart
        if elapsed >= 1.0 {
            let fps = Double(frameCount) / elapsed
            let dropped = dropCount
            publish {
                $0.measuredFPS = fps
                $0.droppedLastSecond = dropped
                $0.totalDropped += dropped
            }
            windowStart = now; frameCount = 0; dropCount = 0
        }
    }

    /// Average brightness of the Y (luma) plane, sampled on a coarse grid.
    private func averageLuma(_ buffer: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return 0 }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0, n = 0
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                sum += Int(ptr[y * rowBytes + x]); n += 1
                x += 24
            }
            y += 24
        }
        return n > 0 ? Double(sum) / Double(n) / 255.0 : 0
    }

    // MARK: Pose

    private func runPoseIfIdle(_ buffer: CVPixelBuffer) {
        poseLock.lock()
        if poseBusy { poseLock.unlock(); return }
        poseBusy = true
        poseLock.unlock()

        poseQueue.async {
            defer {
                self.poseLock.lock(); self.poseBusy = false; self.poseLock.unlock()
            }
            let request = VNDetectHumanBodyPoseRequest()
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
            do { try handler.perform([request]) } catch { return }

            var points: [VNHumanBodyPoseObservation.JointName: CGPoint] = [:]
            // Pick the person with the most confident joints (the hitter, usually closest).
            let best = (request.results ?? []).max { a, b in
                ((try? a.recognizedPoints(.all).values.filter { $0.confidence > 0.3 }.count) ?? 0) <
                ((try? b.recognizedPoints(.all).values.filter { $0.confidence > 0.3 }.count) ?? 0)
            }
            if let obs = best, let all = try? obs.recognizedPoints(.all) {
                for (name, p) in all where p.confidence > 0.3 {
                    points[name] = p.location   // normalized, origin bottom-left
                }
            }

            let now = CACurrentMediaTime()
            self.poseCount += 1
            if self.poseWindowStart == 0 { self.poseWindowStart = now }
            var rate: Double? = nil
            if now - self.poseWindowStart >= 1.0 {
                rate = Double(self.poseCount) / (now - self.poseWindowStart)
                self.poseCount = 0; self.poseWindowStart = now
            }
            self.publish {
                $0.joints = points
                if let r = rate { $0.poseFPS = r }
            }
        }
    }
}
