import SwiftUI

/// First-launch guide: what you need, garage layout, permissions, players, how it works.
/// Ends by opening the Setup wizard on the Hit screen. Re-open any time from Settings.
struct OnboardingView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var newName = ""
    @State private var newEmoji = "⚾️"

    private let lastPage = 6

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.03, green: 0.09, blue: 0.20), Color(red: 0.11, green: 0.25, blue: 0.48)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                HStack {
                    Text("Step \(page + 1) of \(lastPage + 1)").font(.caption).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    if page < lastPage { Button("Skip guide") { finish(startSetup: false) }.font(.subheadline) }
                }
                Group {
                    switch page {
                    case 0: welcome
                    case 1: needs
                    case 2: layout
                    case 3: permissions
                    case 4: players
                    case 5: howItWorks
                    default: ready
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    if page > 0 { Button("Back") { withAnimation { page -= 1 } }.buttonStyle(.bordered) }
                    Spacer()
                    if page < lastPage {
                        Button("Next") { withAnimation { page += 1 } }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding(20)
            .foregroundStyle(.white)
            .tint(.yellow)
        }
    }

    private func finish(startSetup: Bool) {
        app.settings.hasOnboarded = true
        app.startWizard = startSetup
        dismiss()
    }

    // MARK: Pages

    private var welcome: some View {
        HStack(spacing: 30) {
            Image("Logo")
                .resizable()
                .frame(width: 190, height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 42))
                .shadow(radius: 12)
            VStack(alignment: .leading, spacing: 12) {
                Text("MAG Batting Simulator").font(.system(size: 36, weight: .black))
                Text("Hit off a tee into a net. Your iPhone measures every swing and sends the ball flying into a Smoky Mountain ballpark.")
                    .font(.title3)
                Text("This guide takes about 5 minutes.").foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    private var needs: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What you need").font(.system(size: 30, weight: .heavy))
            HStack(alignment: .top, spacing: 30) {
                VStack(alignment: .leading, spacing: 10) {
                    item("iphone", "This iPhone on a tripod", "Sideways, USB-C port on the right")
                    item("figure.baseball", "A tee, 10 ft from the net or screen", "")
                    item("rectangle.fill", "Something dark behind the tee", "Blanket or tarp, so the ball stands out")
                }
                VStack(alignment: .leading, spacing: 10) {
                    item("lightbulb.max", "Bright light", "Shop lights or an open garage door")
                    item("baseball", "Baseballs", "Optic-yellow balls track best")
                    item("tv", "Optional: projector or TV", "USB-C to HDMI adapter (with charging) + HDMI cable")
                }
            }
        }
    }

    private var layout: some View {
        HStack(spacing: 20) {
            GarageDiagram()
                .frame(maxWidth: 420, maxHeight: .infinity)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 10) {
                Text("Set up the garage").font(.system(size: 28, weight: .heavy))
                bullet("Tee 10 ft from the screen.")
                bullet("Tripod 6–8 ft from the tee, on the side opposite the hitter, so the camera faces the hitter.")
                bullet("Lens at about tee height, aimed at the tee with 3–4 ft of the ball's path in view.")
                bullet("Dark backdrop behind the tee (on the hitter's side).")
                bullet("Lefty up? Move the tripod to the other side. The app figures out which side automatically.")
            }
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("iPhone will ask for permission").font(.system(size: 28, weight: .heavy))
            Text("Tap Allow so everything works:").font(.title3)
            item("camera", "Camera", "Tracks the ball and the swing. Video stays on this phone.")
            item("mic", "Microphone", "Hears the crack of the bat to confirm real hits.")
            item("photo", "Photos (only if you save a clip)", "Saves slow-motion swings to your camera roll.")
            Text("Changed your mind later? iPhone Settings → MAG Batting Simulator.")
                .font(.footnote).foregroundStyle(.white.opacity(0.7))
        }
    }

    private var players: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Add your hitters").font(.system(size: 28, weight: .heavy))
                Text("Add birthdays and photos later in the Players tab. Birthdays set the USSSA fence distances.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                HStack {
                    Menu(newEmoji) {
                        ForEach(Palette.emojis, id: \.self) { e in Button(e) { newEmoji = e } }
                    }
                    .font(.system(size: 30))
                    TextField("Name", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .foregroundStyle(.black)
                        .frame(maxWidth: 240)
                        .onSubmit(addPlayer)
                    Button("Add", action: addPlayer)
                        .buttonStyle(.borderedProminent)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(app.players) { p in
                    Text("\(p.emoji)  \(p.name)").font(.title3.bold())
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(p.color.opacity(0.8), in: Capsule())
                }
                if app.players.isEmpty { Text("No hitters yet").foregroundStyle(.white.opacity(0.6)) }
            }
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How it works").font(.system(size: 28, weight: .heavy))
            HStack(alignment: .top, spacing: 30) {
                VStack(alignment: .leading, spacing: 10) {
                    item("1.circle.fill", "Ball on the tee", "Status turns green: READY")
                    item("2.circle.fill", "Swing!", "No buttons between swings")
                    item("3.circle.fill", "Watch it fly", "Speed, launch angle, direction, distance")
                    item("4.circle.fill", "Replay and Analyze", "Slow motion, skeleton and swing tips")
                }
                VStack(alignment: .leading, spacing: 10) {
                    item("gamecontroller", "Games", "Home Run Derby, Target Zones, Beat Your Best")
                    item("person.3", "Team mode", "Rotates hitters automatically (Settings)")
                    item("sportscourt", "Field tab", "The ballpark on the phone; plug in HDMI for the big screen")
                    item("chart.xyaxis.line", "Progress", "Charts, spray chart, badges")
                }
            }
        }
    }

    private var ready: some View {
        VStack(spacing: 16) {
            Text("Last step: the Setup wizard").font(.system(size: 30, weight: .heavy))
            Text("With the tripod in place, it checks the light, finds the ball on the tee, and measures the distance.")
                .multilineTextAlignment(.center).font(.title3)
            Button {
                finish(startSetup: true)
            } label: {
                Label("Start Setup", systemImage: "wand.and.stars").font(.title2.bold()).padding(.horizontal, 20).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(.black)
            Button("I'll do it later") { finish(startSetup: false) }
        }
    }

    // MARK: Pieces

    private func addPlayer() {
        let n = newName.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        app.savePlayer(Player(name: n, emoji: newEmoji, colorIndex: app.players.count))
        newName = ""
        newEmoji = Palette.emojis.randomElement() ?? "⚾️"
    }

    private func item(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 22)).frame(width: 30).foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.75)) }
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•").bold().foregroundStyle(.yellow)
            Text(text).font(.subheadline)
        }
    }
}

