import Foundation
import AVFoundation
import CoreGraphics

/// Measures the camera-to-ball distance with the iPhone's LiDAR during setup.
/// The main 240 fps camera must be stopped while this runs (one camera at a time).
final class LiDARMeasurer: NSObject, AVCaptureDepthDataOutputDelegate {

    static var isAvailable: Bool {
        AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back) != nil
    }

    private let session = AVCaptureSession()
    private let output = AVCaptureDepthDataOutput()
    private let queue = DispatchQueue(label: "batsim.lidar")
    private var samples: [Float] = []
    private var target = CGPoint(x: 0.5, y: 0.5)     // in the depth map, 0-1
    private var completion: ((Double?) -> Void)?
    private var finished = false

    /// - point: the ball in the main camera image (0-1).
    /// - mainFOV: horizontal field of view of the main camera format (degrees).
    /// - mainAspect: width / height of the main camera image.
    /// Calls back on the main thread with inches, or nil.
    func measure(at point: CGPoint, mainFOV: Double, mainAspect: Double,
                 completion: @escaping (Double?) -> Void) {
        queue.async {
            self.completion = completion
            self.samples = []
            self.finished = false
            guard let dev = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: dev) else { self.finish(nil); return }

            self.session.beginConfiguration()
            self.session.sessionPreset = .inputPriority
            for i in self.session.inputs { self.session.removeInput(i) }
            for o in self.session.outputs { self.session.removeOutput(o) }
            guard self.session.canAddInput(input) else { self.session.commitConfiguration(); self.finish(nil); return }
            self.session.addInput(input)
            guard self.session.canAddOutput(self.output) else { self.session.commitConfiguration(); self.finish(nil); return }
            self.session.addOutput(self.output)
            self.output.isFilteringEnabled = true
            self.output.setDelegate(self, callbackQueue: self.queue)

            // Pick a video format that supports 32-bit float depth.
            let depthFormats = dev.formats.filter { f in
                f.supportedDepthDataFormats.contains {
                    CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat32
                }
            }
            guard let fmt = depthFormats.last,
                  let dfmt = fmt.supportedDepthDataFormats.last(where: {
                      CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat32
                  }) else { self.session.commitConfiguration(); self.finish(nil); return }
            do {
                try dev.lockForConfiguration()
                dev.activeFormat = fmt
                dev.activeDepthDataFormat = dfmt
                dev.unlockForConfiguration()
            } catch { self.session.commitConfiguration(); self.finish(nil); return }
            self.session.commitConfiguration()

            // Map the point from the main camera's view into the LiDAR camera's view.
            let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            let lAspect = Double(dims.width) / Double(max(dims.height, 1))
            let tanMainX = tan(mainFOV * .pi / 360)
            let tanLX = tan(Double(fmt.videoFieldOfView) * .pi / 360)
            let tanMainY = tanMainX / mainAspect
            let tanLY = tanLX / lAspect
            self.target = CGPoint(x: 0.5 + (point.x - 0.5) * tanMainX / tanLX,
                                  y: 0.5 + (point.y - 0.5) * tanMainY / tanLY)

            self.session.startRunning()
            self.queue.asyncAfter(deadline: .now() + 4) { self.finish(self.median()) }
        }
    }

    func depthDataOutput(_ output: AVCaptureDepthDataOutput, didOutput depthData: AVDepthData,
                         timestamp: CMTime, connection: AVCaptureConnection) {
        guard !finished else { return }
        let d = depthData.depthDataType == kCVPixelFormatType_DepthFloat32
            ? depthData : depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let map = d.depthDataMap
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        let rb = CVPixelBufferGetBytesPerRow(map)
        guard let base = CVPixelBufferGetBaseAddress(map) else { return }
        let cx = Int(target.x * Double(w)), cy = Int(target.y * Double(h))
        for dy in -2...2 {
            for dx in -2...2 {
                let x = cx + dx, y = cy + dy
                guard x >= 0, x < w, y >= 0, y < h else { continue }
                let v = (base + y * rb).assumingMemoryBound(to: Float32.self)[x]
                if v.isFinite && v > 0.2 && v < 6 { samples.append(v) }
            }
        }
        if samples.count >= 300 { finish(median()) }
    }

    private func median() -> Double? {
        guard samples.count >= 20 else { return nil }
        let s = samples.sorted()
        return Double(s[s.count / 2]) * 39.3701      // meters → inches
    }

    private func finish(_ inches: Double?) {
        guard !finished else { return }
        finished = true
        if session.isRunning { session.stopRunning() }
        let c = completion
        completion = nil
        DispatchQueue.main.async { c?(inches) }
    }
}
