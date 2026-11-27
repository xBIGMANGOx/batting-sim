import Foundation
import simd

/// Launch numbers measured off the tee.
struct LaunchData {
    var speedMPH: Double
    var launchDeg: Double
    var sprayDeg: Double        // + = toward the camera = opposite field
    var rightHanded: Bool

    /// Field angle: -45 = left-field line, 0 = straightaway center, +45 = right-field line.
    var fieldAngleDeg: Double { rightHanded ? sprayDeg : -sprayDeg }
}

/// Turns ball sightings into exit speed, launch angle and direction.
///
/// One camera can measure in 3D because the ball's real size is known:
/// distance from the camera = focal length × real radius ÷ radius in pixels.
enum HitMath {

    /// - Speed across the screen is the reliable part: image motion × inches-per-pixel at the tee.
    ///   Inches-per-pixel comes from LiDAR distance ÷ focal length when measured,
    ///   otherwise from the ball's known size on the tee (1.45 in radius ÷ its radius in pixels).
    /// - Motion toward/away from the camera comes from the ball growing or shrinking. That is
    ///   only a pixel or two at kid speeds, so it is smoothed and capped (±40°) so it can't inflate speed.
    static func solve(points: [TrackPoint], focal f: Double, cx: Double, cy: Double,
                      teeRadiusPx rt: Double, teeDistanceInches: Double?,
                      ballRadius R: Double = BallTracker.ballRadiusInches) -> LaunchData? {
        let pts = Array(points.prefix(24))
        guard pts.count >= 4, rt > 0.5, f > 1 else { return nil }
        let t0 = pts[0].t
        let ts = pts.map { $0.t - t0 }

        // Inches per pixel at the tee's distance.
        let z0: Double
        let scale: Double
        if let d = teeDistanceInches, d > 12, d < 600 {
            z0 = d
            scale = d / f
        } else {
            scale = R / rt
            z0 = f * R / rt
        }

        // Across-the-screen velocity (pixels/s → inches/s).
        guard let xFit = lineFit(ts, pts.map { $0.x }), let yFit = lineFit(ts, pts.map { $0.y }) else { return nil }
        let vx = xFit.b * scale
        let vy = yFit.b * scale

        // Toward/away velocity from the change in size between the start and end of the track.
        let k = max(2, pts.count / 3)
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        let rA = median(pts.prefix(k).map { $0.r }), rB = median(pts.suffix(k).map { $0.r })
        let tA = median(Array(ts.prefix(k))), tB = median(Array(ts.suffix(k)))
        var vz = 0.0
        // Under a pixel of change is just noise: treat it as straight away from the plate.
        if rA > 0.5, rB > 0.5, tB - tA > 0.004, abs(rA - rB) >= 1.0 {
            let zA = z0, zB = z0 * rA / rB          // apparent size shrinks as it moves away
            vz = (zB - zA) / (tB - tA)
        }
        let maxVz = tan(40 * Double.pi / 180) * abs(vx)
        vz = min(max(vz, -maxVz), maxVz)

        let speed = sqrt(vx * vx + vy * vy + vz * vz)
        let mph = speed * 0.0568182
        guard mph.isFinite, mph < 130 else { return nil }      // physically impossible: reject

        // The camera sits across the plate from the hitter, so a ball coming toward it
        // is going the opposite way, for righties and lefties alike.
        // A ball moving right on screen means the camera is on the first-base side: a righty.
        return LaunchData(speedMPH: mph,
                          launchDeg: atan2(-vy, hypot(vx, vz)) * 180 / .pi,
                          sprayDeg: atan2(-vz, abs(vx)) * 180 / .pi,
                          rightHanded: vx > 0)
    }

    /// Least-squares line y = a + b·x.
    static func lineFit(_ x: [Double], _ y: [Double]) -> (a: Double, b: Double)? {
        let n = Double(x.count)
        guard x.count >= 2, x.count == y.count else { return nil }
        let mx = x.reduce(0, +) / n, my = y.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0
        for i in 0..<x.count {
            sxy += (x[i] - mx) * (y[i] - my)
            sxx += (x[i] - mx) * (x[i] - mx)
        }
        guard sxx > 0 else { return nil }
        let b = sxy / sxx
        return (my - b * mx, b)
    }
}

