import SwiftUI
import Charts

/// Progress per kid: speed over time, spray chart, records, badges, recent hits and sessions.
struct ProgressScreen: View {
    @EnvironmentObject var app: AppModel
    @State private var playerID: UUID?
    @State private var replay: StoredHit?
    @State private var showSummary = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("Player", selection: $playerID) {
                        ForEach(app.players) { p in Text("\(p.emoji) \(p.name)").tag(Optional(p.id)) }
                    }
                    .pickerStyle(.segmented)

                    let mine = app.hits.filter { $0.playerID == playerID && $0.outcome != .foul }
                    if mine.isEmpty {
                        Text("No hits yet for this player.").foregroundStyle(.secondary)
                    } else {
                        HStack(alignment: .top, spacing: 16) {
                            records(mine)
                            sprayChart(mine)
                        }
                        speedChart(mine)
                        badges
                        recent(mine)
                    }
                }
                .padding()
            }
            .navigationTitle("Progress")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("End session & summary") { showSummary = true }
                }
            }
            .onAppear { if playerID == nil { playerID = app.currentPlayerID ?? app.players.first?.id } }
            .fullScreenCover(item: $replay) { h in ReplayView(hit: h, startWithAnalysis: false) }
            .sheet(isPresented: $showSummary) { SessionSummary() }
        }
    }

    private func records(_ hits: [StoredHit]) -> some View {
        let best = hits.map(\.speedMPH).max() ?? 0
        let far = hits.map(\.carryFt).max() ?? 0
        let avg = hits.suffix(20).map(\.speedMPH).reduce(0, +) / Double(max(1, min(20, hits.count)))
        let hr = hits.filter { $0.outcome == .homeRun }.count
        return VStack(alignment: .leading, spacing: 8) {
            Text("Records").font(.headline)
            recordRow("Fastest", "\(Int(best.rounded())) mph")
            recordRow("Farthest", "\(Int(far.rounded())) ft")
            recordRow("Avg (last 20)", "\(Int(avg.rounded())) mph")
            recordRow("Home runs", "\(hr)")
            recordRow("Total hits", "\(hits.count)")
        }
        .padding()
        .frame(width: 230, alignment: .leading)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private func recordRow(_ a: String, _ b: String) -> some View {
        HStack { Text(a).foregroundStyle(.secondary); Spacer(); Text(b).bold() }
    }

    /// Where the hits land, on a field shaped like this kid's park.
    private func sprayChart(_ hits: [StoredHit]) -> some View {
        let div = app.players.first { $0.id == playerID }?.division ?? .u6
        return VStack(alignment: .leading) {
            Text("Spray chart").font(.headline)
            Canvas { ctx, size in
                let maxD = div.fenceCenterFt * 1.1
                let scale = min(size.width / (2 * maxD * 0.75), size.height / maxD)
                let home = CGPoint(x: size.width / 2, y: size.height - 6)
                func pt(_ angle: Double, _ d: Double) -> CGPoint {
                    let a = angle * .pi / 180
                    return CGPoint(x: home.x + CGFloat(d * sin(a) * scale), y: home.y - CGFloat(d * cos(a) * scale))
                }
                var fan = Path()
                fan.move(to: home)
                var a = -45.0
                while a <= 45 { fan.addLine(to: pt(a, div.fenceDistance(atAngle: a))); a += 3 }
                fan.closeSubpath()
                ctx.fill(fan, with: .color(.green.opacity(0.35)))
                ctx.stroke(fan, with: .color(.white.opacity(0.6)), lineWidth: 1)
                var infield = Path()
                let b = div.basePathFt / 2.0.squareRoot()
                infield.move(to: home)
                infield.addLine(to: pt(45, div.basePathFt))
                infield.addLine(to: pt(0, 2 * b))
                infield.addLine(to: pt(-45, div.basePathFt))
                infield.closeSubpath()
                ctx.fill(infield, with: .color(.brown.opacity(0.5)))
                for h in hits.suffix(150) {
                    let p = pt(h.fieldAngleDeg, h.carryFt)
                    let color: Color = h.outcome == .homeRun ? .yellow : (h.outcome == .lineDrive ? .orange : .white)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(color))
                }
            }
            .frame(height: 220)
            HStack(spacing: 12) {
                Label("Home run", systemImage: "circle.fill").foregroundStyle(.yellow)
                Label("Line drive", systemImage: "circle.fill").foregroundStyle(.orange)
                Label("Other", systemImage: "circle.fill").foregroundStyle(.white)
            }
            .font(.caption)
        }
        .padding()
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private struct DayStat: Identifiable {
        let id = UUID()
        let day: Date
        let avg: Double
        let best: Double
    }

    private func speedChart(_ hits: [StoredHit]) -> some View {
        let cal = Calendar.current
        let groups = Dictionary(grouping: hits) { cal.startOfDay(for: $0.date) }
        let stats = groups.map { day, hs in
            DayStat(day: day, avg: hs.map(\.speedMPH).reduce(0, +) / Double(hs.count), best: hs.map(\.speedMPH).max() ?? 0)
        }.sorted { $0.day < $1.day }
        return VStack(alignment: .leading) {
            Text("Exit speed by day").font(.headline)
            Chart {
                ForEach(stats) { s in
                    LineMark(x: .value("Day", s.day, unit: .day), y: .value("mph", s.best))
                        .foregroundStyle(by: .value("Series", "Best"))
                        .symbol(by: .value("Series", "Best"))
                    LineMark(x: .value("Day", s.day, unit: .day), y: .value("mph", s.avg))
                        .foregroundStyle(by: .value("Series", "Average"))
                        .symbol(by: .value("Series", "Average"))
                }
            }
            .chartYAxisLabel("mph")
            .frame(height: 200)
        }
        .padding()
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private var badges: some View {
        let p = app.players.first { $0.id == playerID }
        return VStack(alignment: .leading) {
            Text("Badges").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))], spacing: 10) {
                ForEach(BadgeInfo.all) { b in
                    let have = p?.badges[b.id] != nil
                    VStack(spacing: 2) {
                        Text(b.icon).font(.system(size: 30)).opacity(have ? 1 : 0.25)
                        Text(b.title).font(.caption.bold())
                        Text(b.detail).font(.system(size: 9)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, minHeight: 90)
                    .background(have ? Color.purple.opacity(0.45) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .padding()
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private func recent(_ hits: [StoredHit]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent hits").font(.headline)
            ForEach(hits.suffix(25).reversed()) { h in
                Button {
                    replay = h
                } label: {
                    HStack {
                        Text(h.outcome.icon)
                        Text("\(Int(h.speedMPH.rounded())) mph").bold().frame(width: 70, alignment: .leading)
                        Text("\(Int(h.launchDeg.rounded()))°").frame(width: 45, alignment: .leading)
                        Text("\(Int(h.carryFt.rounded())) ft").frame(width: 60, alignment: .leading)
                        Text(h.outcome.rawValue).foregroundStyle(.secondary)
                        Spacer()
                        Text(h.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        Image(systemName: h.clipFile != nil ? "play.circle" : "minus.circle").foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.white)
                }
                .disabled(h.clipFile == nil && app.lastClip?.hitID != h.id)
                Divider()
            }
        }
        .padding()
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// End-of-session wrap-up for every kid who hit.
struct SessionSummary: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let hits = app.sessionHits(app.session.id)
            List {
                if hits.isEmpty { Text("No hits this session yet.") }
                ForEach(app.players) { p in
                    let mine = hits.filter { $0.playerID == p.id && $0.outcome != .foul }
                    if !mine.isEmpty {
                        Section("\(p.emoji) \(p.name)") {
                            row("Hits", "\(mine.count)")
                            row("Fastest", "\(Int((mine.map(\.speedMPH).max() ?? 0).rounded())) mph")
                            row("Average", "\(Int((mine.map(\.speedMPH).reduce(0, +) / Double(mine.count)).rounded())) mph")
                            row("Farthest", "\(Int((mine.map(\.carryFt).max() ?? 0).rounded())) ft")
                            row("Home runs", "\(mine.filter { $0.outcome == .homeRun }.count)")
                            let newBadges = p.badges.filter { $0.value >= app.session.start }.keys.compactMap { BadgeInfo.info($0) }
                            if !newBadges.isEmpty {
                                row("New badges", newBadges.map { "\($0.icon) \($0.title)" }.joined(separator: ", "))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Session summary")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("End session") {
                        app.endSession()
                        dismiss()
                    }
                }
            }
        }
    }

    private func row(_ a: String, _ b: String) -> some View {
        HStack { Text(a); Spacer(); Text(b).bold() }
    }
}
