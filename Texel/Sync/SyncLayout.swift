import Foundation

/// Where things go in the sync folder (format 2, kestrel-windows docs/sync-format.md): folders and names a person can
/// read, each file's SHA-256 kept in its name in brackets so the same bytes are never stored twice and any device can
/// find a file whatever its folder or title.
///
///     Read me.txt
///     Devices/<device name> [<device UUID>]/catalog.json, miis.json, 3ds-extdata.json
///     Games/<console>/<title> [<hash>].<ext>                       (a game of several files: Games/<console>/<title>/…)
///     Saves/<console>/<title>/<what> - <device> - <date> [<hash>].<ext>
///     <any of those>.part-<n>                                       (files over 32 MB, as in format 1)
///
/// Format 1's flat names (`device-<UUID>.json`, `rom-<hash>`, `save-<UUID>-<hash>` …) are still read: a blob is found
/// by its hash wherever it is, and the first sync after updating moves this device's own files into place.
enum SyncLayout {
    enum CatalogKind: CaseIterable {
        case main, miis, extdata

        var file: String {
            switch self {
            case .main: "catalog.json"
            case .miis: "miis.json"
            case .extdata: "3ds-extdata.json"
            }
        }

        var legacyPrefix: String {
            switch self {
            case .main: "device-"
            case .miis: "wii-miis-"
            case .extdata: "3ds-extdata-"
            }
        }
    }

    /// The small files beside a catalog (SyncOnRequest).
    enum SideKind: String, CaseIterable {
        case wants, offers, saves
        var file: String { rawValue + ".json" }
    }

    static let readMe = "Read me.txt"
    static let devices = "Devices"
    static let games = "Games"
    static let saves = "Saves"

