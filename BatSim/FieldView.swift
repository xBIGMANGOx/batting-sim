import SwiftUI
import SceneKit

/// Shows the shared ballpark scene. Only one of these is on screen at a time
/// (the TV when connected, otherwise the phone's Field tab).
struct SceneKitView: UIViewRepresentable {
    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.scene = FieldScene.shared.scene
        v.pointOfView = FieldScene.shared.cameraNode
        v.antialiasingMode = .multisampling4X
        v.preferredFramesPerSecond = 60
        v.rendersContinuously = true
        v.isPlaying = true
        v.backgroundColor = .black
        return v
    }
    func updateUIView(_ uiView: SCNView, context: Context) {}
}

/// Big, kid-friendly info over the ballpark.
struct FieldHUD: View {
    @EnvironmentObject var app: AppModel
    var big: Bool

    var body: some View {
        VStack {
            HStack(alignment: .top) {
                if let p = app.currentPlayer {
                    HStack(spacing: 10) {
                        avatar(p)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("NOW BATTING").font(.system(size: big ? 16 : 11, weight: .heavy)).foregroundStyle(.yellow)
                            Text(p.name).font(.system(size: big ? 40 : 24, weight: .black))
                            Text("\(p.division.rawValue) · fences \(Int(p.division.fenceLinesFt))/\(Int(p.division.fenceCenterFt)) ft")
                                .font(.system(size: big ? 14 : 10, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(big ? 14 : 8)
                    .background(p.color.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
                }
                Spacer()
                gameBox
            }
            Spacer()
            if let h = app.lastHit {
                HStack(spacing: big ? 30 : 16) {
                    Text(h.outcome.icon).font(.system(size: big ? 64 : 34))
                    statBig("SPEED", "\(Int(h.speedMPH.rounded()))", "mph")
                    statBig("LAUNCH", "\(Int(h.launchDeg.rounded()))°", "")
                    statBig("DISTANCE", "\(Int(h.carryFt.rounded()))", "ft")
                    Text(h.outcome.rawValue.uppercased())
                        .font(.system(size: big ? 34 : 18, weight: .black))
                        .foregroundStyle(.yellow)
                }
                .padding(.horizontal, big ? 30 : 14).padding(.vertical, big ? 14 : 8)
                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .foregroundStyle(.white)
        .padding(big ? 30 : 12)
    }

    @ViewBuilder private func avatar(_ p: Player) -> some View {
        let size: CGFloat = big ? 90 : 50
        if let d = p.photo, let ui = UIImage(data: d) {
            Image(uiImage: ui).resizable().scaledToFill()
                .frame(width: size, height: size).clipShape(Circle())
                .overlay(Circle().stroke(.white, lineWidth: 3))
        } else {
            Text(p.emoji).font(.system(size: size * 0.8))
        }
    }

    @ViewBuilder private var gameBox: some View {
        if app.game.mode != .free {
            VStack(alignment: .trailing, spacing: 2) {
                Text(app.game.mode.rawValue.uppercased()).font(.system(size: big ? 18 : 11, weight: .heavy)).foregroundStyle(.yellow)
                switch app.game.mode {
                case .derby:
                    Text("💥 \(app.game.homeRuns)").font(.system(size: big ? 48 : 26, weight: .black))
                    Text("OUTS \(app.game.outs) / \(app.settings.derbyOuts)").font(.system(size: big ? 20 : 12, weight: .bold))
                case .targets:
                    Text("🎯 \(app.game.target.rawValue)").font(.system(size: big ? 30 : 16, weight: .black))
                    Text("\(app.game.points) PTS · \(app.game.swings)/10").font(.system(size: big ? 20 : 12, weight: .bold))
                case .beatBest:
                    Text(String(repeating: "⭐️", count: min(app.game.stars, 10))).font(.system(size: big ? 30 : 16))
                    Text("BEST \(Int((app.currentPlayer?.bestSpeedMPH ?? 0).rounded())) MPH · \(app.game.swings)/10")
                        .font(.system(size: big ? 20 : 12, weight: .bold))
                case .free:
                    EmptyView()
                }
                if let s = app.gameSummary {
                    Text(s).font(.system(size: big ? 24 : 14, weight: .heavy)).foregroundStyle(.yellow)
                }
            }
            .padding(big ? 14 : 8)
            .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func statBig(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(spacing: 0) {
            Text(label).font(.system(size: big ? 14 : 9, weight: .heavy)).foregroundStyle(.white.opacity(0.7))
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: big ? 56 : 30, weight: .black))
                Text(unit).font(.system(size: big ? 20 : 12, weight: .bold))
            }
        }
    }
}

/// What the HDMI / AirPlay screen shows.
struct TVRootView: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        ZStack {
            SceneKitView()
            FieldHUD(big: true)
            BannerOverlay().scaleEffect(1.6)
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}

/// The phone's Field tab: the ballpark when no TV is connected.
struct FieldScreen: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        ZStack {
            if app.externalConnected {
                VStack(spacing: 10) {
                    Image(systemName: "tv").font(.system(size: 50))
                    Text("The ballpark is showing on the big screen.")
                    Text("Go back to Hit to keep swinging.").foregroundStyle(.secondary)
                }
            } else {
                SceneKitView().ignoresSafeArea()
                FieldHUD(big: false)
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Text("Plug in HDMI to put this on the projector")
                            .font(.caption)
                            .padding(6)
                            .background(Color.black.opacity(0.5), in: Capsule())
                    }
                }
                .padding(8)
            }
        }
    }
}
