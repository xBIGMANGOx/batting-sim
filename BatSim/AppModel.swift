import Foundation
import SwiftUI
import Combine

/// The app's brain: players, hits, games, badges, the announcer, and the field.
/// Lives on the main thread. Shared by the phone screen and the HDMI screen.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let camera = CameraManager()
    let audio = AudioManager.shared
    var field: FieldScene { FieldScene.shared }     // built on first use, not at launch

    @Published var players: [Player] = []
    @Published var hits: [StoredHit] = []                 // oldest first
    @Published var sessions: [PracticeSession] = []
    @Published var session = PracticeSession()
    @Published var settings = AppSettings() {
        didSet { applySettings(); Store.save(settings, "settings.json") }
    }
    @Published var currentPlayerID: UUID? {
        didSet { turnSwings = 0; refreshField() }
    }
    @Published var game = GameState()
    @Published var lastHit: StoredHit?
    @Published var banner: String?                        // big text on both screens
    @Published var newBadges: [BadgeInfo] = []
    @Published var externalConnected = false
    @Published var turnSwings = 0
    @Published var gameSummary: String?
    @Published var micReady = false
    /// Set by the first-launch guide so the Hit screen opens the Setup wizard.
    @Published var startWizard = false

    /// The latest hit's frames, kept in memory for an instant replay.
    var lastClip: (hitID: UUID, clip: ClipFrames)?

    private var bannerToken = 0

    private init() {
        players = Store.load([Player].self, "players.json") ?? []
        hits = Store.load([StoredHit].self, "hits.json") ?? []
        sessions = Store.load([PracticeSession].self, "sessions.json") ?? []
        settings = Store.load(AppSettings.self, "settings.json") ?? AppSettings()
        currentPlayerID = players.first?.id

        camera.onTrackedHit = { [weak self] th in self?.handle(th) }
        audio.onCrack = { [weak self] t in self?.camera.crackHeard(at: t) }
    }

    private var servicesStarted = false

    /// Called once the first screen is up: microphone, sounds, and the 3D ballpark.
    func startServices() {
        guard !servicesStarted else { return }
        servicesStarted = true
        audio.start { [weak self] granted in
            guard let self else { return }
            self.micReady = granted
            self.camera.setRequireSound(granted && self.settings.useSoundForContact)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refreshField() }
    }

    // MARK: - Players

    var currentPlayer: Player? {
        guard let id = currentPlayerID else { return nil }
        return players.first { $0.id == id }
    }

    var currentDivision: Division { currentPlayer?.division ?? .u6 }

    func savePlayer(_ p: Player) {
        if let i = players.firstIndex(where: { $0.id == p.id }) { players[i] = p } else { players.append(p) }
        if currentPlayerID == nil { currentPlayerID = p.id }
        Store.save(players, "players.json")
        refreshField()
    }

    func deletePlayer(_ p: Player) {
        players.removeAll { $0.id == p.id }
        if currentPlayerID == p.id { currentPlayerID = players.first?.id }
        Store.save(players, "players.json")
    }

    func select(_ p: Player) {
        currentPlayerID = p.id
        if settings.announcer { audio.say("Now batting, \(p.name)!") }
    }

    func nextHitter() {
        guard !players.isEmpty else { return }
        let i = players.firstIndex { $0.id == currentPlayerID } ?? -1
        let next = players[(i + 1) % players.count]
        select(next)
        flash("Now batting: \(next.emoji) \(next.name)")
    }

    func hits(for playerID: UUID?) -> [StoredHit] { hits.filter { $0.playerID == playerID } }

    // MARK: - Settings / field

    private func applySettings() {
        camera.setRequireSound(micReady && settings.useSoundForContact)
        refreshField()
    }

    func refreshField() {
        field.configure(division: currentDivision, timeOfDay: settings.timeOfDay, parkName: settings.parkName)
    }

    // MARK: - A new hit

    private func handle(_ th: TrackedHit) {
        guard let launch = HitMath.solve(points: th.points, focal: th.focalPx,
                                         cx: Double(th.imageWidth) / 2, cy: Double(th.imageHeight) / 2,
                                         teeRadiusPx: th.teeRadiusPx, teeDistanceInches: th.teeDistanceInches) else {
            camera.show("Couldn't measure that one cleanly")
            return
        }
        let player = currentPlayer
        let flight = FlightPhysics.simulate(launch, division: currentDivision)

        var hit = StoredHit(playerID: player?.id, sessionID: session.id,
                            speedMPH: launch.speedMPH, launchDeg: launch.launchDeg,
                            fieldAngleDeg: launch.fieldAngleDeg,
                            carryFt: flight.carryFt, totalFt: flight.totalFt,
                            outcome: flight.outcome, rightHanded: launch.rightHanded)
        hit.trackPoints = th.points.map { StoredPoint(x: $0.x, y: $0.y, r: $0.r, t: $0.t) }
        hit.clipFrameTimes = th.frameTimes
        hit.clipStartTime = th.frameTimes.first ?? 0
        hits.append(hit)
        lastHit = hit
        lastClip = (hit.id, ClipFrames(width: th.imageWidth, height: th.imageHeight, frames: th.frames))

        let hitID = hit.id
        ClipStore.write(frames: th.frames, width: th.imageWidth, height: th.imageHeight) { [weak self] name in
            DispatchQueue.main.async {
                guard let self, let name, let i = self.hits.firstIndex(where: { $0.id == hitID }) else { return }
                self.hits[i].clipFile = name
                if self.lastHit?.id == hitID { self.lastHit?.clipFile = name }
                Store.pruneClips(hits: &self.hits)
                Store.save(self.hits, "hits.json")
            }
        }

        // Personal records (before the game uses the old best).
        let oldBest = player?.bestSpeedMPH ?? 0
        var newBest = false
        if let p = player, let i = players.firstIndex(where: { $0.id == p.id }), hit.outcome != .foul {
            if hit.speedMPH > players[i].bestSpeedMPH {
                newBest = players[i].bestSpeedMPH > 0
                players[i].bestSpeedMPH = hit.speedMPH
            }
            if hit.carryFt > players[i].bestDistanceFt { players[i].bestDistanceFt = hit.carryFt }
        }

        let earned = checkBadges(after: hit)
        updateGame(with: hit, oldBest: oldBest)

        // Field and scoreboard.
        let name = player?.name.uppercased() ?? "BATTER"
        field.updateScoreboard(lines: [name, "\(Int(hit.speedMPH.rounded())) MPH",
                                       "\(Int(hit.carryFt.rounded())) FT \(hit.outcome.rawValue.uppercased())"])
        field.play(flight)

        // Sound.
        announce(hit, newBest: newBest, badges: earned, player: player)

        // Team mode: rotate hitters.
        turnSwings += 1
        if settings.teamMode && turnSwings >= settings.swingsPerTurn && players.count > 1 && !game.finished {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.nextHitter() }
        }

        Store.save(players, "players.json")
        Store.save(hits, "hits.json")
    }

    // MARK: - Announcer and crowd

    private func announce(_ hit: StoredHit, newBest: Bool, badges: [BadgeInfo], player: Player?) {
        let name = player?.name ?? "the batter"
        let mph = Int(hit.speedMPH.rounded())
        var line: String
        var cheer = 0.4
        switch hit.outcome {
        case .homeRun:
            line = "Back, back, back... it's gone! A home run for \(name)!"
            cheer = 1
        case .offWall:
            line = "Off the wall! What a shot by \(name)!"
            cheer = 0.8
        case .lineDrive:
            line = "Line drive to \(hit.directionWord) field! Base hit!"
            cheer = 0.6
        case .flyBall:
            line = "Fly ball to \(hit.directionWord) field, \(Int(hit.carryFt.rounded())) feet!"
            cheer = 0.5
        case .groundBall:
            line = "Ground ball to \(hit.directionWord)!"
            cheer = 0.35
        case .popUp:
            line = "Pop up, way up there!"
            cheer = 0.3
        case .foul:
            line = "Foul ball."
            cheer = 0
        case .dribbler:
            line = "Little dribbler. Keep swinging!"
            cheer = 0
        }
        if hit.outcome != .dribbler { line += " \(mph) miles per hour." }
        if newBest { line += " That's a new personal best!" }
        for b in badges { line += " Badge earned: \(b.title)!" }

        if settings.crowd {
            if hit.outcome == .foul { audio.groan() } else if cheer > 0 { audio.cheer(intensity: cheer) }
            if !badges.isEmpty { audio.chime() }
        }
        if settings.announcer { audio.say(line) }

        if hit.outcome == .homeRun { flash("💥 HOME RUN! 💥") }
        else if newBest { flash("⭐️ NEW PERSONAL BEST ⭐️") }
        if !badges.isEmpty { newBadges = badges }
    }

    func flash(_ text: String) {
        banner = text
        bannerToken += 1
        let token = bannerToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if self.bannerToken == token { self.banner = nil }
        }
    }

    // MARK: - Badges

    @discardableResult
    private func award(_ id: String, to playerID: UUID) -> BadgeInfo? {
        guard let i = players.firstIndex(where: { $0.id == playerID }),
              players[i].badges[id] == nil, let info = BadgeInfo.info(id) else { return nil }
        players[i].badges[id] = Date()
        return info
    }

    private func checkBadges(after hit: StoredHit) -> [BadgeInfo] {
        guard let pid = hit.playerID else { return [] }
        let mine = hits(for: pid).filter { $0.outcome != .foul }
        var out: [BadgeInfo] = []
        func give(_ id: String) { if let b = award(id, to: pid) { out.append(b) } }

        if mine.count >= 1 { give("firstHit") }
        for (mph, id) in [(15.0, "mph15"), (25, "mph25"), (35, "mph35"), (45, "mph45"), (55, "mph55")] where hit.speedMPH >= mph {
            give(id)
        }
        if hit.outcome == .homeRun { give("firstHR") }
        let sessionHits = mine.filter { $0.sessionID == session.id }
        if sessionHits.filter({ $0.outcome == .homeRun }).count >= 3 { give("hatTrick") }
        if mine.filter({ $0.outcome == .lineDrive }).count >= 10 { give("liner10") }
        if mine.count >= 50 { give("hits50") }
        if mine.count >= 200 { give("hits200") }
        let fair = sessionHits.filter { $0.outcome != .dribbler }
        if fair.contains(where: { $0.fieldAngleDeg < -15 }) && fair.contains(where: { abs($0.fieldAngleDeg) <= 15 })
            && fair.contains(where: { $0.fieldAngleDeg > 15 }) { give("sprayChart") }
        return out
    }

    // MARK: - Games

    func startGame(_ mode: GameMode) {
        var g = GameState()
        g.mode = mode
        if mode == .targets { g.target = TargetZone.allCases.randomElement() ?? .center }
        game = g
        gameSummary = nil
        field.setTarget(mode == .targets ? g.target : nil)
        guard settings.announcer else { return }
        switch mode {
        case .free: audio.say("Free hitting. Let's go!")
        case .derby: audio.say("Home Run Derby! You get \(settings.derbyOuts) outs. Swing for the fences!")
        case .targets: audio.say("Target zones! First target: \(g.target.rawValue).")
        case .beatBest:
            let best = Int((currentPlayer?.bestSpeedMPH ?? 0).rounded())
            audio.say(best > 0 ? "Beat your best! Your record is \(best) miles per hour." : "Beat your best! Set your first record.")
        }
    }

    func endGame() {
        game = GameState()
        field.setTarget(nil)
        gameSummary = nil
    }

    private func updateGame(with hit: StoredHit, oldBest: Double) {
        guard game.mode != .free, !game.finished else { return }
        game.swings += 1
        switch game.mode {
        case .free:
            break
        case .derby:
            if hit.outcome == .homeRun { game.homeRuns += 1 } else { game.outs += 1 }
            if game.outs >= settings.derbyOuts { finishGame() }
        case .targets:
            if game.target.matches(hit) {
                game.points += 1
                if settings.announcer { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.audio.say("Bullseye!") } }
            }
            if game.swings >= game.maxSwings {
                finishGame()
            } else {
                game.target = TargetZone.allCases.randomElement() ?? .center
                field.setTarget(game.target)
                let t = game.target.rawValue
                if settings.announcer { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.audio.say("Next target: \(t).") } }
            }
        case .beatBest:
            if oldBest <= 0 || hit.speedMPH >= oldBest * 0.9 { game.stars += 1 }
            if game.swings >= game.maxSwings { finishGame() }
        }
    }

    private func finishGame() {
        game.finished = true
        field.setTarget(nil)
        let name = currentPlayer?.name ?? "Batter"
        var text = ""
        switch game.mode {
        case .free: text = ""
        case .derby:
            text = "\(name) hit \(game.homeRuns) home run\(game.homeRuns == 1 ? "" : "s")!"
            if game.homeRuns >= 5, let id = currentPlayerID, let b = award("derbyChamp", to: id) { newBadges = [b] }
        case .targets:
            text = "\(name) scored \(game.points) out of 10!"
            if game.points >= 7, let id = currentPlayerID, let b = award("sharpshooter", to: id) { newBadges = [b] }
        case .beatBest:
            text = "\(name) earned \(game.stars) star\(game.stars == 1 ? "" : "s")!"
        }
        gameSummary = text
        Store.save(players, "players.json")
        if settings.announcer {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.audio.say("That's the game! \(text)") }
        }
        if settings.crowd { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.audio.cheer(intensity: 0.9) } }
    }

    // MARK: - Sessions

    func endSession() {
        var s = session
        s.end = Date()
        sessions.append(s)
        Store.save(sessions, "sessions.json")
        session = PracticeSession()
        endGame()
    }

    func sessionHits(_ id: UUID) -> [StoredHit] { hits.filter { $0.sessionID == id } }

    func deleteAllData() {
        for h in hits { if let f = h.clipFile { ClipStore.delete(f) } }
        hits = []
        sessions = []
        for i in players.indices {
            players[i].badges = [:]
            players[i].bestSpeedMPH = 0
            players[i].bestDistanceFt = 0
        }
        Store.save(hits, "hits.json")
        Store.save(sessions, "sessions.json")
        Store.save(players, "players.json")
    }
}
