import Foundation
import ZIPFoundation

/// Every save on this device in one ZIP file, and restoring from one.
///
/// What goes in: the same save locations Cloud Sync knows (each game's battery save, PS2 memory cards, Dreamcast
/// VMUs, the console-wide save folders of PSP, Vita, GameCube, Wii, Wii U and 3DS), Switch saves, and save states if
/// asked for. Never games, firmware, BIOS or keys.
///
/// Layout of the file:
///   manifest.json  which games the per-game files belong to (their library id, title and console)
///   files/...      each file at its path inside Application Support
///
/// Per-game files are named by the game's library id, which differs on another device or after a game is added
/// again. Restoring matches each game of the backup to a game in this library by id, or else by title and console,
/// and renames its files to match. Files of games that aren't in this library are left out. Switch save folders are
/// numbered per device too, so each goes to the local folder with the same owner (see SwitchSaves); a save whose
/// game hasn't made a folder on this device yet is left out.
enum SaveBackup {
    struct Manifest: Codable {
        struct Entry: Codable {
            let id: UUID
            let title: String
            let system: String
        }
        var version = 1
        var created: Date
        var includesStates: Bool
        var games: [Entry]
        /// "Windows" for a backup made by Kestrel Lab on a PC: only its games' battery saves fit this device.
        var madeOn: String? = nil
    }

    struct RestoreResult {
        var files = 0
        var games = 0
        var skippedGames: [String] = []
        var skippedSwitchSaves = 0
    }

    enum Problem: LocalizedError {
        case notABackup, newerVersion, nothingToBackUp
        var errorDescription: String? {
            switch self {
            case .notABackup: "This file isn't a Kestrel Lab save backup.".localized
            case .newerVersion: "This backup was made by a newer version of Kestrel Lab.".localized
            case .nothingToBackUp: "There are no saves on this device yet.".localized
            }
        }
    }

    static var support: URL { .applicationSupportDirectory }
    /// Backups are written here, so they also show in the Files app under Kestrel Lab.
    static var folder: URL { URL.documentsDirectory.appending(path: "Save Backups", directoryHint: .isDirectory) }
    /// Switch game saves, inside the Switch engine's data folder (Ryujinx layout).
    private static let switchSaves = "Switch/bis/user/save"

    // MARK: Backing up