/// Top-down garage layout: tee, net, hitter, tripod, backdrop (right-handed hitter shown).
struct GarageDiagram: View {
    var body: some View {
        Canvas { ctx, size in
            // Feet → points. x: along the ball's path (tee at 0, screen at 10). y: across (hitter side up).
            let s = min(size.width / 15, size.height / 14.5)
            let ox = size.width / 2 - 4.5 * s, oy = size.height / 2 - 1.1 * s
            func P(_ fx: Double, _ fy: Double) -> CGPoint { CGPoint(x: ox + CGFloat(fx) * s, y: oy + CGFloat(fy) * s) }
            let fsz = max(9, min(13, s * 0.95))
            let k = s / 14                                   // shape scale (1 at a roomy size)
            func label(_ t: String, _ p: CGPoint, _ anchor: UnitPoint = .center, color: Color = .white) {
                ctx.draw(Text(t).font(.system(size: fsz, weight: .semibold)).foregroundColor(color), at: p, anchor: anchor)
            }

            // Backdrop behind the tee, hitter's side.
            let bd = CGRect(x: P(-2.5, -4.9).x, y: P(-2.5, -4.9).y, width: 5 * s, height: 0.8 * s)
            ctx.fill(Path(roundedRect: bd, cornerRadius: 3), with: .color(Color(white: 0.15)))
            ctx.stroke(Path(roundedRect: bd, cornerRadius: 3), with: .color(.white.opacity(0.4)), lineWidth: 1)
            label("Dark backdrop", P(0, -4.5))

            // Screen / net.
            var scr = Path()
            scr.move(to: P(10, -4)); scr.addLine(to: P(10, 4))
            ctx.stroke(scr, with: .color(.white), lineWidth: max(3, 6 * k))
            label("Screen / net", P(10, -4.6))

            // Ball path.
            var fl = Path()
            fl.move(to: P(0.6, 0)); fl.addLine(to: P(9.6, 0))
            ctx.stroke(fl, with: .color(.yellow), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            label("10 ft", P(5.5, -0.7), color: .yellow)

            // Tee.
            let tee = P(0, 0)
            let tr = 0.45 * s
            ctx.fill(Path(ellipseIn: CGRect(x: tee.x - tr, y: tee.y - tr, width: 2 * tr, height: 2 * tr)), with: .color(.white))
            label("Tee", P(-0.8, 0), .trailing)

            // Hitter (righty) on the far side.
            let h = P(0, -2.6)
            let hr = 0.85 * s
            ctx.fill(Path(ellipseIn: CGRect(x: h.x - hr, y: h.y - hr, width: 2 * hr, height: 2 * hr)), with: .color(.blue))
            var bat = Path()
            bat.move(to: CGPoint(x: h.x + 0.4 * s, y: h.y + 0.3 * s)); bat.addLine(to: CGPoint(x: h.x - 1.9 * s, y: h.y + 1.5 * s))
            ctx.stroke(bat, with: .color(.brown), style: StrokeStyle(lineWidth: max(3, 5 * k), lineCap: .round))
            label("Hitter", CGPoint(x: h.x + hr + 6, y: h.y), .leading)

            // Tripod opposite the hitter, facing the tee.
            let t = P(0, 7)
            let ts = 0.8 * s
            var tri = Path()
            tri.move(to: CGPoint(x: t.x, y: t.y - ts))
            tri.addLine(to: CGPoint(x: t.x - ts * 0.9, y: t.y + ts * 0.7))
            tri.addLine(to: CGPoint(x: t.x + ts * 0.9, y: t.y + ts * 0.7))
            tri.closeSubpath()
            ctx.fill(tri, with: .color(.orange))
            label("iPhone on tripod", CGPoint(x: t.x + ts + 6, y: t.y), .leading)
            var dim = Path()
            dim.move(to: P(0, 0.7)); dim.addLine(to: P(0, 6.0))
            ctx.stroke(dim, with: .color(.orange.opacity(0.8)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            label("6–8 ft", P(0.4, 3.4), .leading, color: .orange)
            // View cone.
            var cone = Path()
            cone.move(to: CGPoint(x: t.x, y: t.y - ts))
            cone.addLine(to: P(-2.2, 0.9))
            cone.move(to: CGPoint(x: t.x, y: t.y - ts))
            cone.addLine(to: P(4.5, 0.9))
            ctx.stroke(cone, with: .color(.orange.opacity(0.45)), lineWidth: 1)
        }
    }
}
