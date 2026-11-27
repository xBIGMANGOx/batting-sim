import Foundation

/// Saves players, hits, sessions and settings as JSON in the app's Documents folder.
/// Slow-mo clips live in Documents/Clips.
enum Store {
    static var docs: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var clipsDir: URL {
        let u = docs.appendingPathComponent("Clips", isDirectory: true)
        if !FileManager.default.fileExists(atPath: u.path) {
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        }
        return u
    }
    static func clipURL(_ name: String) -> URL { clipsDir.appendingPathComponent(name) }

    static func load<T: Decodable>(_ type: T.Type, _ file: String) -> T? {
        let url = docs.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, _ file: String) {
        let url = docs.appendingPathComponent(file)
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(value) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// Keep the newest clips for each player; delete the rest from disk.
    static func pruneClips(hits: inout [StoredHit], keepPerPlayer: Int = 40) {
        var counts: [UUID?: Int] = [:]
        for i in hits.indices.reversed() {            // hits are oldest first
            guard let f = hits[i].clipFile else { continue }
            let key = hits[i].playerID
            counts[key, default: 0] += 1
            if counts[key]! > keepPerPlayer {
                try? FileManager.default.removeItem(at: clipURL(f))
                hits[i].clipFile = nil
            }
        }
    }
}
