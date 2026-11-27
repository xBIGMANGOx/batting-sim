import SwiftUI
import CoreGraphics
import Combine

/// Slow-motion replay of one hit with the tracked ball path drawn on top.
struct ReplayView: View {
    let hit: HitResult
    let clip: ReplayClip
    @Environment(\.dismiss) private var dismiss

    @State private var index: Double = 0
    @State private var playing = false
    private let timer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()  // 30 fps from 240 = 8x slow

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geo in
                let frame = fitRect(in: geo.size)
                ZStack(alignment: .topLeading) {
                    if let img = image(at: Int(index)) {
                        Image(decorative: img, scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .frame(width: frame.width, height: frame.height)
                            .offset(x: frame.minX, y: frame.minY)
                    }
                    Canvas { ctx, _ in
                        let now = clip.times[Int(index)]
                        let sx = frame.width / CGFloat(clip.width), sy = frame.height / CGFloat(clip.height)
                        var path = Path()
                        var first = true
                        for p in hit.points where p.t <= now + 0.0001 {
                            let pt = CGPoint(x: frame.minX + CGFloat(p.x) * sx, y: frame.minY + CGFloat(p.y) * sy)
                            if first { path.move(to: pt); first = false } else { path.addLine(to: pt) }
                            let r = max(4, CGFloat(p.r) * sx)
                            ctx.stroke(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r)),
                                       with: .color(.red), lineWidth: 2)
                        }
                        ctx.stroke(path, with: .color(.red.opacity(0.7)), lineWidth: 2)
                    }
                    .allowsHitTesting(false)
                }
            }
            .ignoresSafeArea()

            VStack {
                HStack(alignment: .top) {
                    HitCard(hit: hit, compact: true)
                    Spacer()
                    Button("Close") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
                Spacer()
                HStack(spacing: 12) {
                    Button(playing ? "Pause" : "Play 8× slow") {
                        if !playing && Int(index) >= clip.frames.count - 1 { index = 0 }
                        playing.toggle()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("◀︎") { playing = false; index = max(0, index - 1) }.buttonStyle(.bordered)
                    Button("▶︎") { playing = false; index = min(Double(clip.frames.count - 1), index + 1) }.buttonStyle(.bordered)
                    Slider(value: $index, in: 0...Double(max(1, clip.frames.count - 1)), step: 1)
                    Text("\(Int(index) + 1)/\(clip.frames.count)")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(.white)
                }
                .tint(.white)
                .padding(10)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(12)
        }
        .statusBarHidden()
        .onReceive(timer) { _ in
            guard playing else { return }
            if Int(index) < clip.frames.count - 1 { index += 1 } else { playing = false }
        }
    }

    private func fitRect(in size: CGSize) -> CGRect {
        let aspect = CGFloat(clip.width) / CGFloat(clip.height)
        var w = size.width, h = w / aspect
        if h > size.height { h = size.height; w = h * aspect }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func image(at i: Int) -> CGImage? {
        guard clip.frames.indices.contains(i),
              let provider = CGDataProvider(data: clip.frames[i] as CFData) else { return nil }
        return CGImage(width: clip.width, height: clip.height,
                       bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: clip.width,
                       space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true,
                       intent: .defaultIntent)
    }
}

/// The numbers for one hit.
struct HitCard: View {
    let hit: HitResult
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 6) {
            if hit.isDribbler {
                Text("Dribbler")
                    .font(.system(size: compact ? 22 : 34, weight: .heavy))
            } else {
                Text("\(Int(hit.speedMPH.rounded())) mph")
                    .font(.system(size: compact ? 26 : 44, weight: .heavy))
            }
            HStack(spacing: 14) {
                stat("Launch", "\(Int(hit.launchDeg.rounded()))°")
                stat("Direction", hit.directionLabel)
                stat("Carry", "~\(Int(hit.carryFt.rounded())) ft")
            }
            Text("\(hit.rightHanded ? "Righty" : "Lefty") · \(hit.points.count) ball sightings")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white)
        .padding(compact ? 8 : 12)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            Text(value).font(.system(size: compact ? 15 : 20, weight: .bold))
        }
    }
}
