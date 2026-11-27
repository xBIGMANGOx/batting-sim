import Foundation
import CoreVideo
import CoreGraphics

// MARK: - Data types

/// One sighting of the ball, in the tracker's downscaled image (pixels, y down).
struct TrackPoint {
    let x: Double
    let y: Double
    let r: Double      // apparent radius in pixels
    let t: Double      // seconds (host clock)
}

/// The tee position and how the ball looks on it, saved between sessions.
struct TeeSetup: Codable {
    var u: Double              // center x, 0-1 of image width
    var v: Double              // center y, 0-1 of image height
    var ur: Double             // ball radius as a fraction of image width (measured at full resolution)
    var ballLuma: Double       // brightness of the ball
    var ringLuma: Double       // brightness of what's around it
    var ballCb: Double = 128   // ball color (YCbCr chroma)
    var ballCr: Double = 128
    var distanceInches: Double? // camera-to-ball distance from LiDAR, if measured
    var contrast: Double { ballLuma - ringLuma }
}

/// What the tracker hands over after a real hit.
struct TrackedHit {
    var points: [TrackPoint]
    var contactTime: Double
    var focalPx: Double             // from the camera format's field of view
    var teeRadiusPx: Double         // ball radius on the tee, measured at full resolution
    var teeDistanceInches: Double?  // from LiDAR, if measured
    var imageWidth: Int
    var imageHeight: Int
    var frames: [Data]          // grayscale clip frames, imageWidth × imageHeight
    var frameTimes: [Double]
}

/// What the screen overlay draws, in 0-1 image coordinates.
struct LiveOverlay {
    var teeCenter: CGPoint?
    var teeRadiusU: CGFloat = 0
    var trail: [CGPoint] = []
    var state: BallTracker.State = .needsSetup
}

// MARK: - Tracker

/// Runs on the camera's video queue, once per frame.
///
/// 1. Waits for a ball on the tee, then turns READY.
/// 2. Notices the ball leaving the tee (contact).
/// 3. For ~0.3 s collects every ball-like blob (round, ball-sized, ball-colored).
/// 4. Picks the set of blobs that forms one straight, steady path starting at the tee:
///    a real ball always does; bat pieces and body parts don't.
/// 5. Optionally requires the crack of the bat (from the microphone) near contact.
final class BallTracker {

    enum State: String {
        case needsSetup = "Set the tee"
        case waiting = "Waiting for a ball"
        case ready = "READY"
        case tracking = "Tracking…"
    }

    // Callbacks (called on the video queue; the owner hops to main).
    var onState: ((State) -> Void)?
    var onHit: ((TrackedHit) -> Void)?
    var onMessage: ((String) -> Void)?
    var onOverlay: ((LiveOverlay) -> Void)?
    var onTeeSet: ((TeeSetup) -> Void)?

    // Settings (set on the video queue).
    var requireSound = false
    private var crackTimes: [Double] = []

    // Downscaled grayscale image.
    let W = 640
    private(set) var H = 360
    private var srcW = 0, srcH = 0
    private var xIdx: [Int] = []
    private var yIdx: [Int] = []

    // Ring buffer of recent frames (1.5 s at 240 fps).
    private let ringCount = 360
    private var ring: UnsafeMutablePointer<UInt8>?
    private var ringTimes: [Double] = []
    private var head = 0
    private var written = 0

    // Work buffers.
    private var reference: [UInt8] = []
    private var mask: [UInt8] = []
    private var queue: [Int32] = []

    // Current frame's chroma plane (valid only inside process()).
    private var chromaBase: UnsafeMutablePointer<UInt8>?
    private var chromaRowBytes = 0
    private var chromaW = 0, chromaH = 0

    // Tee.
    private(set) var setup: TeeSetup?
    private var teeX = 0.0, teeY = 0.0, teeR = 0.0
    private var innerIdx: [Int] = []
    private var ringIdx: [Int] = []
    private var pendingTap: CGPoint?

    // Camera geometry.
    private var fovDeg = 70.0
    private var focalFromFOV = 500.0

