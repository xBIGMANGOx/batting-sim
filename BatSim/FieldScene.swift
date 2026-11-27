import Foundation
import SceneKit
import UIKit

/// The 3D ballpark in the Smoky Mountains, built entirely in code (no image or model files).
/// Units are feet. Home plate is the origin, +x toward right field, +y up, -z toward center field.
final class FieldScene {
    static let shared = FieldScene()

    let scene = SCNScene()
    let cameraNode = SCNNode()
    private let focusNode = SCNNode()
    private let ballNode = SCNNode()
    private let landingNode = SCNNode()
    private let landingText = SCNNode()
    private var parkRoot = SCNNode()
    private var lightsRoot = SCNNode()
    private var targetNode: SCNNode?
    private var scoreboardFace: SCNMaterial?
    private var fireworks: [SCNNode] = []

    private(set) var division: Division = .u6
    private(set) var timeOfDay: TimeOfDay = .day
    private var parkName = "Smoky Mountain Park"
    private var homeCamPos = SCNVector3(0, 14, 38)
    private var homeLook = SCNVector3(0, 2, -90)
    private var playing = false

    private init() {
        let cam = SCNCamera()
        cam.fieldOfView = 58
        cam.zNear = 0.5
        cam.zFar = 20_000
        cameraNode.camera = cam
        scene.rootNode.addChildNode(cameraNode)
        scene.rootNode.addChildNode(focusNode)
        let look = SCNLookAtConstraint(target: focusNode)
        look.isGimbalLockEnabled = true
        cameraNode.constraints = [look]

        // Ball (drawn bigger than life so it can be seen from home plate).
        let ball = SCNSphere(radius: 0.55)
        let m = SCNMaterial()
        m.diffuse.contents = UIColor.white
        m.emission.contents = UIColor(white: 0.55, alpha: 1)
        ball.materials = [m]
        ballNode.geometry = ball
        ballNode.isHidden = true
        let trail = SCNParticleSystem()
        trail.birthRate = 240
        trail.particleLifeSpan = 0.45
        trail.particleSize = 0.35
        trail.particleColor = UIColor(white: 1, alpha: 0.7)
        trail.emitterShape = SCNSphere(radius: 0.2)
        trail.particleVelocity = 0
        trail.blendMode = .additive
        trail.isLightingEnabled = false
        ballNode.addParticleSystem(trail)
        scene.rootNode.addChildNode(ballNode)

        // Landing marker.
        let ring = SCNTorus(ringRadius: 3, pipeRadius: 0.35)
        let rm = SCNMaterial()
        rm.diffuse.contents = UIColor.systemYellow
        rm.emission.contents = UIColor.systemYellow
        ring.materials = [rm]
        landingNode.geometry = ring
        landingNode.isHidden = true
        scene.rootNode.addChildNode(landingNode)
        landingText.constraints = [SCNBillboardConstraint()]
        landingText.isHidden = true
        scene.rootNode.addChildNode(landingText)

        scene.rootNode.addChildNode(parkRoot)
        scene.rootNode.addChildNode(lightsRoot)
        rebuild()
    }

    // MARK: - Settings

    func configure(division: Division, timeOfDay: TimeOfDay, parkName: String) {
        if division == self.division && timeOfDay == self.timeOfDay {
            if parkName != self.parkName {
                self.parkName = parkName
                updateScoreboard(lines: [parkName.uppercased(), "WELCOME", ""])
            }
            return
        }
        self.division = division
        self.timeOfDay = timeOfDay
        self.parkName = parkName
        rebuild()
    }

    private func rebuild() {
        parkRoot.removeFromParentNode()
        lightsRoot.removeFromParentNode()
        parkRoot = SCNNode()
        lightsRoot = SCNNode()
        scene.rootNode.addChildNode(parkRoot)
        scene.rootNode.addChildNode(lightsRoot)

        buildSkyAndFog()
        buildGround()
        buildWall()
        buildBeyondWall()
        buildMountains()
        buildStands()
        buildLightTowers()
        buildScoreboard()
        buildLighting()
        setTarget(nil)

        let cf = division.fenceCenterFt
        homeCamPos = SCNVector3(0, Float(8 + cf * 0.04), Float(22 + cf * 0.09))
        homeLook = SCNVector3(0, 3, Float(-cf * 0.5))
        if !playing { resetCamera(animated: false) }
        updateScoreboard(lines: [parkName.uppercased(), "WELCOME", ""])
    }

