import Foundation
import ZIPFoundation

/// Kestrel Labs › Save export and import: one game's console save as a zip in Files, for the consoles that keep saves
/// in the console's own storage (Switch, Wii, Wii U, PSP, Vita). The zip holds kestrel-save.json (console and title ID)
/// and one folder per save, named as the console names it. Importing accepts only this game's saves (by title ID), keeps
/// a zip of the save it replaces in Save Backups, then puts the new one in place. A PSP or Vita save folder made by
/// another app imports too: its name carries the title ID.
enum ConsoleSaveTransfer {
    static let systems: Set<GameSystem> = [.nintendoSwitch, .wii, .wiiu, .psp, .vita]
    private static let manifestName = "kestrel-save.json"

    private struct Manifest: Codable {
        var system: String
        var titleID: String
        var saves: [String]
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// The game whose saves move.
    struct Target {
        let system: GameSystem
        /// The console's own ID for the game: a 16-digit number for Switch and Wii U, the 6-character game ID for Wii,
        /// the disc or store ID (ULUS10041, PCSE00120) for PSP and Vita.
        let titleID: String
        let title: String
    }

    private static var support: URL { .applicationSupportDirectory }

    /// Reads the game's title ID from its file; nil when it can't be read. Reads the disc header: off the main thread.
    static func target(system: GameSystem, file: URL, title: String) -> Target? {
        guard systems.contains(system), let id = titleID(system: system, file: file), !id.isEmpty else { return nil }
        return Target(system: system, titleID: id, title: title)
    }

    private static func titleID(system: GameSystem, file: URL) -> String? {
        switch system {
        case .nintendoSwitch:
            return SwitchPackage.titleID(of: file).map { String(format: "%016llX", $0 & ~UInt64(0x1FFF)) }
        case .wii:
            guard let serial = GameIdentifier.serial(primary: file, extras: [], system: .wii), serial.utf8.count >= 4 else { return nil }
            return serial
        case .psp:
            return GameIdentifier.serial(primary: file, extras: [], system: .psp)
        case .vita:
            return VitaContent.at(file)?.titleID
        case .wiiu:
            return wiiUTitleID(file)
        default:
            return nil
        }
    }

    /// A Wii U title ID from the file or folder names ([0005000010145C00]), or from meta/meta.xml beside an unpacked
    /// game's code folder.
    private static func wiiUTitleID(_ file: URL) -> String? {
        let pattern = #"(?<![0-9A-Fa-f])00050000[0-9A-Fa-f]{8}(?![0-9A-Fa-f])"#
        var folder = file
        for _ in 0..<3 {
            let name = folder.lastPathComponent
            if let match = name.range(of: pattern, options: .regularExpression) { return name[match].uppercased() }
            folder = folder.deletingLastPathComponent()
        }
        let parent = file.deletingLastPathComponent()
        for meta in [parent.deletingLastPathComponent().appending(path: "meta/meta.xml"), parent.appending(path: "meta/meta.xml")] {
            guard let handle = try? FileHandle(forReadingFrom: meta) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 64 << 10), let text = String(data: data, encoding: .utf8),
                  let tag = text.range(of: #"<title_id[^>]*>\s*[0-9A-Fa-f]{16}"#, options: .regularExpression) else { continue }
            return String(text[tag].suffix(16)).uppercased()
        }
        return nil
    }

    /// The Wii's folder for a game: the first four characters of its game ID in hex.
    private static func wiiFolder(_ gameID: String) -> String {
        gameID.utf8.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// True when `name` is one of this game's saves (a folder name in a zip).
    static func accepts(_ name: String, for target: Target) -> Bool {
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return false }
        switch target.system {
        case .psp: return name.hasPrefix(target.titleID) && name.utf8.count <= 64
        case .vita: return name == target.titleID
        case .wii: return name == wiiFolder(target.titleID)
        case .wiiu: return target.titleID.utf8.count == 16 && name == target.titleID.suffix(8).lowercased()
        case .nintendoSwitch: return SwitchSaves.isKey(name) && name.hasPrefix(target.titleID.lowercased() + "-")
        default: return false
        }
    }

    /// Where the save named `name` lives on this device (it may not exist yet). Nil for a Switch save the game hasn't
    /// created here: the engine numbers its save folders, so the game has to make one first.
    private static func destination(for name: String, in target: Target) -> URL? {
        guard accepts(name, for: target) else { return nil }
        switch target.system {
        case .psp:
            return support.appending(path: "System/PSP/SAVEDATA/" + name, directoryHint: .isDirectory)
        case .vita:
            return support.appending(path: "System/VitaSaves/" + name, directoryHint: .isDirectory)
        case .wii:
            return support.appending(path: "System/User/Wii/title/00010000/\(name)/data", directoryHint: .isDirectory)
        case .wiiu:
            return support.appending(path: "WiiU/mlc/mlc01/usr/save/\(target.titleID.prefix(8).lowercased())/\(name)", directoryHint: .isDirectory)
        case .nintendoSwitch:
            return SwitchSaves.folder(for: name, in: support)?.appending(path: SwitchSaves.committed, directoryHint: .isDirectory)
        default:
            return nil
        }
    }

    private static func isFolder(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }

