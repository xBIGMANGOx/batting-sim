import SwiftUI

struct ContentView: View {
    @StateObject private var cam = CameraManager()
    @State private var converter = PreviewConverter()
    @State private var sessionStart = Date()
    @State private var showControls = true
    @State private var showStats = false
    @State private var settingTee = false
    @State private var replayHit: HitResult?

    private let shutterOptions: [Double] = [500, 1000, 2000]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if cam.authorized {
                ZStack {
                    CameraPreview(session: cam.session, converter: converter) { p in
                        if settingTee {
                            cam.setTee(at: p)
                            settingTee = false
                        } else {
                            cam.focus(at: p)
                        }
                    }
                    TrackOverlayView(overlay: cam.overlay, converter: converter)
                    if cam.poseEnabled {
                        SkeletonView(joints: cam.joints, converter: converter)
                    }
                }
                .ignoresSafeArea()
            } else {
                Text(cam.statusText)
                    .foregroundStyle(.white)
                    .padding()
            }

            VStack(spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        statusPill
                        if showStats { statsPanel } else { miniStats }
                    }
                    Spacer()
                    resultsPanel
                }
                if let m = cam.message {
                    Text(m)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.blue.opacity(0.85), in: Capsule())
                }
                if settingTee {
                    Text("Tap the ball sitting on the tee")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.yellow, in: Capsule())
                }
                Spacer()
                if showControls { controlsBar }
            }
            .padding(12)
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            sessionStart = Date()
            cam.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            cam.stop()
        }
        .fullScreenCover(item: $replayHit) { hit in
            if let clip = hit.replay {
                ReplayView(hit: hit, clip: clip)
            } else {
                Text("Replay no longer available").foregroundStyle(.white)
            }
        }
    }

    // MARK: - Status

    private var statusPill: some View {
        Text(cam.trackerState.rawValue)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(cam.trackerState == .ready ? .black : .white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(statusColor, in: Capsule())
    }

    private var statusColor: Color {
        switch cam.trackerState {
        case .needsSetup: return .gray
        case .waiting: return .blue
        case .ready: return .green
        case .tracking: return .orange
        }
    }

    private var miniStats: some View {
        HStack(spacing: 10) {
            Text(String(format: "%.0f fps", cam.measuredFPS)).foregroundStyle(fpsColor)
            Text(lightShort).foregroundStyle(lightColor)
            Text(thermalText).foregroundStyle(thermalColor)
            Button("Stats") { showStats = true }
                .font(.system(size: 12, weight: .semibold))
                .buttonStyle(.bordered).tint(.white)
        }
        .font(.system(size: 13, weight: .medium, design: .monospaced))
        .padding(8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    private var statsPanel: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("Format", cam.formatLabel)
            row("Real fps", String(format: "%.0f", cam.measuredFPS), color: fpsColor)
            row("Dropped", "\(cam.droppedLastSecond)/s · \(cam.totalDropped) total",
                color: cam.droppedLastSecond == 0 ? .white : .orange)
            row("Shutter", "1/\(Int(cam.shutterDenominator)) s · ISO \(Int(cam.currentISO))")
            row("Light", lightText, color: lightColor)
            row("Pose", cam.poseEnabled ? String(format: "%.0f /s · %ld joints", cam.poseFPS, cam.joints.count) : "off")
            row("Heat", thermalText, color: thermalColor)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                row("Session", elapsed(since: sessionStart, now: ctx.date))
            }
            Button("Hide stats") { showStats = false }
                .font(.system(size: 12, weight: .semibold))
                .buttonStyle(.bordered).tint(.white)
        }
        .font(.system(size: 13, weight: .medium, design: .monospaced))
        .padding(10)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Results

    private var resultsPanel: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let hit = cam.hits.first {
                HitCard(hit: hit)
                if hit.replay != nil {
                    Button("▶︎ Slow-mo replay") { replayHit = hit }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                Text("Hit a ball to see\nspeed, launch angle\nand direction")
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(10)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
            }
            if cam.hits.count > 1 {
                VStack(alignment: .trailing, spacing: 2) {
                    ForEach(cam.hits.dropFirst().prefix(5)) { h in
                        Button {
                            if h.replay != nil { replayHit = h }
                        } label: {
                            Text(h.isDribbler ? "Dribbler" : "\(Int(h.speedMPH.rounded())) mph · \(Int(h.launchDeg.rounded()))° · \(h.directionLabel)")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.white.opacity(h.replay != nil ? 1 : 0.7))
                        }
                    }
                }
                .padding(8)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            }
            Button(showControls ? "Hide controls" : "Show controls") { showControls.toggle() }
                .font(.system(size: 12, weight: .semibold))
                .buttonStyle(.bordered).tint(.white)
        }
    }

    // MARK: - Controls

    private var controlsBar: some View {
        HStack(spacing: 8) {
            Button(settingTee ? "Cancel" : "Set tee") { settingTee.toggle() }
                .buttonStyle(.borderedProminent)
                .tint(settingTee ? .gray : .yellow)
                .foregroundStyle(.black)

            Picker("FPS", selection: Binding(get: { cam.targetFPS }, set: { cam.setFPS($0) })) {
                ForEach(cam.availableFPS, id: \.self) { Text("\(Int($0))").tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 150)

            Picker("Shutter", selection: Binding(get: { cam.shutterDenominator }, set: { cam.setShutter($0) })) {
                ForEach(shutterOptions, id: \.self) { Text("1/\(Int($0))").tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 180)

            Button("Light") { cam.meterLight() }
                .buttonStyle(.bordered)

            Button(cam.focusLocked ? "Focus 🔒" : "Focus") { cam.toggleFocusLock() }
                .buttonStyle(.bordered)

            Toggle("Skeleton", isOn: $cam.poseEnabled)
                .toggleStyle(.button)
                .buttonStyle(.bordered)
        }
        .tint(.white)
        .font(.system(size: 14, weight: .semibold))
        .padding(8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Pieces

    private func row(_ label: String, _ value: String, color: Color = .white) -> some View {
        HStack(spacing: 8) {
            Text(label).foregroundStyle(.white.opacity(0.7)).frame(width: 70, alignment: .leading)
            Text(value).foregroundStyle(color)
        }
    }

    private func elapsed(since start: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var fpsColor: Color {
        if cam.measuredFPS == 0 { return .white }
        return cam.measuredFPS >= cam.targetFPS * 0.95 ? .green : .orange
    }

    private var lightText: String {
        if cam.lightTooDark { return "Too dark: add light" }
        if cam.isoRatio > 0.6 { return "Dim: image may be grainy" }
        return "Good"
    }

    private var lightShort: String {
        if cam.lightTooDark { return "Too dark" }
        if cam.isoRatio > 0.6 { return "Dim" }
        return "Light OK"
    }

    private var lightColor: Color {
        if cam.lightTooDark { return .red }
        if cam.isoRatio > 0.6 { return .yellow }
        return .green
    }

    private var thermalText: String {
        switch cam.thermal {
        case .nominal: return "Cool"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Too hot"
        @unknown default: return "?"
        }
    }

    private var thermalColor: Color {
        switch cam.thermal {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        default: return .red
        }
    }
}