    // MARK: - Sky, fog, ground

    private func buildSkyAndFog() {
        let top: UIColor, horizon: UIColor
        switch timeOfDay {
        case .day: top = UIColor(red: 0.20, green: 0.45, blue: 0.85, alpha: 1); horizon = UIColor(red: 0.75, green: 0.86, blue: 0.95, alpha: 1)
        case .sunset: top = UIColor(red: 0.25, green: 0.20, blue: 0.50, alpha: 1); horizon = UIColor(red: 0.98, green: 0.60, blue: 0.35, alpha: 1)
        case .night: top = UIColor(red: 0.02, green: 0.03, blue: 0.10, alpha: 1); horizon = UIColor(red: 0.10, green: 0.12, blue: 0.25, alpha: 1)
        }
        let size = CGSize(width: 1024, height: 512)
        let img = UIGraphicsImageRenderer(size: size, format: .oneX).image { ctx in
            let cg = ctx.cgContext
            let colors = [top.cgColor, horizon.cgColor, horizon.cgColor] as CFArray
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.5, 1])!
            cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            if timeOfDay == .night {
                var g = SeededRandom(seed: 7)
                for _ in 0..<500 {
                    let x = CGFloat(g.next()) * size.width, y = CGFloat(g.next()) * size.height * 0.45
                    let r = CGFloat(0.4 + g.next() * 1.0)
                    UIColor(white: 1, alpha: CGFloat(0.4 + g.next() * 0.6)).setFill()
                    cg.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
                }
            }
            if timeOfDay == .sunset {
                UIColor(red: 1, green: 0.85, blue: 0.5, alpha: 0.9).setFill()
                cg.fillEllipse(in: CGRect(x: size.width * 0.62, y: size.height * 0.44, width: 26, height: 26))
            }
        }
        scene.background.contents = img
        scene.fogColor = horizon
        scene.fogStartDistance = 900
        scene.fogEndDistance = 7000
        scene.fogDensityExponent = 1.2
    }

    private func buildGround() {
        // Far ground under everything.
        let far = SCNPlane(width: 12_000, height: 12_000)
        let fm = SCNMaterial()
        fm.diffuse.contents = UIColor(red: 0.16, green: 0.30, blue: 0.14, alpha: 1)
        fm.lightingModel = .lambert
        far.materials = [fm]
        let farNode = SCNNode(geometry: far)
        farNode.eulerAngles.x = -.pi / 2
        farNode.position = SCNVector3(0, -0.3, -2000)
        parkRoot.addChildNode(farNode)

        // The field itself: one big painted texture.
        let span = division.fenceCenterFt * 1.35 + 60
        let near: Double = 60
        let img = FieldPainter.paint(division: division, span: span, behindHome: near)
        let plane = SCNPlane(width: CGFloat(span), height: CGFloat(span))
        let m = SCNMaterial()
        m.diffuse.contents = img
        m.lightingModel = .lambert
        m.diffuse.mipFilter = .linear
        plane.materials = [m]
        let node = SCNNode(geometry: plane)
        node.eulerAngles.x = -.pi / 2
        node.position = SCNVector3(0, 0, Float(-(span / 2 - near)))
        parkRoot.addChildNode(node)

        // Bases and plate as little raised slabs so they catch the light.
        let b = division.basePathFt
        let r2 = b / sqrt(2)
        for (x, f) in [(r2, r2), (0, 2 * r2), (-r2, r2)] {
            let base = SCNBox(width: 1.25, height: 0.25, length: 1.25, chamferRadius: 0.05)
            base.firstMaterial?.diffuse.contents = UIColor.white
            let n = SCNNode(geometry: base)
            n.position = SCNVector3(Float(x), 0.12, Float(-f))
            n.eulerAngles.y = .pi / 4
            parkRoot.addChildNode(n)
        }
    }

    // MARK: - Wall

    private func fencePoint(_ angleDeg: Double, offset: Double = 0) -> (x: Float, z: Float) {
        let d = division.fenceDistance(atAngle: angleDeg) + offset
        let a = angleDeg * .pi / 180
        return (Float(d * sin(a)), Float(-d * cos(a)))
    }

    private func buildWall() {
        let h = Float(division.wallHeightFt)
        let wall = Mesh.strip(from: -45, to: 45, step: 1) { a, top in
            let p = self.fencePoint(a)
            return SCNVector3(p.x, top ? h : 0, p.z)
        }
        let wm = SCNMaterial()
        wm.diffuse.contents = UIColor(red: 0.05, green: 0.28, blue: 0.16, alpha: 1)
        wm.isDoubleSided = true
        wm.lightingModel = .lambert
        wall.materials = [wm]
        parkRoot.addChildNode(SCNNode(geometry: wall))

        let cap = Mesh.strip(from: -45, to: 45, step: 1) { a, top in
            let p = self.fencePoint(a)
            return SCNVector3(p.x, top ? h + 0.45 : h, p.z)
        }
        let cm = SCNMaterial()
        cm.diffuse.contents = UIColor.systemYellow
        cm.emission.contents = UIColor(red: 0.35, green: 0.3, blue: 0, alpha: 1)
        cm.isDoubleSided = true
        cap.materials = [cm]
        parkRoot.addChildNode(SCNNode(geometry: cap))

        // Distance numbers on the wall.
        for a in [-43.0, -22.5, 0, 22.5, 43] {
            let d = Int(division.fenceDistance(atAngle: a).rounded())
            let text = SCNText(string: "\(d)", extrusionDepth: 0.1)
            text.font = UIFont.systemFont(ofSize: 3, weight: .heavy)
            text.flatness = 0.2
            text.firstMaterial?.diffuse.contents = UIColor.white
            text.firstMaterial?.emission.contents = UIColor(white: 0.6, alpha: 1)
            let n = SCNNode(geometry: text)
            let (minB, maxB) = n.boundingBox
            n.pivot = SCNMatrix4MakeTranslation((maxB.x - minB.x) / 2 + minB.x, (maxB.y - minB.y) / 2 + minB.y, 0)
            let p = fencePoint(a, offset: -0.25)
            n.position = SCNVector3(p.x, h * 0.5, p.z)
            n.eulerAngles.y = Float(-a * .pi / 180)
            parkRoot.addChildNode(n)
        }

        // Foul poles.
        for a in [-45.0, 45.0] {
            let pole = SCNCylinder(radius: 0.35, height: CGFloat(h * 4))
            pole.firstMaterial?.diffuse.contents = UIColor.systemYellow
            pole.firstMaterial?.emission.contents = UIColor(red: 0.4, green: 0.35, blue: 0, alpha: 1)
            let n = SCNNode(geometry: pole)
            let p = fencePoint(a, offset: 0.5)
            n.position = SCNVector3(p.x, h * 2, p.z)
            parkRoot.addChildNode(n)
        }
    }

    // MARK: - Berm, pines, mountains

    private func buildBeyondWall() {
        // Grass berm rising behind the wall.
        let berm = Mesh.strip(from: -60, to: 60, step: 2) { a, top in
            let p = self.fencePoint(min(45, max(-45, a)), offset: top ? 40 : 1)
            return SCNVector3(p.x, top ? 14 : 0, p.z)
        }
        let bm = SCNMaterial()
        bm.diffuse.contents = UIColor(red: 0.22, green: 0.42, blue: 0.18, alpha: 1)
        bm.isDoubleSided = true
        bm.lightingModel = .lambert
        berm.materials = [bm]
        parkRoot.addChildNode(SCNNode(geometry: berm))

        // Pine trees.
        let trees = SCNNode()
        var g = SeededRandom(seed: 42)
        let needle = SCNMaterial()
        needle.diffuse.contents = UIColor(red: 0.07, green: 0.25, blue: 0.13, alpha: 1)
        needle.lightingModel = .lambert
        let bark = SCNMaterial()
        bark.diffuse.contents = UIColor(red: 0.30, green: 0.20, blue: 0.12, alpha: 1)
        for _ in 0..<260 {
            let a = -75 + g.next() * 150
            let off = 45 + g.next() * 220
            let p = fencePoint(min(45, max(-45, a)), offset: off)
            let spread = Float(a - min(45, max(-45, a))) * 6
            let height = 22 + g.next() * 38
            let cone = SCNCone(topRadius: 0, bottomRadius: CGFloat(height * 0.28), height: CGFloat(height))
            cone.materials = [needle]
            let c = SCNNode(geometry: cone)
            let baseY: Float = off < 40 ? 14 : 14 + Float(off - 40) * 0.05
            c.position = SCNVector3(p.x + spread, baseY + Float(height / 2) + 3, p.z)
            let trunk = SCNCylinder(radius: CGFloat(height * 0.04), height: 6)
            trunk.materials = [bark]
            let t = SCNNode(geometry: trunk)
            t.position = SCNVector3(p.x + spread, baseY + 1.5, p.z)
            trees.addChildNode(c)
            trees.addChildNode(t)
        }
        parkRoot.addChildNode(trees.flattenedClone())
    }

    private func buildMountains() {
        let layers: [(radius: Double, base: Double, amp: Double, color: UIColor, seed: Double)] = [
            (1400, 140, 160, UIColor(red: 0.16, green: 0.30, blue: 0.24, alpha: 1), 1.3),
            (2300, 300, 260, UIColor(red: 0.20, green: 0.32, blue: 0.40, alpha: 1), 2.1),
            (3400, 520, 380, UIColor(red: 0.33, green: 0.43, blue: 0.56, alpha: 1), 3.7),
            (5000, 800, 520, UIColor(red: 0.52, green: 0.60, blue: 0.72, alpha: 1), 5.3)
        ]
        let tint: UIColor? = timeOfDay == .night ? UIColor(white: 0.25, alpha: 1)
            : (timeOfDay == .sunset ? UIColor(red: 0.85, green: 0.65, blue: 0.75, alpha: 1) : nil)
        for L in layers.reversed() {
            let geo = Mesh.strip(from: -110, to: 110, step: 1) { a, top in
                let r = a * .pi / 180
                let x = L.radius * sin(r), z = -L.radius * cos(r)
                if !top { return SCNVector3(Float(x), -30, Float(z)) }
                let s = L.seed
                let ridge = sin(r * 3.1 + s) * 0.45 + sin(r * 7.3 + s * 2) * 0.25 + sin(r * 17 + s * 3) * 0.12 + sin(r * 41 + s) * 0.05
                return SCNVector3(Float(x), Float(L.base + L.amp * (0.6 + ridge)), Float(z))
            }
            let m = SCNMaterial()
            m.diffuse.contents = blend(L.color, tint)
            m.lightingModel = .constant
            m.isDoubleSided = true
            geo.materials = [m]
            parkRoot.addChildNode(SCNNode(geometry: geo))
        }
    }

    private func blend(_ c: UIColor, _ t: UIColor?) -> UIColor {
        guard let t else { return c }
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        c.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        t.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 * r2, green: g1 * g2, blue: b1 * b2, alpha: 1)
    }

    // MARK: - Stands, lights, scoreboard

    private func buildStands() {
        let crowd = FieldPainter.crowdTexture()
        let seat = SCNMaterial()
        seat.diffuse.contents = crowd
        seat.lightingModel = .lambert
        let concrete = SCNMaterial()
        concrete.diffuse.contents = UIColor(white: 0.55, alpha: 1)
        // Sections from behind home out past each dugout.
        let sections: [Double] = [-170, -150, -130, -110, -90, -70, 70, 90, 110, 130, 150, 170, 180]
        let r0 = max(45, division.basePathFt * 0.9)
        for ang in sections {
            let a = ang * .pi / 180
            for row in 0..<5 {
                let box = SCNBox(width: 28, height: 3, length: 4, chamferRadius: 0)
                box.materials = [seat, seat, seat, seat, seat, concrete]
                let n = SCNNode(geometry: box)
                let r = r0 + Double(row) * 4
                n.position = SCNVector3(Float(r * sin(a)), Float(1.5 + Double(row) * 3), Float(-r * cos(a)))
                n.eulerAngles.y = Float(-a)
                parkRoot.addChildNode(n)
            }
        }
        // Backstop net.
        let net = SCNPlane(width: 70, height: 28)
        net.firstMaterial?.diffuse.contents = UIColor(white: 0.1, alpha: 0.35)
        net.firstMaterial?.isDoubleSided = true
        let nn = SCNNode(geometry: net)
        nn.position = SCNVector3(0, 14, Float(r0 - 6))
        parkRoot.addChildNode(nn)
    }

    private func buildLightTowers() {
        let cf = division.fenceCenterFt
        let spots: [(Double, Double)] = [(-150, 0.55), (150, 0.55), (-60, 1.25), (60, 1.25), (-25, 1.3), (25, 1.3)]
        let poleH = max(60.0, cf * 0.45)
        for (ang, frac) in spots {
            let a = ang * .pi / 180
            let r = abs(ang) > 90 ? 90.0 : cf * frac
            let x = Float(r * sin(a)), z = Float(-r * cos(a))
            let pole = SCNCylinder(radius: 1, height: CGFloat(poleH))
            pole.firstMaterial?.diffuse.contents = UIColor(white: 0.35, alpha: 1)
            let p = SCNNode(geometry: pole)
            p.position = SCNVector3(x, Float(poleH / 2), z)
            parkRoot.addChildNode(p)
            let bank = SCNBox(width: 16, height: 8, length: 1.5, chamferRadius: 0.3)
            let bm = SCNMaterial()
            bm.diffuse.contents = UIColor(white: 0.9, alpha: 1)
            bm.emission.contents = timeOfDay == .night ? UIColor.white : UIColor(white: 0.2, alpha: 1)
            bank.materials = [bm]
            let b = SCNNode(geometry: bank)
            b.position = SCNVector3(x, Float(poleH + 4), z)
            b.look(at: SCNVector3(0, 0, Float(-cf * 0.45)))
            parkRoot.addChildNode(b)
            if timeOfDay == .night {
                let l = SCNLight()
                l.type = .spot
                l.intensity = 900
                l.spotInnerAngle = 40
                l.spotOuterAngle = 85
                l.attenuationStartDistance = 0
                l.attenuationEndDistance = CGFloat(cf * 3)
                l.color = UIColor(white: 1, alpha: 1)
                let ln = SCNNode()
                ln.light = l
                ln.position = SCNVector3(x, Float(poleH + 4), z)
                ln.look(at: SCNVector3(0, 0, Float(-cf * 0.45)))
                lightsRoot.addChildNode(ln)
            }
        }
    }

    private func buildScoreboard() {
        let p = fencePoint(28, offset: 60)
        let board = SCNBox(width: 46, height: 24, length: 2, chamferRadius: 0.5)
        let frame = SCNMaterial()
        frame.diffuse.contents = UIColor(red: 0.08, green: 0.18, blue: 0.12, alpha: 1)
        let face = SCNMaterial()
        face.diffuse.contents = UIColor.black
        face.emission.contents = UIColor.black
        board.materials = [face, frame, frame, frame, frame, frame]
        scoreboardFace = face
        let n = SCNNode(geometry: board)
        n.position = SCNVector3(p.x, 40, p.z)
        n.look(at: SCNVector3(0, 30, 60), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, 1))
        parkRoot.addChildNode(n)
        for dx: Float in [-14, 14] {
            let leg = SCNCylinder(radius: 0.9, height: 30)
            leg.firstMaterial?.diffuse.contents = UIColor(white: 0.3, alpha: 1)
            let ln = SCNNode(geometry: leg)
            ln.position = SCNVector3(dx, -26, 0)
            n.addChildNode(ln)
        }
    }

    func updateScoreboard(lines: [String]) {
        let size = CGSize(width: 512, height: 256)
        let img = UIGraphicsImageRenderer(size: size, format: .oneX).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let colors: [UIColor] = [.systemYellow, .white, .systemOrange]
            let sizes: [CGFloat] = [34, 72, 34]
            var y: CGFloat = 18
            for (i, line) in lines.prefix(3).enumerated() {
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedSystemFont(ofSize: sizes[i], weight: .heavy),
                    .foregroundColor: colors[i],
                    .paragraphStyle: style
                ]
                let h = sizes[i] * 1.25
                (line as NSString).draw(in: CGRect(x: 0, y: y, width: size.width, height: h), withAttributes: attrs)
                y += h + 8
            }
        }
        DispatchQueue.main.async {
            self.scoreboardFace?.diffuse.contents = img
            self.scoreboardFace?.emission.contents = img
        }
    }

    private func buildLighting() {
        let ambient = SCNLight()
        ambient.type = .ambient
        let sun = SCNLight()
        sun.type = .directional
        sun.castsShadow = true
        sun.shadowMode = .deferred
        sun.shadowColor = UIColor(white: 0, alpha: 0.4)
        sun.orthographicScale = CGFloat(division.fenceCenterFt * 0.9)
        sun.shadowMapSize = CGSize(width: 2048, height: 2048)
        let sunNode = SCNNode()
        sunNode.light = sun
        switch timeOfDay {
        case .day:
            ambient.intensity = 450; ambient.color = UIColor(red: 0.8, green: 0.85, blue: 1, alpha: 1)
            sun.intensity = 1100; sun.color = UIColor.white
            sunNode.eulerAngles = SCNVector3(-1.0, 0.6, 0)
        case .sunset:
            ambient.intensity = 320; ambient.color = UIColor(red: 0.8, green: 0.6, blue: 0.75, alpha: 1)
            sun.intensity = 900; sun.color = UIColor(red: 1, green: 0.7, blue: 0.45, alpha: 1)
            sunNode.eulerAngles = SCNVector3(-0.22, -0.9, 0)
        case .night:
            ambient.intensity = 160; ambient.color = UIColor(red: 0.5, green: 0.55, blue: 0.8, alpha: 1)
            sun.intensity = 0
        }
        let an = SCNNode()
        an.light = ambient
        lightsRoot.addChildNode(an)
        if sun.intensity > 0 { lightsRoot.addChildNode(sunNode) }
    }

    // MARK: - Target zone

    func setTarget(_ zone: TargetZone?) {
        targetNode?.removeFromParentNode()
        targetNode = nil
        guard let zone else { return }
        let range: (Double, Double)
        switch zone {
        case .left: range = (-45, -12)
        case .center: range = (-15, 15)
        case .right: range = (12, 45)
        case .liner: range = (-45, 45)
        }
        let geo = Mesh.strip(from: range.0, to: range.1, step: 1) { a, outer in
            let d = outer ? self.division.fenceDistance(atAngle: a) - 2 : self.division.fenceCenterFt * 0.35
            let r = a * .pi / 180
            return SCNVector3(Float(d * sin(r)), 0.15, Float(-d * cos(r)))
        }
        let m = SCNMaterial()
        m.diffuse.contents = UIColor.systemYellow.withAlphaComponent(0.28)
        m.emission.contents = UIColor.systemYellow.withAlphaComponent(0.2)
        m.isDoubleSided = true
        m.writesToDepthBuffer = false
        geo.materials = [m]
        let n = SCNNode(geometry: geo)
        scene.rootNode.addChildNode(n)
        targetNode = n
    }

    // MARK: - Camera and flight

    func resetCamera(animated: Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 1.2 : 0
        cameraNode.position = homeCamPos
        focusNode.position = homeLook
        SCNTransaction.commit()
    }

    /// Animate a hit. Completion runs on the main thread when the ball stops.
    func play(_ flight: FlightResult, completion: (() -> Void)? = nil) {
        guard let last = flight.samples.last, last.t > 0 else { completion?(); return }
        playing = true
        landingNode.isHidden = true
        landingText.isHidden = true
        ballNode.removeAllActions()
        ballNode.isHidden = false
        ballNode.position = vec3(flight.samples[0].p)

        let samples = flight.samples
        let duration = last.t
        let camStart = homeCamPos
        let landingShown = AtomicBox(false)
        let landing = flight.landing
        let hang = flight.hangTime
        let label = flight.outcome == .homeRun ? "HOME RUN · \(Int(flight.carryFt.rounded())) FT"
            : "\(Int(flight.carryFt.rounded())) FT"

        let action = SCNAction.customAction(duration: duration) { [weak self] node, elapsed in
            guard let self else { return }
            let t = Double(elapsed)
            let p = FieldScene.interpolate(samples, t)
            node.position = vec3(p)
            // Look where the ball is; drift the camera a bit toward it.
            let f = self.focusNode.position
            self.focusNode.position = SCNVector3(f.x + (p.x - f.x) * 0.18, f.y + (p.y - f.y) * 0.18, f.z + (p.z - f.z) * 0.18)
            let target = SCNVector3(camStart.x + p.x * 0.30, camStart.y + max(0, p.y * 0.25), camStart.z + p.z * 0.30)
            let c = self.cameraNode.position
            self.cameraNode.position = SCNVector3(c.x + (target.x - c.x) * 0.06, c.y + (target.y - c.y) * 0.06, c.z + (target.z - c.z) * 0.06)
            if t >= hang && !landingShown.value {
                landingShown.value = true
                DispatchQueue.main.async { self.showLanding(at: landing, label: label) }
            }
        }
        ballNode.runAction(.sequence([action, .wait(duration: 2.5)])) { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if !landingShown.value { self.showLanding(at: landing, label: label) }
                self.ballNode.isHidden = true
                self.playing = false
                self.resetCamera(animated: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    self.landingNode.isHidden = true
                    self.landingText.isHidden = true
                }
                completion?()
            }
        }
        if flight.outcome == .homeRun {
            DispatchQueue.main.asyncAfter(deadline: .now() + hang) { self.launchFireworks() }
        }
    }

    private func showLanding(at p: SIMD3<Float>, label: String) {
        landingNode.position = SCNVector3(p.x, 0.3, p.z)
        landingNode.isHidden = false
        let text = SCNText(string: label, extrusionDepth: 0.2)
        text.font = UIFont.systemFont(ofSize: 4, weight: .heavy)
        text.flatness = 0.2
        text.firstMaterial?.diffuse.contents = UIColor.white
        text.firstMaterial?.emission.contents = UIColor(white: 0.8, alpha: 1)
        landingText.geometry = text
        let (minB, maxB) = landingText.boundingBox
        landingText.pivot = SCNMatrix4MakeTranslation((maxB.x + minB.x) / 2, minB.y, 0)
        landingText.position = SCNVector3(p.x, 6, p.z)
        landingText.isHidden = false
    }

    private func launchFireworks() {
        fireworks.forEach { $0.removeFromParentNode() }
        fireworks = []
        let colors: [UIColor] = [.systemRed, .systemYellow, .systemBlue, .systemGreen, .systemPink]
        let cf = Float(division.fenceCenterFt)
        for i in 0..<5 {
            let ps = SCNParticleSystem()
            ps.birthRate = 2500
            ps.emissionDuration = 0.08
            ps.loops = false
            ps.particleLifeSpan = 1.6
            ps.particleVelocity = 45
            ps.particleVelocityVariation = 15
            ps.spreadingAngle = 180
            ps.particleSize = 0.9
            ps.particleColor = colors[i % colors.count]
            ps.blendMode = .additive
            ps.isAffectedByGravity = true
            ps.acceleration = SCNVector3(0, -18, 0)
            ps.isLightingEnabled = false
            let n = SCNNode()
            n.position = SCNVector3(Float(i - 2) * cf * 0.18, cf * 0.35 + Float(i % 2) * 12, -cf * 1.15)
            scene.rootNode.addChildNode(n)
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.35) { n.addParticleSystem(ps) }
            fireworks.append(n)
        }
    }

    static func interpolate(_ s: [(t: Double, p: SIMD3<Float>)], _ t: Double) -> SIMD3<Float> {
        guard let first = s.first else { return .zero }
        if t <= first.t { return first.p }
        var lo = 0, hi = s.count - 1
        if t >= s[hi].t { return s[hi].p }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if s[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = s[lo], b = s[hi]
        let u = Float((t - a.t) / max(b.t - a.t, 1e-6))
        return a.p + (b.p - a.p) * u
    }
}