    /// This game's saves on this device: the name in the zip and the folder whose contents it holds.
    static func saves(of target: Target) -> [(name: String, folder: URL)] {
        switch target.system {
        case .psp:
            let base = support.appending(path: "System/PSP/SAVEDATA", directoryHint: .isDirectory)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
            return names.filter { accepts($0, for: target) }.sorted()
                .map { (name: $0, folder: base.appending(path: $0, directoryHint: .isDirectory)) }
                .filter { isFolder($0.folder) }
        case .nintendoSwitch:
            let folders = (try? SwitchSaves.folders(in: support)) ?? [:]
            return folders.keys.filter { accepts($0, for: target) }.sorted().compactMap { key -> (name: String, folder: URL)? in
                guard let folder = folders[key]?.appending(path: SwitchSaves.committed, directoryHint: .isDirectory),
                      isFolder(folder) else { return nil }
                return (name: key, folder: folder)
            }
        default:
            let name: String
            switch target.system {
            case .vita: name = target.titleID
            case .wii: name = wiiFolder(target.titleID)
            default: name = String(target.titleID.suffix(8)).lowercased()
            }
            guard let folder = destination(for: name, in: target), isFolder(folder) else { return [] }
            return [(name: name, folder: folder)]
        }
    }

    /// Zips the game's saves into a new temporary folder. Returns the zip, and the folder to remove when it's shared.
    static func export(_ target: Target) throws -> (file: URL, folder: URL) {
        let saves = saves(of: target)
        guard !saves.isEmpty else { throw Problem("No save yet. Play the game and save in it first.".localized) }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: "save-export-" + UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let file = folder.appending(path: fileName(target.title) + " save.zip")
            try zip(saves, of: target, to: file)
            return (file, folder)
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    private static func zip(_ saves: [(name: String, folder: URL)], of target: Target, to file: URL) throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appending(path: "save-staging-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        for save in saves {
            try fm.copyItem(at: save.folder, to: staging.appending(path: save.name, directoryHint: .isDirectory))
        }
        let manifest = Manifest(system: target.system.rawValue, titleID: target.titleID, saves: saves.map(\.name))
        try JSONEncoder().encode(manifest).write(to: staging.appending(path: manifestName))
        if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
        try fm.zipItem(at: staging, to: file, shouldKeepParent: false, compressionMethod: .deflate)
    }

    private static func fileName(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Game" : String(cleaned.prefix(80))
    }

    /// Puts the saves in a zip (or a picked folder) in place of this device's copy. `source` must already be readable
    /// (security scope and file coordination are the caller's). Returns the number of saves replaced and the backup of
    /// the saves they replaced, if there were any.
    static func importSaves(from source: URL, into target: Target) throws -> (count: Int, backup: URL?) {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appending(path: "save-import-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)

        var root = staging
        if (try source.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true {
            let copy = staging.appending(path: source.lastPathComponent, directoryHint: .isDirectory)
            try fm.copyItem(at: source, to: copy)
            // The save folder itself, or a folder holding saves.
            if !accepts(source.lastPathComponent, for: target) { root = copy }
        } else {
            guard source.pathExtension.lowercased() == "zip" else { throw Problem("Choose a zip or a save folder.".localized) }
            try fm.unzipItem(at: source, to: staging)
        }

        func folders(in folder: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                          options: [.skipsHiddenFiles])) ?? [])
                .filter { $0.lastPathComponent != "__MACOSX" && isFolder($0) }
        }
        // A zip of a folder: look one level in.
        if !fm.fileExists(atPath: root.appending(path: manifestName).path),
           !folders(in: root).contains(where: { accepts($0.lastPathComponent, for: target) }),
           let only = folders(in: root).first, folders(in: root).count == 1 {
            root = only
        }

        if let data = try? Data(contentsOf: root.appending(path: manifestName)) {
            guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
                throw Problem("This zip isn't a Kestrel Lab save.".localized)
            }
            guard manifest.system == target.system.rawValue, manifest.titleID.uppercased() == target.titleID.uppercased() else {
                throw Problem(String(format: "This save is for another game (%@). This game is %@.".localized, manifest.titleID, target.titleID))
            }
        }

        let incoming = folders(in: root).filter { accepts($0.lastPathComponent, for: target) }
        guard !incoming.isEmpty else {
            throw Problem(String(format: "No save for this game was found. Its title ID is %@.".localized, target.titleID))
        }
        // Plain files only: a link could point anywhere on the device.
        for folder in incoming {
            let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey])
            while let url = walker?.nextObject() as? URL {
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                    throw Problem("This save contains a link, which can't be imported.".localized)
                }
            }
        }

        var plan: [(source: URL, name: String, destination: URL)] = []
        for folder in incoming {
            let name = folder.lastPathComponent
            guard let destination = destination(for: name, in: target) else {
                throw Problem("Start this Switch game once on this device and save in it, then import its save.".localized)
            }
            plan.append((folder, name, destination))
        }

        // A copy of what is about to be replaced.
        let replaced = plan.filter { isFolder($0.destination) }.map { (name: $0.name, folder: $0.destination) }
        var backup: URL?
        if !replaced.isEmpty {
            try fm.createDirectory(at: SaveBackup.folder, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let stamp = formatter.string(from: Date())
            let file = SaveBackup.folder.appending(path: "Before import " + fileName(target.title) + " " + stamp + ".zip")
            try zip(replaced, of: target, to: file)
            backup = file
        }

        for item in plan {
            if target.system == .nintendoSwitch {
                // Replaces the committed copy and drops the working copy, so the next start opens what arrived.
                try SwitchSaves.install(key: item.name, staged: item.source, files: 1, in: support)
            } else if fm.fileExists(atPath: item.destination.path) {
                _ = try fm.replaceItemAt(item.destination, withItemAt: item.source, options: .usingNewMetadataOnly)
            } else {
                try fm.createDirectory(at: item.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: item.source, to: item.destination)
            }
        }
        return (plan.count, backup)
    }
}
