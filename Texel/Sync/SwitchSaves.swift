import Foundation

/// Switch saves for cloud sync. The Switch engine keeps each save in Switch/bis/user/save/<16-digit number>, and
/// each device numbers its saves in the order games first create them, so the same number is a different game on
/// another device. Every save folder records its owner, though: ExtraData0 starts with the save's attribute
/// (LibHac's SaveDataAttribute: program ID, user ID, static save ID, type, rank, index). Sync names a save by
/// "<program ID>-<type>-<index>" and finds the local folder with the same owner.
///
/// Inside a folder, "0" holds the committed save and "1" the working copy the game writes to; on opening the save
/// the engine copies 0 over 1 (DirectorySaveDataFileSystem). Sync reads 0 and, when installing, replaces 0 and
/// removes 1 so the next start opens exactly what arrived.
enum SwitchSaves {
    static let root = "Switch/bis/user/save"
    static let committed = "0"
    private static let working = "1"

    /// Save types worth syncing: the game's own save (Account) and saves shared by all users (Device).
    private static let syncedTypes: Set<UInt8> = [1, 3]

    struct Owner: Hashable {
        let program: UInt64
        let type: UInt8
        let index: UInt16
        var key: String { String(format: "%016llx-%d-%d", program, Int(type), Int(index)) }
    }

    static func isKey(_ name: String) -> Bool {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].utf8.count == 16,
              parts[0].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let type = UInt8(parts[1]), syncedTypes.contains(type), String(type) == parts[1],
              let index = UInt16(parts[2]), String(index) == parts[2] else { return false }
        return true
    }

    /// Reads a save folder's owner from ExtraData0 (the committed copy), or ExtraData1.
    static func owner(of folder: URL) -> Owner? {
        for name in ["ExtraData0", "ExtraData1"] {
            guard let file = try? FileHandle(forReadingFrom: folder.appendingPathComponent(name)) else { continue }
            defer { try? file.close() }
            guard let bytes = try? file.read(upToCount: 0x40), bytes.count == 0x40 else { continue }
            let data = [UInt8](bytes)
            let program = (0..<8).reduce(UInt64(0)) { $0 | UInt64(data[$1]) << (8 * UInt64($1)) }
            let type = data[0x20]
            let index = UInt16(data[0x22]) | UInt16(data[0x23]) << 8
            // Program 0 is a system save.
            guard program != 0, syncedTypes.contains(type) else { return nil }
            return Owner(program: program, type: type, index: index)
        }
        return nil
    }

    /// Every syncable save on this device, by key. When two folders have the same owner (two users' saves for one
    /// game), the one changed most recently is used.
    static func folders(in support: URL) throws -> [String: URL] {
        let fm = FileManager.default
        let base = support.appendingPathComponent(root, isDirectory: true)
        guard fm.fileExists(atPath: base.path) else { return [:] }
        guard try base.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw SyncProblem("A console save folder is a symbolic link.")
        }
        var found: [String: (URL, Date)] = [:]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        for folder in try fm.contentsOfDirectory(at: base, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            try Task.checkCancellation()
            let values = try folder.resourceValues(forKeys: Set(keys))
            guard values.isDirectory == true, values.isSymbolicLink != true, let owner = owner(of: folder) else { continue }
            let data = folder.appendingPathComponent(committed, isDirectory: true)
            let dataValues = try? data.resourceValues(forKeys: Set(keys))
            guard dataValues?.isDirectory == true, dataValues?.isSymbolicLink != true else { continue }
            let date = dataValues?.contentModificationDate ?? values.contentModificationDate ?? .distantPast
            if let existing = found[owner.key], existing.1 >= date { continue }
            found[owner.key] = (folder, date)
        }
        return found.mapValues(\.0)
    }

    /// The local save folder for a synced key, if this device's game has created one.
    static func folder(for key: String, in support: URL) -> URL? {
        (try? folders(in: support))?[key]
    }

    /// Puts a downloaded save in place of this device's copy. An empty revision (a save deleted elsewhere) is never
    /// applied: sync doesn't delete Switch saves.
    static func install(key: String, staged: URL, files: Int, in support: URL) throws {
        guard files > 0 else { return }
        guard let folder = folder(for: key, in: support) else {
            throw SyncProblem("Start this Switch game once on this device, then sync again to bring its save over.")
        }
        let fm = FileManager.default
        let target = folder.appendingPathComponent(committed, isDirectory: true)
        if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: staged, options: .usingNewMetadataOnly) }
        else { try fm.moveItem(at: staged, to: target) }
        let copy = folder.appendingPathComponent(working, isDirectory: true)
        if fm.fileExists(atPath: copy.path) { try fm.removeItem(at: copy) }
    }
}
