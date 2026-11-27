import SwiftUI

/// The operator screen: live camera, tracking status, the latest hit, games and setup.
struct CameraScreen: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var camera: CameraManager
    @State private var converter = PreviewConverter()
    @State private var settingTee = false
    @State private var showControls = false
    @State private var showWizard = false
    @State private var wizardStep = 0
    @State private var showGames = false
    @State private var replay: StoredHit?
    @State private var analyze: StoredHit?

    private let shutterOptions: [Double] = [500, 1000, 2000]

    var body: some View {
        ZStack {
            Color.black
            if camera.authorized {
                ZStack {
                    CameraPreview(session: camera.session, converter: converter) { p in
                        if settingTee {
                            camera.setTee(at: p)
                            settingTee = false
                            if showWizard && wizardStep == 2 { wizardStep = 3 }
                        } else {
                            camera.focus(at: p)
                        }
                    }
                    TrackOverlayView(overlay: camera.overlay, converter: converter)
                    if camera.poseEnabled { SkeletonView(joints: camera.joints, converter: converter) }
                }
            } else {
                Text(camera.statusText).foregroundStyle(.white).padding()
            }

            VStack(spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 6) {
                        hitterBar
                        HStack(spacing: 6) {
                            statusPill
                            miniStats
                        }
                        if app.game.mode != .free { gamePanel }
                    }
                    Spacer()
                    if showWizard { wizardPanel } else { resultPanel }
                }
                if let m = camera.message {
                    Text(m)
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color.blue.opacity(0.9), in: Capsule())
                }
                if settingTee {
                    Text("Tap the ball sitting on the tee")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.yellow, in: Capsule())
                }
                Spacer()
                bottomBar
            }
            .padding(10)
        }
        .onAppear { openWizardIfAsked() }
        .onChange(of: app.startWizard) { _, _ in openWizardIfAsked() }
        .sheet(isPresented: $showGames) { GamePicker() }
        .fullScreenCover(item: $replay) { h in ReplayView(hit: h, startWithAnalysis: false) }
        .fullScreenCover(item: $analyze) { h in ReplayView(hit: h, startWithAnalysis: true) }
    }

    private func openWizardIfAsked() {
        guard app.startWizard else { return }
        app.startWizard = false
        wizardStep = 0
        showWizard = true
    }

    // MARK: - Top left

    private var hitterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(app.players) { p in
                    Button { app.select(p) } label: {
                        HStack(spacing: 4) {
                            Text(p.emoji).font(.system(size: 20))
                            Text(p.name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .foregroundStyle(.white)
                        .background(app.currentPlayerID == p.id ? p.color : Color.black.opacity(0.55),
                                    in: Capsule())
                        .overlay(Capsule().stroke(p.color, lineWidth: 2))
                    }
                }
                if app.players.isEmpty {
                    Text("Add players in the Players tab")
                        .font(.system(size: 13))
                        .padding(8)
                        .background(Color.black.opacity(0.55), in: Capsule())
                }
            }
        }
        .frame(maxWidth: 420)
    }

    private var statusPill: some View {
        Text(camera.trackerState.rawValue)
            .font(.system(size: 17, weight: .heavy))
            .foregroundStyle(camera.trackerState == .ready ? Color.black : Color.white)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(statusColor, in: Capsule())
    }

    private var statusColor: Color {
        switch camera.trackerState {
        case .needsSetup: return .gray
        case .waiting: return .blue
        case .ready: return .green
        case .tracking: return .orange
        }
    }

    private var miniStats: some View {
        HStack(spacing: 8) {
            Text(String(format: "%.0f fps", camera.measuredFPS))
                .foregroundStyle(camera.measuredFPS >= camera.targetFPS * 0.95 ? Color.green : Color.orange)
            Text(lightShort).foregroundStyle(lightColor)
            Text(thermalText).foregroundStyle(thermalColor)
            if app.micReady && app.settings.useSoundForContact { Image(systemName: "ear").foregroundStyle(.green) }
        }
        .font(.system(size: 12, weight: .semibold, design: .monospaced))
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Color.black.opacity(0.55), in: Capsule())
    }

    private var gamePanel: some View {
        HStack(spacing: 10) {
            Text(app.game.mode.icon).font(.system(size: 22))
            switch app.game.mode {
            case .derby:
                Text("HR \(app.game.homeRuns)   Outs \(app.game.outs)/\(app.settings.derbyOuts)")
            case .targets:
                Text("🎯 \(app.game.target.rawValue)   \(app.game.points) pts   \(app.game.swings)/10")
            case .beatBest:
                Text("⭐️ \(app.game.stars)   \(app.game.swings)/10   Best \(Int((app.currentPlayer?.bestSpeedMPH ?? 0).rounded())) mph")
            case .free:
                EmptyView()
            }
            if let s = app.gameSummary {
                Text(s).foregroundStyle(.yellow)
            }
            Button(app.game.finished ? "Done" : "End") { app.endGame() }
                .buttonStyle(.bordered).tint(.white)
        }
        .font(.system(size: 15, weight: .bold))
        .padding(8)
        .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Right side

    private var resultPanel: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let hit = app.lastHit {
                HitCard(hit: hit, playerName: app.players.first { $0.id == hit.playerID }?.name)
                HStack(spacing: 6) {
                    Button("▶︎ Replay") { replay = hit }
                        .buttonStyle(.borderedProminent)
                    Button("🦴 Analyze swing") { analyze = hit }
                        .buttonStyle(.borderedProminent).tint(.purple)
                }
                .font(.system(size: 14, weight: .semibold))
            } else {
                Text("Hit a ball to see\nspeed, launch angle,\ndirection and distance")
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 14))
                    .padding(10)
                    .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var wizardPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Setup \(wizardStep + 1)/5").font(.system(size: 13, weight: .bold)).foregroundStyle(.yellow)
                Spacer()
                Button("Close") { showWizard = false }.font(.system(size: 13))
            }
            switch wizardStep {
            case 0:
                Text("Place the tripod").font(.headline)
                GarageDiagram().frame(height: 210)
                Text("• 6–8 ft from the tee, on the side opposite the hitter\n• Lens at about tee height\n• Phone sideways, USB-C port on the right\n• Tee plus 3–4 ft of flight in view\n• Something dark behind the tee\n• Lefty? Hitter and tripod swap sides")
                    .font(.system(size: 13))
            case 1:
                Text("Check the light").font(.headline)
                Text("Light: \(lightShort)").foregroundStyle(lightColor).font(.system(size: 15, weight: .bold))
                Text("Too dark? Add lights or open the garage door, then re-check.").font(.system(size: 13))
                Button("Re-check light") { camera.meterLight() }.buttonStyle(.bordered)
            case 2:
                Text("Set the tee").font(.headline)
                Text("Put a ball on the tee, tap the button, then tap the ball on screen.").font(.system(size: 13))
                Button("Tap the ball now") { settingTee = true }.buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
            case 3:
                Text("Measure the distance").font(.headline)
                Text(camera.teeDistanceInches.map { String(format: "Tee is %.1f ft away", $0 / 12) } ?? "Uses LiDAR for exact speeds. Optional.")
                    .font(.system(size: 13))
                Button(camera.measuringDistance ? "Measuring…" : "Measure with LiDAR") { camera.measureTeeDistance() }
                    .buttonStyle(.bordered)
                    .disabled(camera.measuringDistance)
            default:
                Text("Test swing").font(.headline)
                Text("Wait for green READY, then hit. Check the replay: red circles should follow the ball.")
                    .font(.system(size: 13))
                Text(camera.trackerState.rawValue).foregroundStyle(statusColor).font(.system(size: 15, weight: .bold))
            }
            HStack {
                if wizardStep > 0 { Button("Back") { wizardStep -= 1 }.buttonStyle(.bordered) }
                Spacer()
                if wizardStep < 4 {
                    Button("Next") { wizardStep += 1 }.buttonStyle(.borderedProminent)
                } else {
                    Button("Finish") { showWizard = false }.buttonStyle(.borderedProminent).tint(.green)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(12)
        .frame(width: 300)
        .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Bottom

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button { showWizard = true; wizardStep = 0 } label: { Label("Setup", systemImage: "wand.and.stars") }
                .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
            Button { settingTee.toggle() } label: { Label(settingTee ? "Cancel" : "Set tee", systemImage: "scope") }
                .buttonStyle(.bordered)
            Button { showGames = true } label: { Label("Games", systemImage: "gamecontroller") }
                .buttonStyle(.bordered)
            if app.settings.teamMode && app.players.count > 1 {
                Button { app.nextHitter() } label: { Label("Next", systemImage: "forward") }
                    .buttonStyle(.bordered)
            }
            Spacer()
            if showControls {
                Picker("FPS", selection: Binding(get: { camera.targetFPS }, set: { camera.setFPS($0) })) {
                    ForEach(camera.availableFPS, id: \.self) { Text("\(Int($0))").tag($0) }
                }
                .pickerStyle(.segmented).frame(width: 140)
                Picker("Shutter", selection: Binding(get: { camera.shutterDenominator }, set: { camera.setShutter($0) })) {
                    ForEach(shutterOptions, id: \.self) { Text("1/\(Int($0))").tag($0) }
                }
                .pickerStyle(.segmented).frame(width: 170)
                Button("Focus\(camera.focusLocked ? " 🔒" : "")") { camera.toggleFocusLock() }.buttonStyle(.bordered)
                Toggle("Skeleton", isOn: $camera.poseEnabled).toggleStyle(.button).buttonStyle(.bordered)
            }
            Button { showControls.toggle() } label: { Image(systemName: showControls ? "chevron.right" : "slider.horizontal.3") }
                .buttonStyle(.bordered)
        }
        .tint(.white)
        .font(.system(size: 14, weight: .semibold))
        .padding(8)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Status text

    private var lightShort: String {
        if camera.lightTooDark { return "Too dark" }
        if camera.isoRatio > 0.6 { return "Dim" }
        return "Light OK"
    }
    private var lightColor: Color {
        if camera.lightTooDark { return .red }
        if camera.isoRatio > 0.6 { return .yellow }
        return .green
    }
    private var thermalText: String {
        switch camera.thermal {
        case .nominal: return "Cool"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Too hot"
        @unknown default: return "?"
        }
    }
    private var thermalColor: Color {
        switch camera.thermal {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        default: return .red
        }
    }
}