/// Ball flight over the field, in feet. Home plate at the origin,
/// +x toward right field, +y up, -z toward center field.
struct FlightResult {
    var samples: [(t: Double, p: SIMD3<Float>)]
    var carryFt: Double          // where it first lands (or hits the wall)
    var totalFt: Double          // where it stops
    var outcome: Outcome
    var landing: SIMD3<Float>
    var hangTime: Double
}

enum FlightPhysics {

    static func simulate(_ l: LaunchData, division: Division, startHeightFt: Double = 2.0) -> FlightResult {
        let angle = l.fieldAngleDeg
        let dir = SIMD2<Double>(sin(angle * .pi / 180), -cos(angle * .pi / 180))   // (x, z) unit
        let fence = division.fenceDistance(atAngle: angle)
        let wall = division.wallHeightFt
        let foul = abs(angle) > 45

        // Air drag on a baseball (no spin).
        let mass = 0.145, radius = 0.0368, cd = 0.35, rho = 1.2
        let k = 0.5 * rho * cd * Double.pi * radius * radius / mass
        let v0 = l.speedMPH * 0.44704
        let a = l.launchDeg * .pi / 180
        var vh = v0 * cos(a), vv = v0 * sin(a)      // m/s
        var h = 0.0, y = startHeightFt * 0.3048
        var t = 0.0
        let dt = 0.01
        var samples: [(t: Double, p: SIMD3<Float>)] = []
        func record() {
            let hf = h / 0.3048
            samples.append((t, SIMD3<Float>(Float(dir.x * hf), Float(y / 0.3048), Float(dir.y * hf))))
        }
        record()

        var outcome: Outcome = .flyBall
        var carry = 0.0
        var landed = false
        var hitWall = false
        var homer = false
        var bounces = 0

        for _ in 0..<3000 {
            let s = hypot(vh, vv)
            vh -= k * s * vh * dt
            vv -= (9.81 + k * s * vv) * dt
            h += vh * dt
            y += vv * dt
            t += dt

            let hf = h / 0.3048, yf = y / 0.3048
            // The outfield wall.
            if !foul && !homer && !hitWall && hf >= fence {
                if yf > wall {
                    homer = true
                } else {
                    hitWall = true
                    if !landed { carry = fence }
                    h = fence * 0.3048 - 0.05
                    vh = -abs(vh) * 0.3
                }
            }
            if y <= 0 {
                y = 0
                if !landed { landed = true; carry = hf }
                bounces += 1
                vv = -vv * 0.35
                vh *= 0.65
                if abs(vv) < 1.2 {
                    // Roll out.
                    vv = 0
                    while abs(vh) > 0.3 && samples.count < 2000 {
                        let dec = 3.5 * dt
                        vh = vh > 0 ? max(0, vh - dec) : min(0, vh + dec)
                        h += vh * dt
                        t += dt
                        if !foul && !homer && h / 0.3048 >= fence { h = fence * 0.3048; vh = 0 }
                        record()
                    }
                    record()
                    break
                }
            }
            record()
            if homer && y <= 0 { break }
        }

        let total = h / 0.3048
        if !landed { carry = total }
        if l.speedMPH < 4 {
            outcome = .dribbler
        } else if foul {
            outcome = .foul
        } else if homer {
            outcome = .homeRun
        } else if hitWall {
            outcome = .offWall
        } else if l.launchDeg < 8 {
            outcome = .groundBall
        } else if l.launchDeg < 25 {
            outcome = .lineDrive
        } else if l.launchDeg < 50 {
            outcome = .flyBall
        } else {
            outcome = .popUp
        }
        let landIdx = samples.firstIndex { $0.t > 0.05 && $0.p.y <= 0.01 } ?? (samples.count - 1)
        return FlightResult(samples: samples, carryFt: carry, totalFt: max(carry, total),
                            outcome: outcome, landing: samples[landIdx].p,
                            hangTime: samples[landIdx].t)
    }
}
