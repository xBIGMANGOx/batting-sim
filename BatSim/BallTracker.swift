import Foundation
import CoreVideo
import CoreGraphics

// MARK: - Data types

/// One sighting of the ball, in the tracker's downscaled image (pixels, y down).
struct TrackPoint {
    let x: Double
    let y: Double
    let r: Double      // apparent radius in pixels
    let t: Double      // seconds (capture clock)
}

/// The tee position and how the ball looks on it, saved between sessions.
struct TeeSetup: Codable {
    var u: Double          // center x, 0-1 of image width
    var v: Double          // center y, 0-1 of image height
    var ur: Double         // ball radius as a fraction of image width
    var ballLuma: Double   // brightness of the ball
    var ringLuma: Double   // brightness of what's around it
    var contrast: Double { ballLuma - ringLuma }
}

/// Grayscale slow-motion frames around one hit.
final class ReplayClip {
    let width: Int
    let height: Int
    let frames: [Data]
    let times: [Double]
    init(width: Int, height: Int, frames: [Data], times: [Double]) {
        self.width = width; self.height = height; self.frames = frames; self.times = times
    }
}

struct HitResult: Identifiable {
    let id = UUID()
    let date = Date()
    var speedMPH: Double
    var launchDeg: Double
    var sprayDeg: Double        // + = toward the camera = opposite field
    var rightHanded: Bool
    var carryFt: Double
    var points: [TrackPoint]
    var replay: ReplayClip?

    var directionLabel: String {
        let d = Int(abs(sprayDeg).rounded())
        if sprayDeg > 12 { return "Oppo \(d)°" }
        if sprayDeg < -12 { return "Pull \(d)°" }
        return "Center"
    }
    var isDribbler: Bool { speedMPH < 4 }
}

/// What the screen overlay draws, in 0-1 image coordinates.
struct LiveOverlay {
    var teeCenter: CGPoint?
    var teeRadiusU: CGFloat = 0       // fraction of image width
    var trail: [CGPoint] = []
    var state: BallTracker.State = .needsSetup
}

// MARK: - Tracker

/// Runs on the camera's video queue, once per frame.
/// Watches the tee, notices when the ball leaves it, follows the ball's flight,
/// and turns the sightings into a hit.
final class BallTracker {

    enum State: String {
        case needsSetup = "Tap “Set tee”, then tap the ball"
        case waiting = "Waiting for a ball on the tee"
        case ready = "READY"
        case tracking = "Tracking…"
    }

    // Callbacks (called on the video queue; the owner hops to main).
    var onState: ((State) -> Void)?
    var onHit: ((HitResult) -> Void)?
    var onMessage: ((String) -> Void)?
    var onOverlay: ((LiveOverlay) -> Void)?

    // Downscaled grayscale image size.
    let W = 640
    private(set) var H = 360
    private var srcW = 0, srcH = 0
    private var xIdx: [Int] = []
    private var yIdx: [Int] = []

    // Ring buffer of recent frames (about 1.5 s at 240 fps).
    private let ringCount = 360
    private var ring: UnsafeMutablePointer<UInt8>?
    private var ringTimes: [Double] = []
    private var head = 0
    private var written = 0

    // Work buffers.
    private var reference: [UInt8] = []
    private var mask: [UInt8] = []
    private var queue: [Int32] = []

    // Tee.
    private var setup: TeeSetup?
    private var teeX = 0.0, teeY = 0.0, teeR = 0.0
    private var innerIdx: [Int] = []
    private var ringIdx: [Int] = []
    private var pendingTap: CGPoint?

    // Camera geometry.
    private var fovDeg = 70.0
    private var focal = 500.0

    // State machine.
    private(set) var state: State = .needsSetup {
        didSet { if state != oldValue { onState?(state) } }
    }
    private var presentStreak = 0
    private var goneStreak = 0
    private var sinceRefresh = 0
    private var contactSlot = 0
    private var trackFrames = 0
    private var missStreak = 0
    private var points: [TrackPoint] = []
    private var lastTrail: [CGPoint] = []
    private var overlayTick = 0

