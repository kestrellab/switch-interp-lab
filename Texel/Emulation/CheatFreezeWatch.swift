import Foundation
import UIKit

/// Kestrel Lab: remembers when a game froze while cheats were on, so the game's page can suggest turning them off the
/// next time it opens (`GameDetailView`). Codes from the online list (libretro-database) can patch a game's program and
/// hang it minutes later, and nothing on screen says the cheat was the cause.
///
/// Three signals, all written only when a game starts, its cheats change, it stalls or it closes (never per frame):
/// - the watchdog's stall: no frames made, or the main thread not answering, for `EmulationWatchdog.stallSeconds`;
/// - a "running with cheats" record written at the start and removed when the game closes. Found again at the next
///   launch, the game never closed: the app was ended while it was frozen, or it crashed. A record left while the app was
///   in the background (Picture in Picture, a long time away, which iOS may end without anything having gone wrong)
///   counts only when a stall was noted too.
///
/// Each incident is shown once. Games without cheats on are never recorded. Safe from any thread.
enum CheatFreezeWatch {
    enum Kind: String, Codable {
        /// No frames were made for a while.
        case stalled
        /// The main thread (the screen and touches) didn't answer for a while.
        case notAnswering
        /// The game was still running at the next launch: it didn't close normally.
        case notClosed
    }

    struct Incident: Codable, Equatable {
        var kind: Kind
        var cheatIDs: [UUID]
        var cheatNames: [String]
        var date: Date
    }

    private struct Running: Codable {
        var title: String
        var cheatIDs: [UUID]
        var cheatNames: [String]
        var started: Date
        var inBackground = false
        var stalled = false
    }

    private static let runningKey = "cheatFreeze.running"
    private static let incidentsKey = "cheatFreeze.incidents"
    private static let lock = NSLock()
    /// Main thread only.
    private static var launched = false

    // MARK: Recording

