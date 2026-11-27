import Foundation
import Vision
import CoreGraphics

typealias Joints = [VNHumanBodyPoseObservation.JointName: CGPoint]

struct SwingMetric: Identifiable {
    let id = UUID()
    let name: String
    let value: String
    let note: String
    let good: Bool?
}

struct SwingReport {
    var poses: [Int: Joints] = [:]       // frame index → joints in clip pixels (y down)
    var metrics: [SwingMetric] = []
    var contactIndex = 0
}

/// Body-pose swing analysis on a saved clip. The camera faces the hitter from across the
/// plate (a front-on view), so turning shows up as hips and shoulders getting narrower.
/// These are estimates from one camera, meant as coaching hints.
enum SwingAnalyzer {

    static func contactIndex(frameTimes: [Double], contactTime: Double, frameCount: Int) -> Int {
        guard !frameTimes.isEmpty else { return frameCount / 2 }
        var best = 0
        var bestD = Double.infinity
        for (i, t) in frameTimes.enumerated() where i < frameCount {
            let d = abs(t - contactTime)
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    static func analyze(clip: ClipFrames, frameTimes: [Double], contactTime: Double, rightHanded: Bool,
                        progress: @escaping (Double) -> Void) async -> SwingReport {
        var report = SwingReport()
        let n = clip.frames.count
        let contact = contactIndex(frameTimes: frameTimes, contactTime: contactTime, frameCount: n)
        report.contactIndex = contact
        let W = Double(clip.width), H = Double(clip.height)

        // Pose on every 2nd frame (120 per second of real time).
        var i = 0
        while i < n {
            if let img = GrayImage.make(clip.frames[i], width: clip.width, height: clip.height) {
                let req = VNDetectHumanBodyPoseRequest()
                let handler = VNImageRequestHandler(cgImage: img, orientation: .up, options: [:])
                if (try? handler.perform([req])) != nil, let results = req.results {
                    let best = results.max { a, b in
                        ((try? a.recognizedPoints(.all).values.filter { $0.confidence > 0.3 }.count) ?? 0) <
                        ((try? b.recognizedPoints(.all).values.filter { $0.confidence > 0.3 }.count) ?? 0)
                    }
                    if let obs = best, let pts = try? obs.recognizedPoints(.all) {
                        var j: Joints = [:]
                        for (name, p) in pts where p.confidence > 0.3 {
                            j[name] = CGPoint(x: p.location.x * W, y: (1 - p.location.y) * H)
                        }
                        if j.count >= 6 { report.poses[i] = j }
                    }
                }
            }
            if i % 10 == 0 { progress(Double(i) / Double(max(n, 1))) }
            i += 2
        }
        progress(1)
        report.metrics = metrics(report.poses, contact: contact, rightHanded: rightHanded, frameTimes: frameTimes)
        return report
    }

    // MARK: - Metrics

    private static func dist(_ a: CGPoint?, _ b: CGPoint?) -> Double? {
        guard let a, let b else { return nil }
        return hypot(Double(a.x - b.x), Double(a.y - b.y))
    }

    private static func median(_ v: [Double]) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        return s[s.count / 2]
    }

    private static func head(_ j: Joints) -> CGPoint? {
        let parts = [j[.nose], j[.leftEye], j[.rightEye], j[.leftEar], j[.rightEar]].compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        let x = parts.map { $0.x }.reduce(0, +) / CGFloat(parts.count)
        let y = parts.map { $0.y }.reduce(0, +) / CGFloat(parts.count)
        return CGPoint(x: x, y: y)
    }

    static func metrics(_ poses: [Int: Joints], contact: Int, rightHanded: Bool, frameTimes: [Double]) -> [SwingMetric] {
        let idx = poses.keys.sorted()
        guard idx.count >= 8 else {
            return [SwingMetric(name: "Not enough of the hitter seen", value: "—",
                                note: "Keep the whole body in frame, with good light.", good: nil)]
        }
        func t(_ i: Int) -> Double { i < frameTimes.count ? frameTimes[i] : Double(i) / 240 }

        let torso = median(idx.compactMap { dist(poses[$0]?[.neck], poses[$0]?[.root]) }) ?? 50
        let before = idx.filter { $0 <= contact }
        let after = idx.filter { $0 > contact }
        guard let startI = before.first, let contactI = before.last ?? idx.first else { return [] }
        let s = poses[startI] ?? [:], c = poses[contactI] ?? [:]

        let leadAnkle: VNHumanBodyPoseObservation.JointName = rightHanded ? .leftAnkle : .rightAnkle
        let backAnkle: VNHumanBodyPoseObservation.JointName = rightHanded ? .rightAnkle : .leftAnkle
        let leadShoulder: VNHumanBodyPoseObservation.JointName = rightHanded ? .leftShoulder : .rightShoulder
        let leadWrist: VNHumanBodyPoseObservation.JointName = rightHanded ? .leftWrist : .rightWrist
        let leadElbow: VNHumanBodyPoseObservation.JointName = rightHanded ? .leftElbow : .rightElbow

        var out: [SwingMetric] = []

        // 1. Stance width.
        if let feet = dist(s[.leftAnkle], s[.rightAnkle]), let sh = dist(s[.leftShoulder], s[.rightShoulder]), sh > 1 {
            let r = feet / sh
            let ok = r >= 1.1 && r <= 2.1
            out.append(SwingMetric(name: "Stance width", value: String(format: "%.1f× shoulders", r),
                                   note: ok ? "Balanced base." : (r < 1.1 ? "Feet are close together; a wider base helps balance." : "Very wide; can make it hard to turn."),
                                   good: ok))
        }

        // 2. Stride.
        if let a0 = s[leadAnkle], let a1 = c[leadAnkle] {
            let stride = hypot(Double(a1.x - a0.x), Double(a1.y - a0.y)) / torso
            let ok = stride >= 0.15 && stride <= 1.2
            out.append(SwingMetric(name: "Stride", value: String(format: "%.1f× torso", stride),
                                   note: stride < 0.15 ? "Little or no stride. A small step toward the pitcher adds power."
                                         : (stride > 1.2 ? "Long stride; may cause lunging." : "Good, controlled step."),
                                   good: ok))
        }

        // 3. Head movement.
        if let h0 = head(s), let h1 = head(c) {
            let move = hypot(Double(h1.x - h0.x), Double(h1.y - h0.y)) / torso
            let ok = move < 0.35
            out.append(SwingMetric(name: "Head movement", value: String(format: "%.2f× torso", move),
                                   note: ok ? "Steady head. Eyes stay on the ball." : "Head moves a lot before contact; try keeping it still.",
                                   good: ok))
        }

        // 4. Hips before shoulders.
        func widthSeries(_ a: VNHumanBodyPoseObservation.JointName, _ b: VNHumanBodyPoseObservation.JointName) -> [(Int, Double)] {
            before.compactMap { i -> (Int, Double)? in
                guard let p = poses[i]?[a], let q = poses[i]?[b] else { return nil }
                return (i, abs(Double(p.x - q.x)))
            }
        }
        func turnStart(_ series: [(Int, Double)]) -> Int? {
            guard series.count >= 4 else { return nil }
            let base = median(series.prefix(max(3, series.count / 4)).map { $0.1 }) ?? 0
            guard base > 1 else { return nil }
            return series.first { $0.0 > series[0].0 && $0.1 < base * 0.85 }?.0
        }
        let hipStart = turnStart(widthSeries(.leftHip, .rightHip))
        let shStart = turnStart(widthSeries(.leftShoulder, .rightShoulder))
        if let hS = hipStart, let sS = shStart {
            let ms = (t(sS) - t(hS)) * 1000
            let ok = ms >= 0
            out.append(SwingMetric(name: "Hips lead shoulders", value: String(format: "%+.0f ms", ms),
                                   note: ok ? "Hips start turning first: good sequence." : "Shoulders turn before the hips; let the hips lead.",
                                   good: ok))
        }

        // 5. Lead-arm extension at contact.
        if let sh = c[leadShoulder], let wr = c[leadWrist] {
            let reach = dist(sh, wr) ?? 0
            let arm = (dist(c[leadShoulder], c[leadElbow]) ?? 0) + (dist(c[leadElbow], c[leadWrist]) ?? 0)
            if arm > 1 {
                let pct = min(100, reach / arm * 100)
                out.append(SwingMetric(name: "Lead arm at contact", value: String(format: "%.0f%% extended", pct),
                                       note: pct > 80 ? "Arms extending through the ball." : "Arms still bent at contact; drive the hands through the ball.",
                                       good: pct > 80))
            }
        }

        // 6. Back foot finish.
        if let last = after.last, let b0 = c[backAnkle], let b1 = poses[last]?[backAnkle] {
            let move = hypot(Double(b1.x - b0.x), Double(b1.y - b0.y)) / torso
            let ok = move > 0.08
            out.append(SwingMetric(name: "Back foot", value: ok ? "Pivoted" : "Stayed planted",
                                   note: ok ? "Back foot turns: hips finished the turn." : "Try turning the back foot (squish the bug).",
                                   good: ok))
        }

        // 7. Swing time (first turn to contact).
        if let first = [hipStart, shStart].compactMap({ $0 }).min() {
            let ms = (t(contactI) - t(first)) * 1000
            out.append(SwingMetric(name: "Turn to contact", value: String(format: "%.0f ms", ms),
                                   note: "Quicker usually means more bat speed.", good: nil))
        }
        return out
    }
}