    private let ballRadiusInches = 1.45     // regulation baseball, 9 in around
    private let setupKey = "batsim.teeSetup.v1"

    init() {
        if let d = UserDefaults.standard.data(forKey: setupKey),
           let s = try? JSONDecoder().decode(TeeSetup.self, from: d) {
            setup = s
        }
    }

    deinit { ring?.deallocate() }

    // MARK: Inputs

    func setFieldOfView(_ degrees: Double) {
        fovDeg = degrees
        focal = (Double(W) / 2) / tan(fovDeg * .pi / 360)
    }

    /// Next frame, use the ball under this point (0-1 image coordinates) as the tee position.
    func requestTeeSetup(at point: CGPoint) {
        pendingTap = point
    }

    // MARK: Per-frame

    func process(_ buffer: CVPixelBuffer, time: Double) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return }
        let w = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let h = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        ensureBuffers(srcWidth: w, srcHeight: h)
        guard let ring else { return }

        // Downscale the luma plane into the next ring slot.
        head = (head + 1) % ringCount
        let cur = ring + head * W * H
        let src = base.assumingMemoryBound(to: UInt8.self)
        let outW = W, outH = H
        xIdx.withUnsafeBufferPointer { xi in
            yIdx.withUnsafeBufferPointer { yi in
                for oy in 0..<outH {
                    let srow = src + yi[oy] * rowBytes
                    let drow = cur + oy * outW
                    for ox in 0..<outW { drow[ox] = srow[xi[ox]] }
                }
            }
        }
        ringTimes[head] = time
        written += 1

        if let tap = pendingTap {
            pendingTap = nil
            setUpTee(at: tap, frame: cur)
        }

        if setup == nil {
            state = .needsSetup
        } else {
            step(frame: cur, time: time)
        }

        overlayTick += 1
        if overlayTick % 8 == 0 { publishOverlay() }
    }

    private func ensureBuffers(srcWidth w: Int, srcHeight h: Int) {
        if w == srcW && h == srcH && ring != nil { return }
        srcW = w; srcH = h
        H = max(1, Int((Double(W) * Double(h) / Double(w)).rounded()))
        xIdx = (0..<W).map { min(w - 1, Int((Double($0) + 0.5) * Double(w) / Double(W))) }
        yIdx = (0..<H).map { min(h - 1, Int((Double($0) + 0.5) * Double(h) / Double(H))) }
        ring?.deallocate()
        let p = UnsafeMutablePointer<UInt8>.allocate(capacity: ringCount * W * H)
        p.initialize(repeating: 0, count: ringCount * W * H)
        ring = p
        ringTimes = Array(repeating: 0, count: ringCount)
        reference = Array(repeating: 0, count: W * H)
        mask = Array(repeating: 0, count: W * H)
        queue = Array(repeating: 0, count: W * H)
        head = 0; written = 0
        focal = (Double(W) / 2) / tan(fovDeg * .pi / 360)
        applyTeeGeometry()
        resetToWaiting()
    }

    // MARK: State machine

    private func step(frame cur: UnsafeMutablePointer<UInt8>, time: Double) {
        guard let s = setup else { return }
        switch state {
        case .needsSetup:
            resetToWaiting()

        case .waiting:
            // A ball is on the tee when the tee spot is clearly brighter than around it.
            let c = mean(cur, innerIdx) - mean(cur, ringIdx)
            presentStreak = c > 0.5 * s.contrast ? presentStreak + 1 : 0
            if presentStreak >= 48 {                 // steady for 0.2 s
                copyReference(cur)
                sinceRefresh = 0; goneStreak = 0
                state = .ready
            }

        case .ready:
            // The ball has left when the tee spot no longer matches the "ball on tee" picture.
            let diff = meanAbsDiff(cur, innerIdx)
            if diff > 0.45 * s.contrast {
                goneStreak += 1
            } else {
                goneStreak = 0
                sinceRefresh += 1
                if sinceRefresh >= 24 && diff < 0.15 * s.contrast {
                    copyReference(cur)               // keep up with the hitter moving
                    sinceRefresh = 0
                }
            }
            if goneStreak >= 2 {
                contactSlot = (head - 2 + ringCount) % ringCount
                points.removeAll()
                trackFrames = 0; missStreak = 0
                state = .tracking
                trackStep(frame: cur, time: time)
            }

        case .tracking:
            trackStep(frame: cur, time: time)
        }
    }

    private func resetToWaiting() {
        presentStreak = 0; goneStreak = 0
        state = setup == nil ? .needsSetup : .waiting
    }

    // MARK: Flight tracking

    private func trackStep(frame cur: UnsafeMutablePointer<UInt8>, time: Double) {
        trackFrames += 1
        let r0 = points.last?.r ?? teeR

        // Where to look this frame.
        var px = teeX, py = teeY - 2 * teeR, rx = 14 * teeR, ry = 10 * teeR
        if points.count >= 2 {
            let a = points[points.count - 2], b = points[points.count - 1]
            let dt = b.t - a.t
            let k = dt > 0 ? (time - b.t) / dt : 1
            px = b.x + (b.x - a.x) * k
            py = b.y + (b.y - a.y) * k
            let stepPx = hypot(b.x - a.x, b.y - a.y) * k
            rx = 4 * r0 + 0.6 * stepPx
            ry = rx
        } else if let b = points.last {
            px = b.x; py = b.y; rx = 16 * teeR; ry = 10 * teeR
        }

        if let f = findBall(cur, px: px, py: py, rx: rx, ry: ry, expectedR: r0) {
            points.append(TrackPoint(x: f.x, y: f.y, r: f.r, t: time))
            missStreak = 0
        } else {
            missStreak += 1
        }

        var atEdge = false
        if let p = points.last {
            let m = 2 * teeR
            atEdge = p.x < m || p.x > Double(W) - m || p.y < m || p.y > Double(H) - m
        }
        let done = atEdge
            || points.count >= 40
            || trackFrames >= 120
            || (points.count >= 4 && missStreak >= 4)
            || (points.count < 4 && missStreak >= 16)
        if done { finishTracking() }
    }

    private func findBall(_ cur: UnsafeMutablePointer<UInt8>, px: Double, py: Double,
                          rx: Double, ry: Double, expectedR r0: Double) -> (x: Double, y: Double, r: Double)? {
        guard let s = setup else { return nil }
        let threshold = Int(s.ringLuma + 0.5 * (s.ballLuma - s.ringLuma))
        let x0 = max(0, Int(px - rx)), x1 = min(W - 1, Int(px + rx))
        let y0 = max(0, Int(py - ry)), y1 = min(H - 1, Int(py + ry))
        guard x0 < x1, y0 < y1 else { return nil }

        let expectedArea = Double.pi * r0 * r0
        let firstSighting = points.isEmpty
        let w = W
        let tx = teeX, ty = teeY, tr = teeR
        var best: (x: Double, y: Double, r: Double, d: Double)? = nil

        reference.withUnsafeBufferPointer { ref in
            mask.withUnsafeMutableBufferPointer { m in
                queue.withUnsafeMutableBufferPointer { q in
                    for y in y0...y1 { for x in x0...x1 { m[y * w + x] = 0 } }

                    // A ball pixel is bright AND changed since the "ball on tee" picture.
                    @inline(__always) func isBall(_ i: Int) -> Bool {
                        let v = Int(cur[i])
                        return v >= threshold && abs(v - Int(ref[i])) >= 25
                    }

                    for y in y0...y1 {
                        for x in x0...x1 {
                            let i = y * w + x
                            if m[i] != 0 { continue }
                            if !isBall(i) { m[i] = 1; continue }

                            // Flood-fill one bright blob.
                            var qh = 0, qt = 0
                            q[qt] = Int32(i); qt += 1; m[i] = 2
                            var area = 0, sx = 0, sy = 0
                            var mnx = x, mxx = x, mny = y, mxy = y
                            while qh < qt {
                                let j = Int(q[qh]); qh += 1
                                let jx = j % w, jy = j / w
                                area += 1; sx += jx; sy += jy
                                if jx < mnx { mnx = jx }; if jx > mxx { mxx = jx }
                                if jy < mny { mny = jy }; if jy > mxy { mxy = jy }
                                if jx > x0 { let k = j - 1; if m[k] == 0 { if isBall(k) { m[k] = 2; q[qt] = Int32(k); qt += 1 } else { m[k] = 1 } } }
                                if jx < x1 { let k = j + 1; if m[k] == 0 { if isBall(k) { m[k] = 2; q[qt] = Int32(k); qt += 1 } else { m[k] = 1 } } }
                                if jy > y0 { let k = j - w; if m[k] == 0 { if isBall(k) { m[k] = 2; q[qt] = Int32(k); qt += 1 } else { m[k] = 1 } } }
                                if jy < y1 { let k = j + w; if m[k] == 0 { if isBall(k) { m[k] = 2; q[qt] = Int32(k); qt += 1 } else { m[k] = 1 } } }
                            }

                            // Keep blobs that are ball-sized and roughly round.
                            let a = Double(area)
                            if a < 0.25 * expectedArea || a > 6 * expectedArea + 30 { continue }
                            let bw = Double(mxx - mnx + 1), bh = Double(mxy - mny + 1)
                            if max(bw, bh) / min(bw, bh) > 3.5 { continue }
                            let cx = Double(sx) / a, cy = Double(sy) / a
                            if firstSighting && hypot(cx - tx, cy - ty) < 0.8 * tr { continue }
                            let d = hypot(cx - px, cy - py)
                            if best == nil || d < best!.d {
                                // Motion blur stretches the ball along its path; the short side is its size.
                                best = (cx, cy, min(bw, bh) / 2, d)
                            }
                        }
                    }
                }
            }
        }
        if let b = best { return (b.x, b.y, b.r) }
        return nil
    }

    private func finishTracking() {
        let pts = points
        lastTrail = pts.map { CGPoint(x: $0.x / Double(W), y: $0.y / Double(H)) }
        resetToWaiting()

        guard pts.count >= 4 else {
            if !pts.isEmpty { onMessage?("Ball left the tee, but its flight wasn't tracked") }
            return
        }
        guard var hit = HitMath.solve(points: pts, focal: focal,
                                      cx: Double(W) / 2, cy: Double(H) / 2,
                                      ballRadius: ballRadiusInches) else {
            onMessage?("Couldn't measure that one")
            return
        }
        hit.replay = makeClip(from: (contactSlot - 84 + ringCount) % ringCount, to: head)
        onHit?(hit)
    }

    private func makeClip(from start: Int, to end: Int) -> ReplayClip? {
        guard let ring else { return nil }
        let count = min(written, (end - start + ringCount) % ringCount + 1)
        guard count > 1 else { return nil }
        let first = (end - count + 1 + ringCount) % ringCount
        var frames: [Data] = []
        var times: [Double] = []
        frames.reserveCapacity(count)
        for k in 0..<count {
            let slot = (first + k) % ringCount
            frames.append(Data(bytes: ring + slot * W * H, count: W * H))
            times.append(ringTimes[slot])
        }
        return ReplayClip(width: W, height: H, frames: frames, times: times)
    }

    // MARK: Tee setup

    private func setUpTee(at tap: CGPoint, frame cur: UnsafeMutablePointer<UInt8>) {
        let px = Int(tap.x * Double(W)), py = Int(tap.y * Double(H))
        let x0 = max(0, px - 40), x1 = min(W - 1, px + 40)
        let y0 = max(0, py - 40), y1 = min(H - 1, py + 40)
        guard x0 < x1, y0 < y1 else { return }

        // Brightest spot near the tap, against the area's average.
        var sum = 0, n = 0, maxV = 0, maxI = -1
        for y in y0...y1 {
            for x in x0...x1 {
                let v = Int(cur[y * W + x])
                sum += v; n += 1
                if hypot(Double(x - px), Double(y - py)) <= 25 && v > maxV { maxV = v; maxI = y * W + x }
            }
        }
        let avg = sum / max(n, 1)
        guard maxI >= 0, maxV - avg > 30 else {
            onMessage?("Couldn't find the ball. Tap right on it, with something dark behind it.")
            return
        }
        let threshold = (maxV + avg) / 2

        // Flood-fill the ball.
        for y in y0...y1 { for x in x0...x1 { mask[y * W + x] = 0 } }
        var stack = [maxI]
        mask[maxI] = 1
        var area = 0, sx = 0, sy = 0
        while let j = stack.popLast() {
            let jx = j % W, jy = j / W
            area += 1; sx += jx; sy += jy
            for k in [j - 1, j + 1, j - W, j + W] {
                let kx = k % W, ky = k / W
                guard k >= 0, k < W * H, kx >= x0, kx <= x1, ky >= y0, ky <= y1, mask[k] == 0 else { continue }
                mask[k] = 1
                if Int(cur[k]) >= threshold { stack.append(k) }
            }
        }
        let r = sqrt(Double(area) / .pi)
        guard r >= 3, r <= 45 else {
            onMessage?("That doesn't look like the ball. Tap right on it.")
            return
        }

        let old = setup
        let cx = Double(sx) / Double(area), cy = Double(sy) / Double(area)
        setup = TeeSetup(u: cx / Double(W), v: cy / Double(H), ur: r / Double(W), ballLuma: 0, ringLuma: 0)
        applyTeeGeometry()
        let ball = mean(cur, innerIdx), around = mean(cur, ringIdx)
        guard ball - around > 25 else {
            setup = old
            applyTeeGeometry()
            onMessage?("The ball doesn't stand out enough. Add a dark backdrop behind the tee or more light.")
            return
        }
        setup?.ballLuma = ball
        setup?.ringLuma = around
        if let s = setup, let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: setupKey)
        }
        lastTrail = []
        resetToWaiting()
        onMessage?("Tee set. Ball is \(Int((2 * r).rounded())) px wide.")
    }

    private func applyTeeGeometry() {
        innerIdx = []; ringIdx = []
        guard let s = setup else { return }
        teeX = s.u * Double(W); teeY = s.v * Double(H); teeR = s.ur * Double(W)
        let reach = Int(ceil(teeR * 2.4))
        let cx = Int(teeX.rounded()), cy = Int(teeY.rounded())
        guard reach > 0 else { return }
        for dy in -reach...reach {
            for dx in -reach...reach {
                let x = cx + dx, y = cy + dy
                guard x >= 0, x < W, y >= 0, y < H else { continue }
                let d = hypot(Double(dx), Double(dy))
                if d <= 0.7 * teeR { innerIdx.append(y * W + x) }
                else if d >= 1.6 * teeR && d <= 2.4 * teeR { ringIdx.append(y * W + x) }
            }
        }
    }

    // MARK: Helpers

    private func mean(_ cur: UnsafeMutablePointer<UInt8>, _ idx: [Int]) -> Double {
        guard !idx.isEmpty else { return 0 }
        var s = 0
        for i in idx { s += Int(cur[i]) }
        return Double(s) / Double(idx.count)
    }

    private func meanAbsDiff(_ cur: UnsafeMutablePointer<UInt8>, _ idx: [Int]) -> Double {
        guard !idx.isEmpty else { return 0 }
        var s = 0
        for i in idx { s += abs(Int(cur[i]) - Int(reference[i])) }
        return Double(s) / Double(idx.count)
    }

    private func copyReference(_ cur: UnsafeMutablePointer<UInt8>) {
        let n = W * H
        reference.withUnsafeMutableBufferPointer { dst in
            dst.baseAddress!.update(from: cur, count: n)
        }
    }

    private func publishOverlay() {
        var o = LiveOverlay()
        o.state = state
        if setup != nil {
            o.teeCenter = CGPoint(x: teeX / Double(W), y: teeY / Double(H))
            o.teeRadiusU = CGFloat(teeR / Double(W))
        }
        o.trail = state == .tracking
            ? points.map { CGPoint(x: $0.x / Double(W), y: $0.y / Double(H)) }
            : lastTrail
        onOverlay?(o)
    }
}
