import SwiftUI

struct ContentView: View {
    @StateObject private var cam = CameraManager()
    @State private var converter = PreviewConverter()
    @State private var sessionStart = Date()
    @State private var showControls = true

    private let shutterOptions: [Double] = [500, 1000, 2000, 4000]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if cam.authorized {
                ZStack {
                    CameraPreview(session: cam.session, converter: converter) { p in cam.focus(at: p) }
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

            VStack {
                HStack(alignment: .top) {
                    statsPanel
                    Spacer()
                    verdictPanel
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
    }

    // MARK: - Panels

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
        }
        .font(.system(size: 14, weight: .medium, design: .monospaced))
        .padding(10)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    private var verdictPanel: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(verdictText)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(verdictColor, in: Capsule())
            Button(showControls ? "Hide controls" : "Show controls") { showControls.toggle() }
                .font(.system(size: 13, weight: .semibold))
                .buttonStyle(.bordered)
                .tint(.white)
            Text("Tap the tee to focus")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private var controlsBar: some View {
        HStack(spacing: 10) {
            Picker("FPS", selection: Binding(get: { cam.targetFPS }, set: { cam.setFPS($0) })) {
                ForEach(cam.availableFPS, id: \.self) { Text("\(Int($0)) fps").tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 200)

            Picker("Shutter", selection: Binding(get: { cam.shutterDenominator }, set: { cam.setShutter($0) })) {
                ForEach(shutterOptions, id: \.self) { Text("1/\(Int($0))").tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)

            Button("Re-check light") { cam.meterLight() }
                .buttonStyle(.borderedProminent)

            Button(cam.focusLocked ? "Focus: locked" : "Focus: auto") { cam.toggleFocusLock() }
                .buttonStyle(.bordered)

            Toggle("Skeleton", isOn: $cam.poseEnabled)
                .toggleStyle(.button)
                .buttonStyle(.bordered)
        }
        .tint(.white)
        .padding(10)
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

    // MARK: - Status logic

    private var fpsHolding: Bool { cam.measuredFPS >= cam.targetFPS * 0.95 }

    private var fpsColor: Color {
        if cam.measuredFPS == 0 { return .white }
        return fpsHolding ? .green : .orange
    }

    private var lightText: String {
        if cam.lightTooDark { return "Too dark: add light" }
        if cam.isoRatio > 0.6 { return "Dim: image may be grainy" }
        return "Good"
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
        case .serious: return "Hot: may slow down"
        case .critical: return "Too hot: stop and cool"
        @unknown default: return "Unknown"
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

    private var verdictText: String {
        if cam.measuredFPS == 0 { return "Starting…" }
        if !fpsHolding { return "Not holding \(Int(cam.targetFPS)) fps" }
        if cam.lightTooDark { return "\(Int(cam.targetFPS)) fps OK · needs light" }
        return "GO: \(Int(cam.targetFPS)) fps holding"
    }

    private var verdictColor: Color {
        if cam.measuredFPS == 0 { return .gray }
        if !fpsHolding { return .orange }
        if cam.lightTooDark { return .yellow.opacity(0.85) }
        return .green
    }
}
