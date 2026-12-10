import Foundation
import os

/// Kestrel Lab: short notes from the libretro player about things that went wrong while a game ran (the picture stopped
/// changing while the sound went on, memory climbing, rewind or run-ahead giving up), appended to Files > On My iPhone >
/// Kestrel Lab > kestrel-log.txt, the file the Switch engine also writes. Each note is written at most once per game
/// session. Messages, settings and counts only: no game code, data or pictures. Safe from any thread.
enum KestrelLog {
    private static let queue = DispatchQueue(label: "kestrel.log", qos: .utility)
    private static let written = OSAllocatedUnfairLock(initialState: Set<String>())
    /// The file stops growing past this, so a game that keeps tripping a note can't fill the phone.
    private static let largestFile: UInt64 = 512 << 10

    private static var fileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("kestrel-log.txt")
    }

    /// A game started: notes may be written once more, and this line says which game and build the next ones are from.
    static func beginSession(_ description: String) {
        written.withLock { $0.removeAll() }
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        write("game start: \(description) · Kestrel Lab \(version) (\(build))")
    }

    /// Writes `message` the first time `key` comes up in this game session.
    static func once(_ key: String, _ message: @autoclosure () -> String) {
        guard written.withLock({ $0.insert(key).inserted }) else { return }
        write(message())
    }

    static func write(_ message: String) {
        NSLog("kestrel-log: %@", message)
        let stamp = Date().formatted(.iso8601)
        let line = "\(stamp) libretro \(message)\n"
        queue.async {
            guard let url = KestrelLog.fileURL, let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                guard let end = try? handle.seekToEnd(), end < KestrelLog.largestFile else { return }
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