// MARK: - Helpers

/// Tiny thread-safe flag for use inside SceneKit actions.
final class AtomicBox<T> {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
}

/// Repeatable pseudo-random numbers so the trees and stars land in the same places every time.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double((state >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
    }
}

enum Mesh {
    /// A ribbon of quads swept across angles; `point(angle, isTop)` gives each edge.
    static func strip(from a0: Double, to a1: Double, step: Double,
                      _ point: (Double, Bool) -> SCNVector3) -> SCNGeometry {
        var verts: [SCNVector3] = []
        var uvs: [CGPoint] = []
        var idx: [UInt32] = []
        var a = a0
        var col = 0
        let cols = Int(((a1 - a0) / step).rounded())
        while col <= cols {
            a = a0 + Double(col) * step
            verts.append(point(a, false))
            verts.append(point(a, true))
            let u = CGFloat(col) / CGFloat(max(cols, 1))
            uvs.append(CGPoint(x: u, y: 1))
            uvs.append(CGPoint(x: u, y: 0))
            if col > 0 {
                let i = UInt32(col * 2)
                idx += [i - 2, i - 1, i, i - 1, i + 1, i]
            }
            col += 1
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts),
                                      SCNGeometrySource(textureCoordinates: uvs)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        return g
    }
}

/// SIMD → SceneKit vector.
func vec3(_ p: SIMD3<Float>) -> SCNVector3 { SCNVector3(p.x, p.y, p.z) }