    /// Main thread, once per launch: turns a record left by a game that never closed into an incident, and starts
    /// following the app into and out of the background.
    static func launch() {
        guard !launched else { return }
        launched = true
        lock.lock()
        let left: [String: Running] = load(runningKey)
        save([String: Running](), runningKey)
        var incidents: [String: Incident] = load(incidentsKey)
        var noted: [String] = []
        for (game, run) in left where !run.cheatIDs.isEmpty {
            // iOS ends apps in the background without anything having gone wrong.
            guard run.stalled || !run.inBackground else { continue }
            // A stall already noted in that session says more than "didn't close".
            let earlier = incidents[game]?.date ?? .distantPast
            if earlier < run.started {
                incidents[game] = Incident(kind: .notClosed, cheatIDs: run.cheatIDs, cheatNames: run.cheatNames, date: Date())
            }
            noted.append("\(run.title) didn't close normally while these cheats were on: \(list(run.cheatNames))")
        }
        save(incidents, incidentsKey)
        lock.unlock()
        for line in noted { KestrelLog.write("cheat freeze hint: \(line); the game's page will suggest turning them off") }

        let center = NotificationCenter.default
        _ = center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            setBackground(true)
        }
        _ = center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in
            setBackground(false)
        }
    }

    /// A game started with `cheats` (the ones turned on), in the foreground. Main thread.
    static func started(game: UUID, title: String, cheats: [GameCheat]) {
        update { running in
            guard !cheats.isEmpty else { running[game.uuidString] = nil; return }
            running[game.uuidString] = Running(title: title, cheatIDs: cheats.map(\.id), cheatNames: cheats.map(\.displayName),
                                               started: Date())
        }
    }

    /// The cheats turned on while the game runs changed to `cheats` (from the Cheats screen, in the foreground).
    static func changed(game: UUID, title: String, cheats: [GameCheat]) {
        update { running in
            let key = game.uuidString
            guard !cheats.isEmpty else { running[key] = nil; return }
            var run = running[key] ?? Running(title: title, cheatIDs: [], cheatNames: [], started: Date())
            run.cheatIDs = cheats.map(\.id)
            run.cheatNames = cheats.map(\.displayName)
            running[key] = run
        }
    }

    /// The watchdog noted a stall (its own queue). Nothing happens unless cheats are on.
    static func stalled(game: UUID, kind: Kind) {
        lock.lock()
        var running: [String: Running] = load(runningKey)
        guard var run = running[game.uuidString], !run.cheatIDs.isEmpty else {
            lock.unlock()
            return
        }
        run.stalled = true
        running[game.uuidString] = run
        save(running, runningKey)
        var incidents: [String: Incident] = load(incidentsKey)
        incidents[game.uuidString] = Incident(kind: kind, cheatIDs: run.cheatIDs, cheatNames: run.cheatNames, date: Date())
        save(incidents, incidentsKey)
        lock.unlock()
        let what = kind == .notAnswering ? "the app stopped answering" : "the game stopped making frames"
        KestrelLog.write("cheat freeze hint: \(what) while these cheats were on: \(list(run.cheatNames)); the game's page will suggest turning them off")
    }

    /// The game closed normally.
    static func ended(game: UUID) {
        update { $0[game.uuidString] = nil }
    }

    private static func setBackground(_ background: Bool) {
        update { running in
            for key in running.keys { running[key]?.inBackground = background }
        }
    }

    private static func update(_ change: (inout [String: Running]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var running: [String: Running] = load(runningKey)
        let before = running.count
        change(&running)
        // Nothing stored and nothing to store: no write at all, so games without cheats cost nothing.
        if before == 0 && running.isEmpty { return }
        save(running, runningKey)
    }

    // MARK: The hint

    /// The incident not shown yet for `game`. Main thread.
    static func pending(for game: UUID) -> Incident? {
        launch()
        lock.lock()
        defer { lock.unlock() }
        let incidents: [String: Incident] = load(incidentsKey)
        return incidents[game.uuidString]
    }

    /// The hint was shown: it isn't shown again for this incident.
    static func shown(for game: UUID) {
        lock.lock()
        defer { lock.unlock() }
        var incidents: [String: Incident] = load(incidentsKey)
        guard incidents.removeValue(forKey: game.uuidString) != nil else { return }
        save(incidents, incidentsKey)
    }

    /// Turns off the incident's cheats in the game's saved list (they apply at the next start).
    static func turnOff(_ incident: Incident, for game: UUID) {
        var cheats = GameCheat.saved(for: game)
        for index in cheats.indices where cheats[index].enabled {
            let byID = incident.cheatIDs.contains(cheats[index].id)
            if byID || incident.cheatNames.contains(cheats[index].displayName) { cheats[index].enabled = false }
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(cheats), forKey: "cheats." + game.uuidString)
        KestrelLog.write("cheat freeze hint: turned off \(list(incident.cheatNames))")
    }

    static func title(_ incident: Incident) -> String {
        incident.kind == .notClosed ? "The game didn't close normally".localized : "The game stopped responding".localized
    }

    static func message(_ incident: Incident) -> String {
        let format: String
        if incident.kind == .notClosed {
            format = "Last time, the game didn't close normally while these cheats were on: %@. Cheats from the online list can freeze a game — try turning them off."
        } else {
            format = "Last time, the game stopped responding while these cheats were on: %@. Cheats from the online list can freeze a game — try turning them off."
        }
        return String(format: format.localized, list(incident.cheatNames))
    }

    /// Names for a sentence: the first five, then how many more.
    static func list(_ names: [String]) -> String {
        let shown = names.prefix(5).joined(separator: ", ")
        guard names.count > 5 else { return shown }
        return shown + String(format: " and %lld more".localized, names.count - 5)
    }

    // MARK: Storage

    private static func load<Value: Decodable>(_ key: String) -> [String: Value] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode([String: Value].self, from: data) else { return [:] }
        return value
    }

    private static func save<Value: Encodable>(_ value: [String: Value], _ key: String) {
        if value.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