    /// Writes a backup of every save and returns its URL. `name` defaults to "Saves <date>.zip".
    static func create(games: [Game], includeStates: Bool, name: String? = nil) throws -> URL {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appending(path: "save-backup-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: staging) }
        let files = staging.appending(path: "files", directoryHint: .isDirectory)
        try fm.createDirectory(at: files, withIntermediateDirectories: true)

        var copied = 0
        func copy(_ relative: String) throws {
            try Task.checkCancellation()
            let source = support.appending(path: relative)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: source.path, isDirectory: &isDirectory) else { return }
            let target = files.appending(path: relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) { return } // already inside a folder copied before
            try fm.copyItem(at: source, to: target)
            copied += isDirectory.boolValue ? max(1, count(in: target)) : 1
        }

        // Console-wide save folders and memory cards.
        for rule in ConsoleSave.rules {
            try rule.enumerate(in: support) { _, url in try copy(relativePath(of: url)) }
        }
        // Each game's own saves.
        for game in games {
            for rule in ConsoleSave.gameRules(for: game.id) {
                try rule.enumerate(in: support) { _, url in try copy(relativePath(of: url)) }
            }
            try copy("Saves/" + game.id.uuidString + ".sav")
            if includeStates { try copy("States/" + game.id.uuidString) }
        }
        try copy(switchSaves)
        guard copied > 0 else { throw Problem.nothingToBackUp }

        let manifest = Manifest(created: Date(), includesStates: includeStates,
                                games: games.map { .init(id: $0.id, title: $0.title, system: $0.system.rawValue) })
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: staging.appending(path: "manifest.json"))

        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileName = name ?? "Saves " + stamp() + ".zip"
        let destination = folder.appending(path: fileName)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.zipItem(at: staging, to: destination, shouldKeepParent: false, compressionMethod: .deflate)
        return destination
    }

    // MARK: Restoring

    /// Puts the saves of a backup in place, replacing the same files on this device. Saves a backup of the current
    /// saves first (in the same folder, named "Before restore …").
    static func restore(from archive: URL, games: [Game]) throws -> RestoreResult {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appending(path: "save-restore-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try fm.unzipItem(at: archive, to: staging)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: staging.appending(path: "manifest.json")),
              let manifest = try? decoder.decode(Manifest.self, from: data) else { throw Problem.notABackup }
        guard manifest.version <= 1 else { throw Problem.newerVersion }
        let files = staging.appending(path: "files", directoryHint: .isDirectory)

        // Backup game id -> this library's id.
        var mapping: [String: String] = [:]
        var result = RestoreResult()
        let localIDs = Set(games.map(\.id))
        for entry in manifest.games {
            if localIDs.contains(entry.id) {
                mapping[entry.id.uuidString] = entry.id.uuidString
            } else if let match = games.first(where: { $0.title == entry.title && $0.system.rawValue == entry.system }) {
                mapping[entry.id.uuidString] = match.id.uuidString
            }
        }
        let backupIDs = Set(manifest.games.map(\.id.uuidString))

        // Collect the files first, so nothing is written if the backup turns out to be unusable.
        var plan: [(source: URL, relative: String)] = []
        var touchedGames = Set<String>()
        var skipped = Set<String>()
        let filesPath = files.resolvingSymlinksInPath().path
        if let walker = fm.enumerator(at: files, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                      options: [.skipsHiddenFiles]) {
            for case let url as URL in walker {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isSymbolicLink != true, values.isRegularFile == true else { continue }
                let path = url.resolvingSymlinksInPath().path
                guard path.hasPrefix(filesPath) else { continue }
                var relative = String(path.dropFirst(filesPath.count))
                while relative.hasPrefix("/") { relative.removeFirst() }
                guard SyncedGame.safePath(relative) else { continue }
                // Switch saves are matched by owner below, not by folder number.
                if relative.hasPrefix(switchSaves + "/") { continue }
                // A PC's backup: its console folders and save states are the PC's own layout; only battery saves fit.
                if manifest.madeOn == "Windows" && !(relative.hasPrefix("Saves/") && relative.hasSuffix(".sav")
                                                     && relative.dropFirst(6).contains("/") == false) { continue }
                var components = relative.split(separator: "/").map(String.init)
                var unmatched = false
                for (index, component) in components.enumerated() {
                    // A component that names a backup game, alone ("<id>") or as a battery save ("<id>.sav").
                    let base = component.hasSuffix(".sav") ? String(component.dropLast(4)) : component
                    guard backupIDs.contains(base) else { continue }
                    if let local = mapping[base] {
                        components[index] = component.replacingOccurrences(of: base, with: local)
                        touchedGames.insert(local)
                    } else {
                        unmatched = true
                        if let entry = manifest.games.first(where: { $0.id.uuidString == base }) { skipped.insert(entry.title) }
                    }
                }
                if unmatched { continue }
                plan.append((url, components.joined(separator: "/")))
            }
        }
        // Switch save folders are numbered per device, so each one of the backup goes to the folder on this device
        // with the same owner (game, save type and index), and only its committed copy is restored.
        var switchPlan: [(key: String, data: URL, files: Int)] = []
        let localSwitch = try SwitchSaves.folders(in: support)
        for (key, folder) in try SwitchSaves.folders(in: files) {
            let data = folder.appending(path: SwitchSaves.committed, directoryHint: .isDirectory)
            if localSwitch[key] != nil {
                switchPlan.append((key, data, max(1, count(in: data))))
            } else {
                result.skippedSwitchSaves += 1
            }
        }

        guard !plan.isEmpty || !switchPlan.isEmpty else {
            result.skippedGames = skipped.sorted()
            return result
        }

        _ = try? create(games: games, includeStates: true,
                        name: "Before restore " + stamp() + ".zip")

        for item in plan {
            let target = support.appending(path: item.relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: item.source)
            } else {
                try fm.moveItem(at: item.source, to: target)
            }
            result.files += 1
        }
        for item in switchPlan {
            try SwitchSaves.install(key: item.key, staged: item.data, files: item.files, in: support)
            result.files += item.files
        }
        result.games = touchedGames.count
        result.skippedGames = skipped.sorted()
        return result
    }

    // MARK: Helpers

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: Date())
    }

    private static func relativePath(of url: URL) -> String {
        var relative = String(url.resolvingSymlinksInPath().path.dropFirst(support.resolvingSymlinksInPath().path.count))
        while relative.hasPrefix("/") { relative.removeFirst() }
        return relative
    }

    private static func count(in folder: URL) -> Int {
        var total = 0
        if let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { total += 1 }
        }
        return total
    }

    /// Backups already in the folder, newest first.
    static func existing() -> [URL] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.filter { $0.pathExtension.lowercased() == "zip" }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return a > b
        }
    }
}
