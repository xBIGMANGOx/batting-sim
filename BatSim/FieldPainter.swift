import UIKit

/// Paints the playing surface (mowed grass, infield dirt, lines, warning track) as one image.
enum FieldPainter {

    /// - span: size of the square image in feet.
    /// - behindHome: feet of ground shown behind home plate.
    static func paint(division: Division, span: Double, behindHome: Double) -> UIImage {
        let N: CGFloat = 2048
        let k = N / CGFloat(span)                        // pixels per foot
        let farF = span - behindHome
        func P(_ x: Double, _ f: Double) -> CGPoint {    // field feet → image point
            CGPoint(x: CGFloat(x + span / 2) * k, y: CGFloat(farF - f) * k)
        }
        func polar(_ angleDeg: Double, _ d: Double) -> CGPoint {
            let a = angleDeg * .pi / 180
            return P(d * sin(a), d * cos(a))
        }

        let B = division.basePathFt
        let s = B / 90                                   // scale from a big-league diamond
        let r2 = B / 2.0.squareRoot()
        let moundF = division == .full ? 60.5 : (division.basePathFt >= 60 ? (division == .u9 || division == .u10 ? 46 : 40) : 0.6 * B)

        let grassA = UIColor(red: 0.20, green: 0.52, blue: 0.20, alpha: 1)
        let grassB = UIColor(red: 0.24, green: 0.60, blue: 0.24, alpha: 1)
        let dirt = UIColor(red: 0.66, green: 0.45, blue: 0.28, alpha: 1)
        let track = UIColor(red: 0.55, green: 0.38, blue: 0.24, alpha: 1)
        let outside = UIColor(red: 0.18, green: 0.40, blue: 0.17, alpha: 1)

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: N, height: N), format: .oneX)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            outside.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: N, height: N))

            // Playing area: fair territory to the fence plus foul ground around home.
            let area = UIBezierPath()
            area.move(to: polar(-45, division.fenceDistance(atAngle: -45)))
            var a = -45.0
            while a <= 45 { area.addLine(to: polar(a, division.fenceDistance(atAngle: a))); a += 1 }
            let rf = division.fenceDistance(atAngle: 45)
            area.addLine(to: polar(52, rf * 0.9))
            area.addLine(to: P(45, -35))
            area.addLine(to: P(0, -45))
            area.addLine(to: P(-45, -35))
            area.addLine(to: polar(-52, division.fenceDistance(atAngle: -45) * 0.9))
            area.close()

            // Mowed stripes inside the playing area.
            cg.saveGState()
            area.addClip()
            grassA.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: N, height: N))
            grassB.setFill()
            let band = 12 * k
            var y: CGFloat = 0
            var i = 0
            while y < N {
                if i % 2 == 0 { cg.fill(CGRect(x: 0, y: y, width: N, height: band)) }
                y += band; i += 1
            }
            UIColor(white: 1, alpha: 0.05).setFill()
            var x: CGFloat = 0
            i = 0
            while x < N {
                if i % 2 == 0 { cg.fill(CGRect(x: x, y: 0, width: band, height: N)) }
                x += band; i += 1
            }
            cg.restoreGState()

            // Warning track along the wall.
            let trackPath = UIBezierPath()
            a = -45
            trackPath.move(to: polar(a, division.fenceDistance(atAngle: a) - 4 * max(s, 0.6)))
            while a <= 45 { trackPath.addLine(to: polar(a, division.fenceDistance(atAngle: a) - 4 * max(s, 0.6))); a += 1 }
            track.setStroke()
            trackPath.lineWidth = CGFloat(9 * max(s, 0.6)) * k
            trackPath.stroke()

            // Infield dirt arc around the mound, cut to fair-ish territory.
            cg.saveGState()
            let wedge = UIBezierPath()
            wedge.move(to: P(0, -2))
            wedge.addLine(to: polar(-47, B * 2.2))
            wedge.addLine(to: polar(47, B * 2.2))
            wedge.close()
            wedge.addClip()
            dirt.setFill()
            let arcR = 95 * s
            let mc = P(0, moundF)
            cg.fillEllipse(in: CGRect(x: mc.x - CGFloat(arcR) * k, y: mc.y - CGFloat(arcR) * k,
                                      width: CGFloat(2 * arcR) * k, height: CGFloat(2 * arcR) * k))
            cg.restoreGState()

            // Grass diamond inside the bases.
            let inset = 3.0 * s
            let g = UIBezierPath()
            g.move(to: P(0, inset * 1.6))
            g.addLine(to: P(r2 - inset * 1.4, r2))
            g.addLine(to: P(0, 2 * r2 - inset * 1.6))
            g.addLine(to: P(-(r2 - inset * 1.4), r2))
            g.close()
            grassB.setFill()
            g.fill()

            // Dirt circles: home, bases, mound.
            dirt.setFill()
            func circle(_ c: CGPoint, _ rFt: Double) {
                let r = CGFloat(rFt) * k
                cg.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            }
            circle(P(0, 0), 13 * max(s, 0.7))
            circle(P(r2, r2), 8 * max(s, 0.7))
            circle(P(0, 2 * r2), 8 * max(s, 0.7))
            circle(P(-r2, r2), 8 * max(s, 0.7))
            circle(P(0, moundF), 9 * max(s, 0.6))

            // Foul lines.
            UIColor.white.setStroke()
            let lw = max(2, 0.33 * k)
            for side in [-45.0, 45.0] {
                let l = UIBezierPath()
                l.move(to: P(0, 0))
                l.addLine(to: polar(side, division.fenceDistance(atAngle: side)))
                l.lineWidth = lw
                l.stroke()
            }
            // Batter's boxes.
            for sx in [-1.0, 1.0] {
                let bx = UIBezierPath(rect: CGRect(x: P(sx * 2.4 - (sx < 0 ? 4 : 0), 3).x,
                                                   y: P(0, 3).y,
                                                   width: 4 * k, height: 6 * k))
                bx.lineWidth = lw
                bx.stroke()
            }
            // Home plate.
            UIColor.white.setFill()
            let hp = UIBezierPath()
            hp.move(to: P(-0.71, 0.71)); hp.addLine(to: P(0.71, 0.71))
            hp.addLine(to: P(0.71, 0)); hp.addLine(to: P(0, -0.71)); hp.addLine(to: P(-0.71, 0))
            hp.close()
            hp.fill()
            // Pitching rubber.
            if moundF > 0 {
                cg.fill(CGRect(x: P(-1, moundF).x, y: P(0, moundF + 0.25).y, width: 2 * k, height: 0.5 * k))
            }
        }
    }

    /// Bleacher fronts covered in tiny fans.
    static func crowdTexture() -> UIImage {
        let size = CGSize(width: 256, height: 64)
        return UIGraphicsImageRenderer(size: size, format: .oneX).image { ctx in
            UIColor(white: 0.35, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            var g = SeededRandom(seed: 99)
            let shirts: [UIColor] = [.systemRed, .systemBlue, .white, .systemOrange, .systemGreen, .systemYellow, .black, .systemTeal]
            var y: CGFloat = 4
            while y < size.height {
                var x: CGFloat = 2
                while x < size.width {
                    if g.next() < 0.8 {
                        shirts[Int(g.next() * Double(shirts.count)) % shirts.count].setFill()
                        ctx.fill(CGRect(x: x, y: y + 4, width: 5, height: 6))
                        UIColor(red: 0.9, green: 0.75, blue: 0.6, alpha: 1).setFill()
                        ctx.cgContext.fillEllipse(in: CGRect(x: x + 0.5, y: y, width: 4, height: 4))
                    }
                    x += 7
                }
                y += 13
            }
        }
    }
}

extension UIGraphicsImageRendererFormat {
    /// Textures are sized in real pixels, not screen points.
    static var oneX: UIGraphicsImageRendererFormat {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        return f
    }
}
