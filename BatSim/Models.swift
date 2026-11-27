import Foundation
import SwiftUI

// MARK: - Divisions (USSSA fence distances)

/// USSSA National By-Laws, Chart 7.01.A-1 (edition Aug 1, 2025, rev. 3/25/2026).
enum Division: String, Codable, CaseIterable, Identifiable {
    case u4 = "4U", u5 = "5U", u6 = "6U", u7 = "7U", u8 = "8U", u9 = "9U", u10 = "10U", full = "Full size"
    var id: String { rawValue }

    var fenceLinesFt: Double {
        switch self {
        case .u4, .u5, .u6: return 140
        case .u7, .u8: return 160
        case .u9, .u10: return 180
        case .full: return 330
        }
    }
    var fenceCenterFt: Double {
        switch self {
        case .u4, .u5, .u6: return 175
        case .u7, .u8: return 185
        case .u9, .u10: return 210
        case .full: return 400
        }
    }
    var basePathFt: Double {
        switch self {
        case .u4, .u5, .u6: return 55
        case .u7, .u8: return 60
        case .u9, .u10: return 65
        case .full: return 90
        }
    }
    var wallHeightFt: Double { self == .full ? 10 : 6 }

    /// Division for a player's baseball age.
    static func forAge(_ age: Int) -> Division {
        switch age {
        case ..<5: return .u4
        case 5: return .u5
        case 6: return .u6
        case 7: return .u7
        case 8: return .u8
        case 9: return .u9
        default: return .u10
        }
    }

    /// Baseball age = age on April 30 of the season year (season rolls over Sept 1).
    /// Leagues differ; each player can override this.
    static func baseballAge(birthDate: Date, today: Date = Date()) -> Int {
        let cal = Calendar.current
        let y = cal.component(.year, from: today)
        let m = cal.component(.month, from: today)
        let season = m >= 9 ? y + 1 : y
        let cutoff = cal.date(from: DateComponents(year: season, month: 4, day: 30)) ?? today
        return cal.dateComponents([.year], from: birthDate, to: cutoff).year ?? 6
    }

    /// Fence distance at a spray angle (degrees, -45 = left-field line, 0 = center, +45 = right-field line).
    /// The park's own shape: slightly deeper in right-center.
    func fenceDistance(atAngle a: Double) -> Double {
        let lf = fenceLinesFt
        let rf = fenceLinesFt * 1.03
        let cf = fenceCenterFt
        let lcf = lf + (cf - lf) * 0.72
        let rcf = rf + (cf - rf) * 0.80
        let knots: [(Double, Double)] = [(-45, lf), (-22.5, lcf), (0, cf), (22.5, rcf), (45, rf)]
        let x = min(45, max(-45, a))
        for i in 0..<(knots.count - 1) {
            let (a0, d0) = knots[i], (a1, d1) = knots[i + 1]
            if x >= a0 && x <= a1 {
                let t = (x - a0) / (a1 - a0)
                let s = (1 - cos(t * .pi)) / 2          // smooth curve between knots
                return d0 + (d1 - d0) * s
            }
        }
        return cf
    }
}

// MARK: - Players

enum Bats: String, Codable, CaseIterable, Identifiable {
    case right = "Righty", left = "Lefty"
    var id: String { rawValue }
}

struct Player: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var emoji: String = "⚾️"
    var colorIndex: Int = 0
    var bats: Bats = .right
    var birthDate: Date?
    var divisionOverride: Division?
    var photo: Data?
    var badges: [String: Date] = [:]
    var bestSpeedMPH: Double = 0
    var bestDistanceFt: Double = 0

    var division: Division {
        if let d = divisionOverride { return d }
        if let b = birthDate { return Division.forAge(Division.baseballAge(birthDate: b)) }
        return .u6
    }
    var color: Color { Palette.colors[abs(colorIndex) % Palette.colors.count] }
}

enum Palette {
    static let colors: [Color] = [.red, .blue, .green, .orange, .purple, .pink, .teal, .yellow, .indigo, .mint]
    static let emojis = ["⚾️", "🦁", "🐯", "🐻", "🦅", "🦈", "🐉", "🚀", "⚡️", "🔥", "🌟", "🦖", "🐍", "🦊", "🐺", "🏆"]
}

// MARK: - Hits

enum Outcome: String, Codable {
    case homeRun = "Home run"
    case offWall = "Off the wall"
    case flyBall = "Fly ball"
    case lineDrive = "Line drive"
    case groundBall = "Ground ball"
    case popUp = "Pop up"
    case foul = "Foul ball"
    case dribbler = "Dribbler"

    var icon: String {
        switch self {
        case .homeRun: return "💥"
        case .offWall: return "🧱"
        case .flyBall: return "☁️"
        case .lineDrive: return "⚡️"
        case .groundBall: return "🟤"
        case .popUp: return "⤴️"
        case .foul: return "🚫"
        case .dribbler: return "🐢"
        }
    }
}