    // State machine.
    private(set) var state: State = .needsSetup {
        didSet { if state != oldValue { onState?(state) } }
    }
    private var presentStreak = 0
    private var goneStreak = 0
    private var sinceRefresh = 0
    private var contactTime = 0.0
    private var contactSlot = 0
    private var trackStart = 0.0
    private var framesWithCandidates = 0
    private var emptyStreak = 0
    private var candidateFrames: [(t: Double, c: [TrackPoint])] = []
    private var lastTrail: [CGPoint] = []
    private var overlayTick = 0

    static let ballRadiusInches = 1.45     // regulation baseball, 9 in around
    private let setupKey = "batsim.teeSetup.v2"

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
        focalFromFOV = (Double(W) / 2) / tan(fovDeg * .pi / 360)
    }

    var fieldOfView: Double { fovDeg }

    /// Next frame, use the ball under this point (0-1 image coordinates) as the tee.
    func requestTeeSetup(at point: CGPoint) { pendingTap = point }

    /// Camera-to-tee distance from LiDAR (inches). Makes speed and direction more exact.
    func setTeeDistance(_ inches: Double) {
        guard setup != nil else { return }
        setup?.distanceInches = inches
        saveSetup()
    }

    /// Microphone heard a bat crack at this host time.
    func addCrack(at time: Double) {
        crackTimes.append(time)
        if crackTimes.count > 20 { crackTimes.removeFirst(crackTimes.count - 20) }
    }

    /// Focal length in downscaled pixels, from the camera format's field of view.
    var focalPx: Double { focalFromFOV }

    // MARK: Per-frame

    func process(_ buffer: CVPixelBuffer, time: Double) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer {
            chromaBase = nil
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return }
        let w = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let h = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        if CVPixelBufferGetPlaneCount(buffer) > 1, let cb = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) {
            chromaBase = cb.assumingMemoryBound(to: UInt8.self)
            chromaRowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
            chromaW = CVPixelBufferGetWidthOfPlane(buffer, 1)
            chromaH = CVPixelBufferGetHeightOfPlane(buffer, 1)
        }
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
            setUpTee(at: tap, frame: cur, luma: src, rowBytes: rowBytes)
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
        focalFromFOV = (Double(W) / 2) / tan(fovDeg * .pi / 360)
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
            let c = mean(cur, innerIdx) - mean(cur, ringIdx)
            presentStreak = c > 0.5 * s.contrast ? presentStreak + 1 : 0
            if presentStreak >= 48 {                    // ball sits still for 0.2 s
                copyReference(cur)
                sinceRefresh = 0; goneStreak = 0
                state = .ready
            }

        case .ready:
            let diff = meanAbsDiff(cur, innerIdx)
            if diff > 0.45 * s.contrast {
                goneStreak += 1
            } else {
                goneStreak = 0
                sinceRefresh += 1
                if sinceRefresh >= 24 && diff < 0.15 * s.contrast {
                    copyReference(cur)                  // keep up with the hitter moving
                    sinceRefresh = 0
                }
            }
            if goneStreak >= 2 {
                let prev = (head - 2 + ringCount) % ringCount
                contactTime = ringTimes[prev]
                contactSlot = prev
                trackStart = time
                candidateFrames.removeAll()
                framesWithCandidates = 0; emptyStreak = 0
                state = .tracking
                collectCandidates(cur, time: time)
            }

        case .tracking:
            collectCandidates(cur, time: time)
        }
    }

    private func resetToWaiting() {
        presentStreak = 0; goneStreak = 0
        state = setup == nil ? .needsSetup : .waiting
    }

    // MARK: Candidates

    private func collectCandidates(_ cur: UnsafeMutablePointer<UInt8>, time: Double) {
        let c = findCandidates(cur)
        candidateFrames.append((time, c))
        if c.isEmpty { emptyStreak += 1 } else { framesWithCandidates += 1; emptyStreak = 0 }

        let elapsed = time - trackStart
        let done = elapsed > 0.35
            || (framesWithCandidates >= 6 && emptyStreak >= 12)
            || (framesWithCandidates == 0 && elapsed > 0.12)
        if done { finishTracking() }
    }

    /// Every blob in the frame that could be the ball.
    private func findCandidates(_ cur: UnsafeMutablePointer<UInt8>) -> [TrackPoint] {
        guard let s = setup else { return [] }
        let threshold = Int(s.ringLuma + 0.5 * (s.ballLuma - s.ringLuma))
        let expectedArea = Double.pi * teeR * teeR
        let w = W, h = H
        let sx = Double(srcW) / Double(W), sy = Double(srcH) / Double(H)
        var found: [TrackPoint] = []

        reference.withUnsafeBufferPointer { ref in
            mask.withUnsafeMutableBufferPointer { m in
                queue.withUnsafeMutableBufferPointer { q in
                    for i in 0..<(w * h) { m[i] = 0 }

                    func isBall(_ i: Int) -> Bool {
                        let v = Int(cur[i])
                        return v >= threshold && abs(v - Int(ref[i])) >= 25
                    }

                    var y = 0
                    while y < h {
                        var x = 0
                        while x < w {
                            let i = y * w + x
                            if m[i] != 0 || !isBall(i) { m[i] = 1; x += 1; continue }

                            var qh = 0, qt = 0
                            q[qt] = Int32(i); qt += 1; m[i] = 2
                            var area = 0, ssx = 0, ssy = 0
                            var mnx = x, mxx = x, mny = y, mxy = y
                            while qh < qt {
                                let j = Int(q[qh]); qh += 1
                                let jx = j % w, jy = j / w
                                area += 1; ssx += jx; ssy += jy
                                if jx < mnx { mnx = jx }; if jx > mxx { mxx = jx }
                                if jy < mny { mny = jy }; if jy > mxy { mxy = jy }
                                if jx > 0 { let k = j - 1; if m[k] == 0 { if isBall(k) { m[k] = 2; q[qt] = Int32(k); qt += 1 } else { m[k] = 1 } } }
                                if jx < w - 1 { let k = j + 1; if m[k] == 0 { if isBall(k) { m[k] = 2; q[qt] = Int32(k); qt += 1 } else { m[k] = 1 } } }
                                if jy > 0 { let k = j - w; if m[k] == 0 { if isBall(k) { m[k] = 2; q[qt] = Int32(k); qt += 1 } else { m[k] = 1 } } }
                                if jy < h - 1 { let k = j + w; if m[k] == 0 { if isBall(k) { m[k] = 2; q[qt] = Int32(k); qt += 1 } else { m[k] = 1 } } }
                                if qt > 4000 { break }      // way too big to be a ball
                            }
                            x += 1

                            // Ball-sized, roundish, solid.
                            let a = Double(area)
                            if a < 0.35 * expectedArea || a > 3.2 * expectedArea + 12 { continue }
                            let bw = Double(mxx - mnx + 1), bh = Double(mxy - mny + 1)
                            if max(bw, bh) / min(bw, bh) > 2.6 { continue }
                            if a / (bw * bh) < 0.5 { continue }
                            let cx = Double(ssx) / a, cy = Double(ssy) / a

                            // Ball-colored (rejects colored bats, gloves, shirts).
                            if let ch = chroma(atSrcX: cx * sx, srcY: cy * sy) {
                                if hypot(ch.0 - s.ballCb, ch.1 - s.ballCr) > 26 { continue }
                            }
                            found.append(TrackPoint(x: cx, y: cy, r: min(bw, bh) / 2, t: 0))
                        }
                        y += 1
                    }
                }
            }
        }
        // Too many blobs = big lighting change or the hitter walking through; ignore this frame.
        if found.count > 25 { return [] }
        return found
    }

    private func chroma(atSrcX x: Double, srcY y: Double) -> (Double, Double)? {
        guard let cb = chromaBase, chromaW > 2, chromaH > 2 else { return nil }
        let cx = min(chromaW - 2, max(1, Int(x / 2))), cy = min(chromaH - 2, max(1, Int(y / 2)))
        var sCb = 0, sCr = 0
        for dy in -1...1 {
            for dx in -1...1 {
                let p = cb + (cy + dy) * chromaRowBytes + (cx + dx) * 2
                sCb += Int(p[0]); sCr += Int(p[1])
            }
        }
        return (Double(sCb) / 9, Double(sCr) / 9)
    }

    // MARK: Path fitting

    private func finishTracking() {
        let frames = candidateFrames
        candidateFrames.removeAll()
        resetToWaiting()

        guard let path = bestPath(frames) else {
            lastTrail = []
            if framesWithCandidates >= 3 { onMessage?("Ball left the tee, but no clean flight was found") }
            return
        }
        lastTrail = path.map { CGPoint(x: $0.x / Double(W), y: $0.y / Double(H)) }

        if requireSound {
            let heard = crackTimes.contains { abs($0 - contactTime) < 0.15 }
            if !heard {
                onMessage?("Ignored: no bat sound (turn off in Settings if this is wrong)")
                return
            }
        }

        // Clip: 0.7 s before contact through the end of tracking.
        let pre = 168
        let start = (contactSlot - pre + ringCount) % ringCount
        let clip = makeClip(from: start, to: head)
        onHit?(TrackedHit(points: path, contactTime: contactTime, focalPx: focalPx,
                          teeRadiusPx: teeR, teeDistanceInches: setup?.distanceInches,
                          imageWidth: W, imageHeight: H,
                          frames: clip.frames, frameTimes: clip.times))
    }

    /// Finds the straight, steady-speed path through the candidates that starts at the tee.
    private func bestPath(_ frames: [(t: Double, c: [TrackPoint])]) -> [TrackPoint]? {
        var pts: [(f: Int, p: TrackPoint)] = []
        for (fi, fr) in frames.enumerated() {
            for c in fr.c { pts.append((fi, TrackPoint(x: c.x, y: c.y, r: c.r, t: fr.t))) }
        }
        guard pts.count >= 4 else { return nil }

        let tol = 3.0 + 0.6 * teeR
        var bestScore = 0
        var bestErr = Double.infinity
        var bestModel: (x0: Double, y0: Double, vx: Double, vy: Double, t0: Double)?

        // Try lines through pairs of candidates from different early frames.
        for a in 0..<pts.count {
            let pa = pts[a]
            if pa.f > 14 { continue }
            for b in 0..<pts.count {
                let pb = pts[b]
                if pb.f <= pa.f || pb.f > pa.f + 14 { continue }
                let dt = pb.p.t - pa.p.t
                guard dt > 0 else { continue }
                let vx = (pb.p.x - pa.p.x) / dt, vy = (pb.p.y - pa.p.y) / dt
                let speedPx = hypot(vx, vy)
                if speedPx < 60 { continue }                 // basically not moving
                // Must start at the tee around contact.
                let ex = pa.p.x + vx * (contactTime - pa.p.t)
                let ey = pa.p.y + vy * (contactTime - pa.p.t)
                if hypot(ex - teeX, ey - teeY) > 3 * teeR + speedPx * 0.02 { continue }

                var score = 0, err = 0.0
                for fr in frames {
                    let px = pa.p.x + vx * (fr.t - pa.p.t), py = pa.p.y + vy * (fr.t - pa.p.t)
                    var dBest = Double.infinity
                    for c in fr.c { dBest = min(dBest, hypot(c.x - px, c.y - py)) }
                    if dBest <= tol { score += 1; err += dBest }
                }
                if score > bestScore || (score == bestScore && err < bestErr) {
                    bestScore = score; bestErr = err
                    bestModel = (pa.p.x, pa.p.y, vx, vy, pa.p.t)
                }
            }
        }
        guard var m = bestModel, bestScore >= 4 else { return nil }

        // Gather inliers, refit, gather again.
        func inliers(_ m: (x0: Double, y0: Double, vx: Double, vy: Double, t0: Double)) -> [TrackPoint] {
            var out: [TrackPoint] = []
            for fr in frames {
                let px = m.x0 + m.vx * (fr.t - m.t0), py = m.y0 + m.vy * (fr.t - m.t0)
                var best: TrackPoint?
                var dBest = tol
                for c in fr.c {
                    let d = hypot(c.x - px, c.y - py)
                    if d <= dBest { dBest = d; best = TrackPoint(x: c.x, y: c.y, r: c.r, t: fr.t) }
                }
                if let b = best { out.append(b) }
            }
            return out
        }
        var path = inliers(m)
        if path.count >= 3,
           let fx = HitMath.lineFit(path.map { $0.t - m.t0 }, path.map { $0.x }),
           let fy = HitMath.lineFit(path.map { $0.t - m.t0 }, path.map { $0.y }) {
            m = (fx.a, fy.a, fx.b, fy.b, m.t0)
            path = inliers(m)
        }
        return path.count >= 4 ? path : nil
    }

    private func makeClip(from start: Int, to end: Int) -> (frames: [Data], times: [Double]) {
        guard let ring else { return ([], []) }
        let count = min(written, (end - start + ringCount) % ringCount + 1)
        guard count > 1 else { return ([], []) }
        let first = (end - count + 1 + ringCount) % ringCount
        var frames: [Data] = []
        var times: [Double] = []
        frames.reserveCapacity(count)
        for k in 0..<count {
            let slot = (first + k) % ringCount
            frames.append(Data(bytes: ring + slot * W * H, count: W * H))
            times.append(ringTimes[slot])
        }
        return (frames, times)
    }

    // MARK: Tee setup

    private func setUpTee(at tap: CGPoint, frame cur: UnsafeMutablePointer<UInt8>,
                          luma: UnsafeMutablePointer<UInt8>, rowBytes: Int) {
        let px = Int(tap.x * Double(W)), py = Int(tap.y * Double(H))
        let x0 = max(0, px - 40), x1 = min(W - 1, px + 40)
        let y0 = max(0, py - 40), y1 = min(H - 1, py + 40)
        guard x0 < x1, y0 < y1 else { return }

        // Brightest spot near the tap, against the area's average.
        var sum = 0, n = 0, maxV = 0, maxX = 0, maxY = 0
        for y in y0...y1 {
            for x in x0...x1 {
                let v = Int(cur[y * W + x])
                sum += v; n += 1
                if hypot(Double(x - px), Double(y - py)) <= 25 && v > maxV { maxV = v; maxX = x; maxY = y }
            }
        }
        let avg = sum / max(n, 1)
        guard maxV - avg > 30 else {
            onMessage?("Couldn't find the ball. Tap right on it, with something dark behind it.")
            return
        }
        let threshold = (maxV + avg) / 2

        // Measure the ball at full resolution for an exact size.
        let scale = Double(srcW) / Double(W)
        let sxc = Int(Double(maxX) * scale), syc = Int(Double(maxY) * scale)
        let reach = Int(60 * scale)
        let bx0 = max(0, sxc - reach), bx1 = min(srcW - 1, sxc + reach)
        let by0 = max(0, syc - reach), by1 = min(srcH - 1, syc + reach)
        let bw = bx1 - bx0 + 1
        var seen = [Bool](repeating: false, count: bw * (by1 - by0 + 1))
        var stack = [(sxc, syc)]
        seen[(syc - by0) * bw + (sxc - bx0)] = true
        var area = 0, sumX = 0, sumY = 0
        while let pt = stack.popLast() {
            let x = pt.0, y = pt.1
            area += 1; sumX += x; sumY += y
            if area > 200_000 { break }
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                guard nx >= bx0, nx <= bx1, ny >= by0, ny <= by1 else { continue }
                let k = (ny - by0) * bw + (nx - bx0)
                if seen[k] { continue }
                seen[k] = true
                if Int(luma[ny * rowBytes + nx]) >= threshold { stack.append((nx, ny)) }
            }
        }
        let rSrc = sqrt(Double(area) / .pi)
        let r = rSrc / scale
        guard r >= 3, r <= 45 else {
            onMessage?("That doesn't look like the ball. Tap right on it.")
            return
        }
        let cxSrc = Double(sumX) / Double(area), cySrc = Double(sumY) / Double(area)

        let old = setup
        setup = TeeSetup(u: cxSrc / Double(srcW), v: cySrc / Double(srcH), ur: r / Double(W),
                         ballLuma: 0, ringLuma: 0)
        applyTeeGeometry()
        let ball = mean(cur, innerIdx), around = mean(cur, ringIdx)
        guard ball - around > 25 else {
            setup = old
            applyTeeGeometry()
            onMessage?("The ball doesn't stand out enough. Put something dark behind the tee or add light.")
            return
        }
        setup?.ballLuma = ball
        setup?.ringLuma = around
        if let ch = chroma(atSrcX: cxSrc, srcY: cySrc) {
            setup?.ballCb = ch.0
            setup?.ballCr = ch.1
        }
        saveSetup()
        lastTrail = []
        resetToWaiting()
        if let s = setup { onTeeSet?(s) }
        onMessage?("Tee set. Ball is \(Int((2 * rSrc).rounded())) px wide.")
    }

    private func saveSetup() {
        if let s = setup, let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: setupKey)
        }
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
        o.trail = lastTrail
        onOverlay?(o)
    }
}
