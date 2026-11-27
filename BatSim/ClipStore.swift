import Foundation
import AVFoundation
import CoreGraphics
import Photos

/// Grayscale slow-motion clip frames in memory.
struct ClipFrames {
    var width: Int
    var height: Int
    var frames: [Data]
}

/// Writes each hit's clip as a small H.264 movie (already 8× slow: 240 fps shot, played at 30),
/// reads it back for replay and analysis, and exports to Photos.
enum ClipStore {

    static func write(frames: [Data], width: Int, height: Int, completion: @escaping (String?) -> Void) {
        guard !frames.isEmpty else { completion(nil); return }
        DispatchQueue.global(qos: .utility).async {
            let name = UUID().uuidString + ".mov"
            let url = Store.clipURL(name)
            guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else {
                completion(nil); return
            }
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
            guard writer.canAdd(input) else { completion(nil); return }
            writer.add(input)
            guard writer.startWriting() else { completion(nil); return }
            writer.startSession(atSourceTime: .zero)

            for (i, frame) in frames.enumerated() {
                var waited = 0
                while !input.isReadyForMoreMediaData && waited < 500 { usleep(2000); waited += 1 }
                guard let pool = adaptor.pixelBufferPool else { break }
                var pbOut: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut)
                guard let pb = pbOut else { continue }
                CVPixelBufferLockBaseAddress(pb, [])
                if let yBase = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
                    let rb = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
                    frame.withUnsafeBytes { raw in
                        guard let src = raw.baseAddress else { return }
                        for row in 0..<height {
                            memcpy(yBase + row * rb, src + row * width, width)
                        }
                    }
                }
                if let cBase = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
                    let rb = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
                    let rows = CVPixelBufferGetHeightOfPlane(pb, 1)
                    memset(cBase, 128, rb * rows)
                }
                CVPixelBufferUnlockBaseAddress(pb, [])
                adaptor.append(pb, withPresentationTime: CMTime(value: Int64(i), timescale: 30))
            }
            input.markAsFinished()
            writer.finishWriting {
                completion(writer.status == .completed ? name : nil)
            }
        }
    }

    /// Decode a saved clip back into grayscale frames.
    static func load(_ name: String) async -> ClipFrames? {
        let url = Store.clipURL(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return nil }
        reader.add(out)
        guard reader.startReading() else { return nil }

        var frames: [Data] = []
        var w = 0, h = 0
        while let sample = out.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            w = CVPixelBufferGetWidthOfPlane(pb, 0)
            h = CVPixelBufferGetHeightOfPlane(pb, 0)
            let rb = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            if let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
                var d = Data(count: w * h)
                d.withUnsafeMutableBytes { dst in
                    guard let dp = dst.baseAddress else { return }
                    for row in 0..<h { memcpy(dp + row * w, base + row * rb, w) }
                }
                frames.append(d)
            }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
        }
        guard !frames.isEmpty else { return nil }
        return ClipFrames(width: w, height: h, frames: frames)
    }

    static func delete(_ name: String) {
        try? FileManager.default.removeItem(at: Store.clipURL(name))
    }

    /// Save a clip to the Photos library (asks permission the first time).
    static func exportToPhotos(_ name: String, completion: @escaping (Bool) -> Void) {
        let url = Store.clipURL(name)
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { ok, _ in
                DispatchQueue.main.async { completion(ok) }
            }
        }
    }
}

enum GrayImage {
    static func make(_ data: Data, width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: height,
                       bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true,
                       intent: .defaultIntent)
    }
}
