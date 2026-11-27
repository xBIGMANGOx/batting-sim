import Foundation

/// Turns ball sightings into exit speed, launch angle, direction and carry.
///
/// One camera can still measure in 3D because the ball's real size is known:
/// distance from the camera = focal length × real radius ÷ radius in pixels.
enum HitMath {

    static func solve(points: [TrackPoint], focal f: Double, cx: Double, cy: Double,
                      ballRadius R: Double) -> HitResult? {
        let pts = Array(points.prefix(20))      // first few feet of flight
        guard pts.count >= 4 else { return nil }
        let t0 = pts[0].t
        let ts = pts.map { $0.t - t0 }

        // Depth from apparent size, smoothed with a straight-line fit (radius is noisy).
        let zs = pts.map { f * R / max($0.r, 1) }
        guard let zFit = lineFit(ts, zs) else { return nil }

        var xs: [Double] = [], ys: [Double] = []
        for (i, p) in pts.enumerated() {
            let z = zFit.a + zFit.b * ts[i]
            xs.append((p.x - cx) * z / f)
            ys.append((p.y - cy) * z / f)
        }
        guard let xFit = lineFit(ts, xs), let yFit = lineFit(ts, ys) else { return nil }

        // Inches per second. Image y points down; z grows away from the camera.
        let vx = xFit.b, vy = yFit.b, vz = zFit.b
        let speed = sqrt(vx * vx + vy * vy + vz * vz)
        let mph = speed * 0.0568182
        let launch = atan2(-vy, hypot(vx, vz)) * 180 / .pi
        // Camera sits across the plate from the hitter, so a ball coming toward it
        // is going the opposite way, for righties and lefties alike.
        let spray = atan2(-vz, abs(vx)) * 180 / .pi
        // Ball moving right on screen means the camera is on the first-base side: a righty.
        let righty = vx > 0

        return HitResult(speedMPH: mph,
                         launchDeg: launch,
                         sprayDeg: spray,
                         rightHanded: righty,
                         carryFt: carryFeet(mph: mph, launchDeg: launch),
                         points: points,
                         replay: nil)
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

    /// Distance to where the ball lands, with air drag on a baseball. Starts from tee height.
    static func carryFeet(mph: Double, launchDeg: Double, startHeightFt: Double = 2.0) -> Double {
        let mass = 0.145, radius = 0.0368, cd = 0.35, rho = 1.2
        let k = 0.5 * rho * cd * Double.pi * radius * radius / mass
        let v0 = mph * 0.44704
        let a = launchDeg * .pi / 180
        var vx = v0 * cos(a), vy = v0 * sin(a)
        var x = 0.0, y = startHeightFt * 0.3048
        let dt = 0.002
        for _ in 0..<20000 {
            let s = hypot(vx, vy)
            vx -= k * s * vx * dt
            vy -= (9.81 + k * s * vy) * dt
            x += vx * dt
            y += vy * dt
            if y <= 0 { break }
        }
        return max(0, x / 0.3048)
    }
}
