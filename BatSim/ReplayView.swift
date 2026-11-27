import SwiftUI
import Combine
import Vision

/// Slow-motion replay of one hit: tracked ball path, swing skeleton and coaching notes,
/// drawing tools, export to Photos, and side-by-side compare.
struct ReplayView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let hit: StoredHit
    let startWithAnalysis: Bool

    @State private var clip: ClipFrames?
    @State private var loadFailed = false
    @State private var index: Double = 0
    @State private var playing = false
    @State private var report: SwingReport?
    @State private var analyzing = false
    @State private var analysisProgress = 0.0
    @State private var showSkeleton = true
    @State private var drawing = false
    @State private var strokes: [[CGPoint]] = []
    @State private var exportMessage: String?
    @State private var compareWith: StoredHit?
    @State private var pickCompare = false

    private let timer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let clip {
                GeometryReader { geo in
                    let rect = fitRect(clip, in: geo.size)
                    ZStack(alignment: .topLeading) {
                        ClipFrameImage(clip: clip, index: Int(index), rect: rect)
                        ReplayOverlay(hit: hit, clip: clip, index: Int(index), rect: rect,
                                      joints: showSkeleton ? nearestPose(Int(index)) : nil)
                        DrawingLayer(strokes: $strokes, enabled: drawing)
                    }
                }
                .ignoresSafeArea()
                controls(clip)
            } else if loadFailed {
                VStack(spacing: 12) {
                    Text("Replay not available for this hit.")
                    Button("Close") { dismiss() }.buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView("Loading replay…")
            }
        }
        .statusBarHidden()
        .task { await load() }
        .onReceive(timer) { _ in
            guard playing, let clip else { return }
            if Int(index) < clip.frames.count - 1 { index += 1 } else { playing = false }
        }
        .sheet(isPresented: $pickCompare) {
            ComparePicker(current: hit) { other in compareWith = other }
        }
        .fullScreenCover(item: $compareWith) { other in CompareView(left: hit, right: other) }
    }

    // MARK: - Controls

    private func controls(_ clip: ClipFrames) -> some View {
        VStack {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    HitCard(hit: hit, playerName: app.players.first { $0.id == hit.playerID }?.name, compact: true)
                    if let r = report { metricsPanel(r) }
                    if analyzing {
                        ProgressView(value: analysisProgress) { Text("Analyzing swing…").font(.caption) }
                            .frame(width: 220)
                            .padding(8)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Button("Close") { dismiss() }.buttonStyle(.borderedProminent)
                    if report == nil && !analyzing {
                        Button("🦴 Analyze swing") { Task { await runAnalysis() } }
                            .buttonStyle(.borderedProminent).tint(.purple)
                    }
                    if report != nil {
                        Toggle("Skeleton", isOn: $showSkeleton).toggleStyle(.button).buttonStyle(.bordered)
                    }
                    Toggle("✏️ Draw", isOn: $drawing).toggleStyle(.button).buttonStyle(.bordered)
                    if !strokes.isEmpty { Button("Clear drawing") { strokes = [] }.buttonStyle(.bordered) }
                    Button("Compare…") { pickCompare = true }.buttonStyle(.bordered)
                    if hit.clipFile != nil {
                        Button("Save to Photos") { export() }.buttonStyle(.bordered)
                    }
                    if let m = exportMessage { Text(m).font(.caption).foregroundStyle(.yellow) }
                }
                .tint(.white)
            }
            Spacer()
            HStack(spacing: 10) {
                Button(playing ? "Pause" : "Play 8× slow") {
                    if !playing && Int(index) >= clip.frames.count - 1 { index = 0 }
                    playing.toggle()
                }
                .buttonStyle(.borderedProminent)
                Button("◀︎") { playing = false; index = max(0, index - 1) }.buttonStyle(.bordered)
                Button("▶︎") { playing = false; index = min(Double(clip.frames.count - 1), index + 1) }.buttonStyle(.bordered)
                Button("Contact") { playing = false; index = Double(contactIndex(clip)) }.buttonStyle(.bordered)
                Slider(value: $index, in: 0...Double(max(1, clip.frames.count - 1)), step: 1)
                Text("\(Int(index) + 1)/\(clip.frames.count)")
                    .font(.system(size: 12, design: .monospaced))
            }
            .tint(.white)
            .padding(10)
            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(12)
    }

    private func metricsPanel(_ r: SwingReport) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Swing check").font(.system(size: 14, weight: .heavy))
            ForEach(r.metrics) { m in
                HStack(alignment: .top, spacing: 6) {
                    Text(m.good == nil ? "•" : (m.good! ? "✅" : "🟡")).font(.system(size: 12))
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(m.name): \(m.value)").font(.system(size: 12, weight: .bold))
                        Text(m.note).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
            Text("Estimates from one camera.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
        }
        .padding(10)
        .frame(width: 300, alignment: .leading)
        .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Work

    private func load() async {
        if let last = app.lastClip, last.hitID == hit.id {
            clip = last.clip
        } else if let f = hit.clipFile, let c = await ClipStore.load(f) {
            clip = c
        } else {
            loadFailed = true
            return
        }
        if let c = clip { index = Double(contactIndex(c)) }
        if startWithAnalysis { await runAnalysis() }
    }

    private func contactIndex(_ c: ClipFrames) -> Int {
        let contact = (hit.trackPoints.first?.t ?? 0) - 1.0 / 240
        return SwingAnalyzer.contactIndex(frameTimes: hit.clipFrameTimes, contactTime: contact, frameCount: c.frames.count)
    }

    private func runAnalysis() async {
        guard let clip, !analyzing else { return }
        analyzing = true
        let contact = (hit.trackPoints.first?.t ?? 0) - 1.0 / 240
        let times = hit.clipFrameTimes
        let righty = hit.rightHanded
        let r = await Task.detached(priority: .userInitiated) {
            await SwingAnalyzer.analyze(clip: clip, frameTimes: times, contactTime: contact, rightHanded: righty) { p in
                DispatchQueue.main.async { analysisProgress = p }
            }
        }.value
        report = r
        analyzing = false
        showSkeleton = true
    }

    private func nearestPose(_ i: Int) -> Joints? {
        guard let r = report else { return nil }
        return r.poses[i] ?? r.poses[i - 1] ?? r.poses[i + 1]
    }

    private func export() {
        guard let f = hit.clipFile else { return }
        exportMessage = "Saving…"
        ClipStore.exportToPhotos(f) { ok in
            exportMessage = ok ? "Saved to Photos" : "Couldn't save (check Photos permission)"
        }
    }
}

// MARK: - Pieces

func fitRect(_ clip: ClipFrames, in size: CGSize) -> CGRect {
    let aspect = CGFloat(clip.width) / CGFloat(max(clip.height, 1))
    var w = size.width, h = w / aspect
    if h > size.height { h = size.height; w = h * aspect }
    return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
}

struct ClipFrameImage: View {
    let clip: ClipFrames
    let index: Int
    let rect: CGRect

    var body: some View {
        if clip.frames.indices.contains(index),
           let img = GrayImage.make(clip.frames[index], width: clip.width, height: clip.height) {
            Image(decorative: img, scale: 1)
                .resizable()
                .interpolation(.medium)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
        }
    }
}

/// Ball path and skeleton drawn over a clip frame.
struct ReplayOverlay: View {
    let hit: StoredHit
    let clip: ClipFrames
    let index: Int
    let rect: CGRect
    let joints: Joints?

    static let bones: [(VNHumanBodyPoseObservation.JointName, VNHumanBodyPoseObservation.JointName)] = [
        (.neck, .nose), (.neck, .leftShoulder), (.neck, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.neck, .root), (.root, .leftHip), (.root, .rightHip),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)
    ]

    var body: some View {
        Canvas { ctx, _ in
            let sx = rect.width / CGFloat(clip.width), sy = rect.height / CGFloat(clip.height)
            func map(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: rect.minX + CGFloat(x) * sx, y: rect.minY + CGFloat(y) * sy)
            }
            // Ball path up to this frame.
            let now = index < hit.clipFrameTimes.count ? hit.clipFrameTimes[index] : .infinity
            var path = Path()
            var first = true
            for p in hit.trackPoints where p.t <= now + 0.0001 {
                let pt = map(p.x, p.y)
                if first { path.move(to: pt); first = false } else { path.addLine(to: pt) }
                let r = max(4, CGFloat(p.r) * sx)
                ctx.stroke(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r)),
                           with: .color(.red), lineWidth: 2)
            }
            ctx.stroke(path, with: .color(.red.opacity(0.7)), lineWidth: 2)

            // Skeleton.
            if let j = joints {
                var bones = Path()
                for (a, b) in Self.bones {
                    if let pa = j[a], let pb = j[b] {
                        bones.move(to: map(Double(pa.x), Double(pa.y)))
                        bones.addLine(to: map(Double(pb.x), Double(pb.y)))
                    }
                }
                ctx.stroke(bones, with: .color(.green), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                for (_, p) in j {
                    let s = map(Double(p.x), Double(p.y))
                    ctx.fill(Path(ellipseIn: CGRect(x: s.x - 4, y: s.y - 4, width: 8, height: 8)), with: .color(.yellow))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Freehand coaching lines.
struct DrawingLayer: View {
    @Binding var strokes: [[CGPoint]]
    let enabled: Bool

    var body: some View {
        Canvas { ctx, _ in
            for s in strokes where s.count > 1 {
                var p = Path()
                p.move(to: s[0])
                for q in s.dropFirst() { p.addLine(to: q) }
                ctx.stroke(p, with: .color(.cyan), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard enabled else { return }
                    if v.translation == .zero || strokes.isEmpty { strokes.append([v.location]) }
                    else { strokes[strokes.count - 1].append(v.location) }
                }
                .onEnded { _ in
                    guard enabled else { return }
                    strokes.append([])
                },
            including: enabled ? GestureMask.all : GestureMask.none
        )
        .allowsHitTesting(enabled)
    }
}

// MARK: - Compare

struct ComparePicker: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let current: StoredHit
    let onPick: (StoredHit) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(app.hits.reversed().filter { $0.id != current.id && $0.clipFile != nil }.prefix(60)) { h in
                    Button {
                        onPick(h)
                        dismiss()
                    } label: {
                        HStack {
                            Text(app.players.first { $0.id == h.playerID }?.emoji ?? "⚾️")
                            VStack(alignment: .leading) {
                                Text("\(Int(h.speedMPH.rounded())) mph · \(h.outcome.rawValue)")
                                Text(h.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Compare with…")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// Two swings side by side, lined up at contact.
struct CompareView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let left: StoredHit
    let right: StoredHit
    @State private var clipL: ClipFrames?
    @State private var clipR: ClipFrames?
    @State private var offset: Double = -60     // frames relative to contact
    @State private var playing = false
    private let timer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let l = clipL, let r = clipR {
                let cl = contact(left, l), cr = contact(right, r)
                VStack(spacing: 6) {
                    HStack(spacing: 4) {
                        side(left, l, Int(Double(cl) + offset))
                        side(right, r, Int(Double(cr) + offset))
                    }
                    HStack(spacing: 10) {
                        Button(playing ? "Pause" : "Play") { playing.toggle() }.buttonStyle(.borderedProminent)
                        Button("Contact") { playing = false; offset = 0 }.buttonStyle(.bordered)
                        Slider(value: $offset, in: -Double(min(cl, cr))...Double(max(1, min(l.frames.count - cl, r.frames.count - cr) - 1)), step: 1)
                        Button("Close") { dismiss() }.buttonStyle(.bordered)
                    }
                    .tint(.white)
                    .padding(8)
                }
                .padding(8)
            } else {
                ProgressView("Loading both swings…")
            }
        }
        .statusBarHidden()
        .task {
            clipL = await loadClip(left)
            clipR = await loadClip(right)
        }
        .onReceive(timer) { _ in
            guard playing else { return }
            offset += 1
            if let l = clipL, let r = clipR {
                let maxOff = Double(min(l.frames.count - contact(left, l), r.frames.count - contact(right, r)) - 1)
                if offset >= maxOff { playing = false }
            }
        }
    }

    private func loadClip(_ h: StoredHit) async -> ClipFrames? {
        if let last = app.lastClip, last.hitID == h.id { return last.clip }
        guard let f = h.clipFile else { return nil }
        return await ClipStore.load(f)
    }

    private func contact(_ h: StoredHit, _ c: ClipFrames) -> Int {
        SwingAnalyzer.contactIndex(frameTimes: h.clipFrameTimes, contactTime: (h.trackPoints.first?.t ?? 0) - 1.0 / 240,
                                   frameCount: c.frames.count)
    }

    private func side(_ h: StoredHit, _ c: ClipFrames, _ i: Int) -> some View {
        let idx = min(max(0, i), c.frames.count - 1)
        return GeometryReader { geo in
            let rect = fitRect(c, in: geo.size)
            ZStack(alignment: .topLeading) {
                ClipFrameImage(clip: c, index: idx, rect: rect)
                ReplayOverlay(hit: h, clip: c, index: idx, rect: rect, joints: nil)
                Text("\(app.players.first { $0.id == h.playerID }?.name ?? "") · \(Int(h.speedMPH.rounded())) mph · \(h.date.formatted(date: .abbreviated, time: .omitted))")
                    .font(.system(size: 12, weight: .bold))
                    .padding(6)
                    .background(Color.black.opacity(0.6), in: Capsule())
                    .padding(6)
            }
        }
    }
}