    /// One folder or file name from free text (a title, a device name): no path separators or characters Windows
    /// refuses, no leading dot, no trailing dot or space, at most 80 characters and
    /// `bytes` bytes. File systems allow 255 bytes for a whole name, hash and all, and a Japanese letter is 3, an emoji up
    /// to 25.
    static func clean(_ text: String, fallback: String = "Untitled", bytes: Int = 120) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var result = String(String.UnicodeScalarView(text.unicodeScalars.map { banned.contains($0) ? " " : $0 }))
        result = result.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        if result.count > 80 { result = String(result.prefix(80)) }
        while result.utf8.count > bytes { result.removeLast() }
        while let last = result.last, last == "." || last == " " { result.removeLast() }
        while let first = result.first, first == "." || first == " " { result.removeFirst() }
        if result.isEmpty { return fallback }
        let reserved = ["CON", "PRN", "AUX", "NUL"] + (1...9).flatMap { ["COM\($0)", "LPT\($0)"] }
        return reserved.contains(result.uppercased()) ? result + "_" : result
    }

    static func deviceFolder(name: String, id: UUID) -> String {
        devices + "/" + clean(name, fallback: "Device") + " [" + id.uuidString + "]"
    }

    static func catalog(_ kind: CatalogKind, deviceName: String, id: UUID) -> String {
        deviceFolder(name: deviceName, id: id) + "/" + kind.file
    }

    /// The device name in a catalog's folder ("Devices/iPhone [<id>]/…"), or a stand-in for the old flat names.
    static func deviceName(in path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 3, let open = parts[1].range(of: " [", options: .backwards) else { return "Older device".localized }
        return String(parts[1][..<open.lowerBound])
    }

    /// Which catalog a listed path is, in either format, or nil.
    static func parseCatalog(_ path: String) -> (kind: CatalogKind, id: UUID)? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 1 {
            let name = parts[0]
            // Longer prefixes first: "3ds-extdata-" and "wii-miis-" before "device-".
            for kind in CatalogKind.allCases where name.hasPrefix(kind.legacyPrefix) && name.hasSuffix(".json") {
                if let id = UUID(uuidString: String(name.dropFirst(kind.legacyPrefix.count).dropLast(5))),
                   name == kind.legacyPrefix + id.uuidString + ".json" { return (kind, id) }
            }
            return nil
        }
        guard parts.count == 3, parts[0] == devices, let kind = CatalogKind.allCases.first(where: { $0.file == parts[2] }),
              parts[1].hasSuffix("]"), let open = parts[1].range(of: " [", options: .backwards) else { return nil }
        let text = String(parts[1][open.upperBound...].dropLast())
        guard let id = UUID(uuidString: text), text == id.uuidString else { return nil }
        return (kind, id)
    }

    /// Which of the small files beside a catalog a listed path is, or nil.
    static func parseSide(_ path: String) -> (kind: SideKind, id: UUID)? {
        guard let slash = path.lastIndex(of: "/") else { return nil }
        let file = String(path[path.index(after: slash)...])
        guard let kind = SideKind.allCases.first(where: { $0.file == file }),
              let catalog = parseCatalog(String(path[..<slash]) + "/" + CatalogKind.main.file) else { return nil }
        return (kind, catalog.id)
    }

    /// A blob's path without a `.part-<n>` suffix, and the part number if it had one.
    static func base(_ path: String) -> (base: String, part: Int?) {
        guard let range = path.range(of: ".part-", options: .backwards) else { return (path, nil) }
        let number = path[range.upperBound...]
        guard let part = Int(number), String(part) == number, part >= 0 else { return (path, nil) }
        return (String(path[..<range.lowerBound]), part)
    }

    private static func isHash<S: StringProtocol>(_ text: S) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// The SHA-256 a blob's name carries (format 2: `… [<hash>].ext`; format 1: `rom-<hash>`, `…save-<UUID>-<hash>`).
    static func hash(in basePath: String) -> String? {
        let name = basePath.split(separator: "/").last.map(String.init) ?? basePath
        if !basePath.contains("/") {
            if name.hasPrefix("rom-") { let hash = name.dropFirst(4); return isHash(hash) ? String(hash) : nil }
            for prefix in ["save-", "wii-miis-save-", "3ds-extdata-save-"] where name.hasPrefix(prefix) {
                let rest = name.dropFirst(prefix.count) // <UUID>-<hash>
                guard rest.count == 36 + 1 + 64, UUID(uuidString: String(rest.prefix(36))) != nil else { continue }
                let hash = rest.suffix(64)
                return isHash(hash) ? String(hash) : nil
            }
            return nil
        }
        guard let open = name.range(of: " [", options: .backwards) else { return nil }
        let rest = name[open.upperBound...]
        guard let close = rest.firstIndex(of: "]") else { return nil }
        let hash = rest[..<close]
        return isHash(hash) ? String(hash) : nil
    }

    /// Format 1's flat names, which the first sync after updating moves into folders.
    static func isLegacy(_ basePath: String) -> Bool { !basePath.contains("/") }

    /// Whether a path is somewhere a device may delete an unused file (saves only; games are shared and kept).
    static func isSave(_ basePath: String) -> Bool {
        basePath.hasPrefix(saves + "/") || (isLegacy(basePath) && !basePath.hasPrefix("rom-") && hash(in: basePath) != nil)
    }

    private static func console(_ system: String) -> String {
        clean(GameSystem(rawValue: system)?.name ?? system, fallback: "Other")
    }

    /// `name` split before its extension ("Game.sfc" -> ("Game", ".sfc")); no extension for names without one.
    private static func split(_ name: String) -> (stem: String, ext: String) {
        let url = URL(fileURLWithPath: name)
        let ext = url.pathExtension
        guard !ext.isEmpty, ext.count <= 12 else { return (name, "") }
        return (url.deletingPathExtension().lastPathComponent, "." + clean(ext, fallback: "bin", bytes: 24))
    }

    /// A game file: `Games/<console>/<title> [<hash>].<ext>`, or for a game of several files
    /// `Games/<console>/<title>/<folders>/<file> [<hash>].<ext>`.
    static func game(system: String, title: String, file: String, multiFile: Bool, hash: String) -> String {
        var path = games + "/" + console(system) + "/"
        if multiFile {
            let folders = file.split(separator: "/").dropLast().map { clean(String($0), fallback: "Folder") }
            path += clean(title) + "/" + folders.map { $0 + "/" }.joined()
            let (stem, ext) = split(String(file.split(separator: "/").last ?? "file"))
            return path + clean(stem, fallback: "File") + " [" + hash + "]" + ext
        }
        let (_, ext) = split(file)
        return path + clean(title) + " [" + hash + "]" + ext
    }

    private static let stamp: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm"
        return format
    }()

    /// A save file: `Saves/<console>/<title>/<what> - <device> - <date> [<hash>].<ext>`. `file` is the slot's file key
    /// ("sav", "state", "png", "save", or a path inside a save folder).
    static func save(system: String?, title: String, slot: String, file: String, device: String, date: Date, hash: String) -> String {
        // Saves that belong to a console rather than one game (Wii Miis, 3DS extra data): Saves/Console storage/.
        let folder = saves + "/" + (system.map { console($0) + "/" + clean(title) } ?? "Console storage") + "/"
        var what = SyncSlot.title(slot)
        let ext: String
        switch file {
        case "sav": ext = ".sav"
        case "state": ext = ".state"
        case "png": ext = ".png"
        case "save": ext = ""
        default:
            let (stem, fileExt) = split(String(file.split(separator: "/").last ?? "file"))
            what += " · " + stem
            ext = fileExt
        }
        return folder + clean(what, fallback: "Save", bytes: 72) + " - " + clean(device, fallback: "Device", bytes: 56) + " - " + stamp.string(from: date)
            + " [" + hash + "]" + ext
    }

    /// A BIOS, texture pack or manual file: `<kind folder>/<its folders>/<name> [<hash>].<ext>`, the folders being the
    /// same as on the device (console and game folders for packs and manuals).
    static func extra(_ kind: SyncExtraKind, path: String, hash: String) -> String {
        let parts = path.split(separator: "/").map { clean(String($0), fallback: "File") }
        let (stem, ext) = split(String(path.split(separator: "/").last ?? "file"))
        return ([kind.syncFolder] + parts.dropLast()).joined(separator: "/") + "/" + clean(stem, fallback: "File") + " [" + hash + "]" + ext
    }

    /// Whether a path is in one of the extras' folders (a device may remove a file there once no catalog names it).
    static func isExtra(_ basePath: String) -> Bool {
        SyncExtraKind.allCases.contains { basePath.hasPrefix($0.syncFolder + "/") }
    }

    static let readMeText = """
    Kestrel Lab sync folder
    =======================

    Kestrel Lab on your iPhone and PC keeps your games and saves here, so every device can play them.

    Games/          your games, one folder per console
    Saves/          battery saves and save states, one folder per game
    BIOS/           BIOS, firmware and keys you added (Settings › System files)
    Texture packs/  HD texture packs, when that switch is on in Cloud Sync settings
    Manuals/        game manuals
    Devices/        what each device has (its catalog); each device only writes its own

    The code in [brackets] at the end of each name is the file's fingerprint (SHA-256): Kestrel Lab finds files by it,
    so you can rename folders or titles, but keep the [code]. Files ending in .part-0, .part-1 … are pieces of a big
    file. Please don't edit the files in Devices; delete this folder only if you want to start syncing from scratch.
    """
}