/// One hit, as saved to history.
struct StoredHit: Codable, Identifiable {
    var id = UUID()
    var playerID: UUID?
    var sessionID: UUID
    var date = Date()
    var speedMPH: Double
    var launchDeg: Double
    var fieldAngleDeg: Double         // -45 left-field line … +45 right-field line
    var carryFt: Double
    var totalFt: Double
    var outcome: Outcome
    var rightHanded: Bool
    var clipFile: String?             // slow-mo clip in Documents/Clips
    var trackPoints: [StoredPoint] = []   // ball path in clip pixels
    var clipStartTime: Double = 0     // real time of the clip's first frame (s)
    var clipFrameTimes: [Double] = [] // real time of every clip frame (s)

    var directionWord: String {
        if fieldAngleDeg < -15 { return "left" }
        if fieldAngleDeg > 15 { return "right" }
        return "center"
    }
}

struct StoredPoint: Codable {
    var x: Double, y: Double, r: Double, t: Double
}

struct PracticeSession: Codable, Identifiable {
    var id = UUID()
    var start = Date()
    var end: Date?
}

// MARK: - Badges

struct BadgeInfo: Identifiable {
    let id: String
    let title: String
    let icon: String
    let detail: String

    static let all: [BadgeInfo] = [
        BadgeInfo(id: "firstHit", title: "First Hit", icon: "⚾️", detail: "Hit your first ball"),
        BadgeInfo(id: "mph15", title: "15 MPH Club", icon: "🥉", detail: "Hit a ball 15 mph"),
        BadgeInfo(id: "mph25", title: "25 MPH Club", icon: "🥈", detail: "Hit a ball 25 mph"),
        BadgeInfo(id: "mph35", title: "35 MPH Club", icon: "🥇", detail: "Hit a ball 35 mph"),
        BadgeInfo(id: "mph45", title: "45 MPH Club", icon: "🏅", detail: "Hit a ball 45 mph"),
        BadgeInfo(id: "mph55", title: "55 MPH Club", icon: "🏆", detail: "Hit a ball 55 mph"),
        BadgeInfo(id: "firstHR", title: "Home Run!", icon: "💥", detail: "Hit your first home run"),
        BadgeInfo(id: "hatTrick", title: "Hat Trick", icon: "🎩", detail: "3 home runs in one session"),
        BadgeInfo(id: "liner10", title: "Line Drive Machine", icon: "⚡️", detail: "10 line drives"),
        BadgeInfo(id: "hits50", title: "50 Hits", icon: "🔟", detail: "Hit 50 balls"),
        BadgeInfo(id: "hits200", title: "200 Hits", icon: "💯", detail: "Hit 200 balls"),
        BadgeInfo(id: "sprayChart", title: "All Fields", icon: "🧭", detail: "Hit to left, center and right in one session"),
        BadgeInfo(id: "derbyChamp", title: "Derby Champ", icon: "👑", detail: "5+ homers in a Home Run Derby"),
        BadgeInfo(id: "sharpshooter", title: "Sharpshooter", icon: "🎯", detail: "Score 7+ in Target Zones")
    ]
    static func info(_ id: String) -> BadgeInfo? { all.first { $0.id == id } }
}

// MARK: - Games

enum GameMode: String, Codable, CaseIterable, Identifiable {
    case free = "Free hitting"
    case derby = "Home Run Derby"
    case targets = "Target Zones"
    case beatBest = "Beat Your Best"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .free: return "⚾️"
        case .derby: return "💥"
        case .targets: return "🎯"
        case .beatBest: return "📈"
        }
    }
    var blurb: String {
        switch self {
        case .free: return "Just hit. Every swing is saved."
        case .derby: return "Anything that isn't a home run is an out. How many before 10 outs?"
        case .targets: return "Hit it where the target says. 10 swings."
        case .beatBest: return "Beat your best speed. A star for every hit close to it. 10 swings."
        }
    }
}

enum TargetZone: String, Codable, CaseIterable {
    case left = "Left field", center = "Center field", right = "Right field", liner = "Line drive"
    func matches(_ hit: StoredHit) -> Bool {
        guard hit.outcome != .foul, hit.outcome != .dribbler else { return false }
        switch self {
        case .left: return hit.fieldAngleDeg < -12
        case .center: return abs(hit.fieldAngleDeg) <= 15
        case .right: return hit.fieldAngleDeg > 12
        case .liner: return hit.outcome == .lineDrive || hit.outcome == .homeRun
        }
    }
}

struct GameState: Equatable {
    var mode: GameMode = .free
    var swings = 0
    var outs = 0
    var homeRuns = 0
    var points = 0
    var target: TargetZone = .center
    var stars = 0
    var finished = false
    var maxSwings: Int { mode == .derby ? 99 : 10 }
}

// MARK: - Settings

enum TimeOfDay: String, Codable, CaseIterable, Identifiable {
    case day = "Day", sunset = "Sunset", night = "Night"
    var id: String { rawValue }
}

struct AppSettings: Codable {
    var announcer = true
    var crowd = true
    var useSoundForContact = true
    var timeOfDay: TimeOfDay = .day
    var swingsPerTurn = 5
    var teamMode = false
    var derbyOuts = 10
    var parkName = "Smoky Mountain Park"
    var hasOnboarded = false
}