/// The numbers for one hit.
struct HitCard: View {
    let hit: StoredHit
    var playerName: String?
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 4) {
            HStack(spacing: 6) {
                Text(hit.outcome.icon)
                Text(hit.outcome.rawValue)
                if let n = playerName { Text("· \(n)").foregroundStyle(.white.opacity(0.7)) }
            }
            .font(.system(size: compact ? 13 : 15, weight: .bold))
            Text(hit.outcome == .dribbler ? "Dribbler" : "\(Int(hit.speedMPH.rounded())) mph")
                .font(.system(size: compact ? 24 : 40, weight: .heavy))
            HStack(spacing: 14) {
                stat("Launch", "\(Int(hit.launchDeg.rounded()))°")
                stat("Direction", directionText)
                stat("Distance", "\(Int(hit.carryFt.rounded())) ft")
            }
        }
        .foregroundStyle(.white)
        .padding(compact ? 8 : 12)
        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
    }

    private var directionText: String {
        let a = Int(abs(hit.fieldAngleDeg).rounded())
        if hit.fieldAngleDeg < -12 { return "Left \(a)°" }
        if hit.fieldAngleDeg > 12 { return "Right \(a)°" }
        return "Center"
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            Text(value).font(.system(size: compact ? 14 : 18, weight: .bold))
        }
    }
}

/// Pick a game.
struct GamePicker: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(GameMode.allCases) { m in
                    Button {
                        app.startGame(m)
                        dismiss()
                    } label: {
                        HStack(spacing: 14) {
                            Text(m.icon).font(.system(size: 36))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.rawValue).font(.headline)
                                Text(m.blurb).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Games")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
