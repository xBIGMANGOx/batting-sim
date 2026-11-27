import SwiftUI
import AVFoundation
import Vision

/// Shares the preview layer so the skeleton overlay can map camera points to screen points.
final class PreviewConverter {
    weak var layer: AVCaptureVideoPreviewLayer?

    /// Vision points are normalized with the origin at the bottom-left.
    func screenPoint(fromVision p: CGPoint) -> CGPoint? {
        guard let layer else { return nil }
        return layer.layerPointConverted(fromCaptureDevicePoint: CGPoint(x: p.x, y: 1 - p.y))
    }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onTap: ((CGPoint) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        // App is locked to landscape right, which matches the sensor, so no rotation.
        if let conn = previewLayer.connection, conn.isVideoRotationAngleSupported(0) {
            conn.videoRotationAngle = 0
        }
    }

    @objc func handleTap(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        onTap?(previewLayer.captureDevicePointConverted(fromLayerPoint: p))
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let converter: PreviewConverter
    let onTap: (CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.backgroundColor = .black
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspect   // show the whole frame for framing the shot
        v.onTap = onTap
        v.addGestureRecognizer(UITapGestureRecognizer(target: v, action: #selector(PreviewView.handleTap(_:))))
        converter.layer = v.previewLayer
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.onTap = onTap
        converter.layer = uiView.previewLayer
    }
}

/// Draws the hitter's body-pose skeleton over the preview.
struct SkeletonView: View {
    let joints: [VNHumanBodyPoseObservation.JointName: CGPoint]
    let converter: PreviewConverter

    private static let bones: [(VNHumanBodyPoseObservation.JointName, VNHumanBodyPoseObservation.JointName)] = [
        (.neck, .nose),
        (.neck, .leftShoulder), (.neck, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.neck, .root),
        (.root, .leftHip), (.root, .rightHip),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)
    ]

    var body: some View {
        Canvas { ctx, _ in
            var pts: [VNHumanBodyPoseObservation.JointName: CGPoint] = [:]
            for (name, p) in joints {
                if let s = converter.screenPoint(fromVision: p) { pts[name] = s }
            }
            var lines = Path()
            for (a, b) in Self.bones {
                if let pa = pts[a], let pb = pts[b] {
                    lines.move(to: pa)
                    lines.addLine(to: pb)
                }
            }
            ctx.stroke(lines, with: .color(.green), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            for (_, p) in pts {
                let r: CGFloat = 5
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(.yellow))
            }
        }
        .allowsHitTesting(false)
    }
}
