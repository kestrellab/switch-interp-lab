import Foundation
import Observation

/// HD texture packs the player adds from the Files app. Each core loads replacements from its own folder, named by the
/// game's ID; Texel copies a pack there and turns on the core's texture loading for that game.
///
/// | Console | Folder (under Application Support/System) | Pack named by |
/// |---|---|---|
/// | GameCube, Wii | `User/Load/Textures/<ID>` (Dolphin) | disc ID, `GALE01` (or its first three characters) |
/// | PlayStation 2 | `pcsx2/textures/<serial>/replacements` (ARMSX2) | `SLUS-20946` |
/// | PSP | `PPSSPP/PSP/TEXTURES/<ID>` | `ULUS10041` |
/// | 3DS | `Azahar/load/textures/<title ID>` | `0004000000030800` |
/// | Nintendo 64 | `Mupen64plus/hires_texture/<name>` (GLideN64), caches in `Mupen64plus/cache` | header name, `SUPER MARIO 64` |
///
/// Each of those folders is a link to a folder under Documents/Texture Packs, so the packs show in the Files app and a
/// pack copied in there is used as it is (`linkFolders()`).
enum TexturePacks {
    static func supports(_ system: GameSystem) -> Bool {
        [.gamecube, .wii, .ps2, .psp, .n3ds, .n64].contains(system)
    }

    private static var system: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "System", directoryHint: .isDirectory)
    }

    /// The folder that holds every pack for this console: its folder under Files › Texture Packs. This is where packs
    /// are added, found and removed; the core reaches it through the link at `coreRoot(for:)`.
    static func root(for console: GameSystem) -> URL? {
        folderName(console).map { filesFolder.appending(path: $0, directoryHint: .isDirectory) }
    }

    /// Where the console's core reads packs from: a link to `root(for:)` (`linkFolders()`).
    static func coreRoot(for console: GameSystem) -> URL? {
        switch console {
        case .gamecube, .wii: system.appending(path: "User/Load/Textures", directoryHint: .isDirectory)
        case .ps2: system.appending(path: "pcsx2/textures", directoryHint: .isDirectory)
        case .psp: system.appending(path: "PPSSPP/PSP/TEXTURES", directoryHint: .isDirectory)
        case .n3ds: system.appending(path: "Azahar/load/textures", directoryHint: .isDirectory)
        case .n64: system.appending(path: "Mupen64plus/hires_texture", directoryHint: .isDirectory)
        default: nil
        }
    }

    /// Where N64 ready-made caches, `<name>_HIRESTEXTURES.htc` (or `.hts`), are kept: next to the PNG folders.
    static var n64CacheRoot: URL { filesFolder.appending(path: "Nintendo 64", directoryHint: .isDirectory) }

    /// Where GLideN64 looks for those caches and saves the one it builds from a folder of PNGs: a link to the same
    /// Files folder.
    private static var coreN64CacheRoot: URL { system.appending(path: "Mupen64plus/cache", directoryHint: .isDirectory) }

    // MARK: Files app

    /// Kestrel Lab › Texture Packs in the Files app.
    static var filesFolder: URL { URL.documentsDirectory.appending(path: "Texture Packs", directoryHint: .isDirectory) }

    /// The console's folder under Texture Packs. GameCube and Wii share one, as Dolphin does.
    static func folderName(_ console: GameSystem) -> String? {
        switch console {
        case .gamecube, .wii: "GameCube and Wii"
        case .ps2: "PlayStation 2"
        case .psp: "PSP"
        case .n3ds: "3DS"
        case .n64: "Nintendo 64"
        default: nil
        }
    }

    private static let linkLock = NSLock()

    /// Makes each core's texture folder a link to its console's folder under Texture Packs, moving packs added before
    /// over. Called when the app becomes active and before a game with packs starts. Moves stay on one volume, so
    /// they are renames, not copies. Links are relative, so they survive the app's container moving on an update.
    static func linkFolders() {
        linkLock.lock()
        defer { linkLock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: filesFolder, withIntermediateDirectories: true)
        writeReadMe()
        for console in [GameSystem.gamecube, .ps2, .psp, .n3ds, .n64] {
            guard let shown = root(for: console), let core = coreRoot(for: console) else { continue }
            try? fm.createDirectory(at: shown, withIntermediateDirectories: true)
            link(core, to: shown)
            if console == .n64 { link(coreN64CacheRoot, to: shown) }
        }
    }

    private static func link(_ place: URL, to shown: URL) {
        let fm = FileManager.default
        // `.path`, not `path()`: the latter keeps a folder URL's trailing slash, and "link/" means the folder the link
        // points to, not the link. Checking (or removing) that would act on the packs themselves.
        let path = place.standardizedFileURL.path
        try? fm.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        let expected = relativePath(from: place.deletingLastPathComponent(), to: shown)
        // attributesOfItem describes a link itself, without following it.
        switch (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType {
        case .typeSymbolicLink?:
            if let target = try? fm.destinationOfSymbolicLink(atPath: path), target == expected { return }
            // A link that points elsewhere (or nowhere): remove the link only. It has no trailing slash, so it
            // isn't followed.
            guard (try? fm.removeItem(atPath: path)) != nil else { return }
        case .typeDirectory?:
            // A real folder from before: move its packs over; keep it if anything couldn't move, so nothing is lost.
            moveContents(of: place, into: shown)
            let left = ((try? fm.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }
            guard left.isEmpty, (try? fm.removeItem(atPath: path)) != nil else { return }
        case nil:
            break
        default:
            // A file in the way: leave it.
            return
        }
        try? fm.createSymbolicLink(atPath: path, withDestinationPath: expected)
    }

    /// Moves everything in `source` into `destination`, folder by folder. A file already in the destination stays.
    private static func moveContents(of source: URL, into destination: URL) {
        let fm = FileManager.default
        guard !samePath(source, destination) else { return }
        for item in (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] {
            let target = destination.appending(path: item.lastPathComponent)
            if !fm.fileExists(atPath: target.path) {
                try? fm.moveItem(at: item, to: target)
            } else if isDirectory(item), isDirectory(target) {
                moveContents(of: item, into: target)
                if ((try? fm.contentsOfDirectory(atPath: item.path)) ?? []).isEmpty { try? fm.removeItem(at: item) }
            }
        }
    }

    /// A path from one folder to another, through their shared parent ("../../../Documents/Texture Packs/PSP").
    private static func relativePath(from folder: URL, to target: URL) -> String {
        let from = folder.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let to = target.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        var shared = 0
        while shared < min(from.count, to.count), from[shared] == to[shared] { shared += 1 }
        guard shared > 1 else { return target.resolvingSymlinksInPath().standardizedFileURL.path }
        return (Array(repeating: "..", count: from.count - shared) + to[shared...]).joined(separator: "/")
    }

    private static func writeReadMe() {
        let file = filesFolder.appending(path: "Read me.txt")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let text = """
        Kestrel Lab texture packs

        HD texture packs replace a game's textures with sharper ones. Kestrel Lab doesn't come with any:         add packs you have made or have the right to use. Each console has a folder here, and the emulator reads it         directly, so a pack copied in is used as it is and takes no extra space.

        Put each pack in its console's folder, in a folder named by the game:
        • GameCube and Wii: the game's ID, for example GALE01 (or its first three characters, GAL).
        • PlayStation 2: the game's serial, for example SLUS-20946, with the pictures in a "replacements" folder inside.
        • PSP: the game's ID, for example ULUS10041.
        • 3DS: the game's 16-digit title ID, for example 0004000000030800.
        • Nintendo 64: the name inside the game file, as GLideN64 packs use, for example SUPER MARIO 64.         A ready-made cache goes next to the folders, named the same way: SUPER MARIO 64_HIRESTEXTURES.htc (or .hts).         The first start with a folder of pictures can take a while; Kestrel Lab then saves a .htc here to start faster.

        Then turn on HD textures in the game's Game settings. Add HD texture pack there does the naming for you:         pick a folder or a .zip and it is copied here under the right name.

        Big packs need a lot of memory. If a game closes or stutters with a pack, try a smaller one or turn HD textures off.
        """
        try? Data(text.utf8).write(to: file, options: .atomic)
    }

    /// Whether a folder name is a game ID the console's packs use.
    static func isGameID(_ name: String, for console: GameSystem) -> Bool {
        let pattern: String
        switch console {
        case .gamecube, .wii: pattern = #"^[A-Z0-9]{6}$|^[A-Z0-9]{3}$"#
        case .ps2: pattern = #"^[A-Z]{4}-\d{5}$"#
        case .psp: pattern = #"^[A-Z]{4}\d{5}$"#
        case .n3ds: pattern = #"^[0-9A-Fa-f]{16}$"#
        default: return false
        }
        return name.range(of: pattern, options: .regularExpression) != nil
    }

    /// The game's ID as its console's packs name it, read from the game file. Nil when the file doesn't say (a 3DS
    /// .cia, a disc in an unknown container); the pack's own folder name is used then.
    static func gameID(for game: Game, file: URL) -> String? {
        switch game.system {
        case .gamecube, .wii:
            return GameIdentifier.serial(primary: file, extras: (try? DiscFiles.companions(of: file)) ?? [], system: game.system)
        case .psp:
            return GameIdentifier.serial(primary: file, extras: [], system: .psp)
        case .ps2:
            // "SLUS20946" → "SLUS-20946", as PCSX2 names texture folders.
            guard let serial = GameIdentifier.serial(primary: file, extras: (try? DiscFiles.companions(of: file)) ?? [], system: .ps2),
                  serial.count == 9 else { return nil }
            return serial.prefix(4) + "-" + serial.dropFirst(4)
        case .n3ds:
            return threeDSTitleID(file).map { String(format: "%016llX", $0) }
        case .n64:
            return n64HeaderName(file)
        default:
            return nil
        }
    }

    /// The name in an N64 cartridge header (20 characters at 0x20, trailing spaces dropped), which GLideN64 names a
    /// game's pack folder and caches by, with ':' made '-' as GLideN64 does. Reads all three byte orders.
    static func n64HeaderName(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 0x40), data.count == 0x40 else { return nil }
        var bytes = [UInt8](data)
        switch (bytes[0], bytes[1]) {
        case (0x80, 0x37): break
        case (0x37, 0x80):
            for index in stride(from: 0, to: bytes.count - 1, by: 2) { bytes.swapAt(index, index + 1) }
        case (0x40, 0x12):
            for index in stride(from: 0, to: bytes.count - 3, by: 4) {
                bytes.swapAt(index, index + 3)
                bytes.swapAt(index + 1, index + 2)
            }
        default: return nil
        }
        var name = Array(bytes[0x20..<0x34])
        if let end = name.firstIndex(of: 0) { name = Array(name[..<end]) }
        while name.last == 0x20 { name.removeLast() }
        // GLideN64 reads the name as text in the C locale; other bytes don't make a usable folder name.
        guard !name.isEmpty, name.allSatisfy({ (0x20..<0x7F).contains($0) }) else { return nil }
        return String(decoding: name, as: UTF8.self).replacingOccurrences(of: ":", with: "-")
    }

    /// A .3ds/.cci image's media ID or a .cxi's program ID: the title ID Azahar names texture folders by.
    private static func threeDSTitleID(_ url: URL) -> UInt64? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 0x200), header.count == 0x200 else { return nil }
        let magic = String(decoding: header[0x100..<0x104], as: UTF8.self)
        let offset: Int
        switch magic {
        case "NCSD": offset = 0x108
        case "NCCH": offset = 0x118
        default: return nil
        }
        return header[offset..<offset + 8].enumerated().reduce(UInt64(0)) { $0 | (UInt64($1.element) << (8 * UInt64($1.offset))) }
    }

    /// Packs already installed for the game: its own ID's folder, plus a three-character GameCube/Wii folder, plus an
    /// N64 game's ready-made caches.
    static func installed(for game: Game, file: URL) -> [String] {
        guard let root = root(for: game.system), let id = gameID(for: game, file: file) else { return [] }
        if game.system == .n64 {
            let caches = n64CacheFiles(id).filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.lastPathComponent)
            let folder = root.appending(path: id, directoryHint: .isDirectory)
            let hasFolder = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).contains { !$0.hasPrefix(".") }
            return (hasFolder ? [id] : []) + caches
        }
        var names = [id]
        if [.gamecube, .wii].contains(game.system) { names.append(String(id.prefix(3))) }
        return names.filter { name in
            let folder = root.appending(path: name, directoryHint: .isDirectory)
            return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).contains { !$0.hasPrefix(".") }
        }
    }

    enum InstallError: LocalizedError {
        case unknownGame, empty, wholeFolder, notDownloaded

        var errorDescription: String? {
            switch self {
            case .unknownGame:
                "Kestrel Lab couldn't tell which game this pack is for. Name its folder with the game's ID (for example GALE01, SLUS-20946, ULUS10041 or a 3DS title ID) and add it again. An N64 pack is matched by the name inside the game file; Kestrel Lab couldn't read it from this one."
            case .empty: "There are no textures in it."
            case .wholeFolder: "That is a whole Texture Packs folder. Choose the pack's own folder inside it."
            case .notDownloaded: "Some of the pack's files are still in iCloud and didn't download. Open the folder in Files, wait for the files to download, then add it again."
            }
        }
    }

    /// What `install` put in place: the name the pack went under, the pack's own name when that was different, and
    /// how many files it has.
    struct Installed: Sendable {
        let name: String
        let packName: String?
        let files: Int
    }

    /// A pack picked by the player, unpacked if it was an archive and checked against the game, waiting to be
    /// installed (or dropped). Holds the picked file's access until `finish()`.
    final class PreparedPack: @unchecked Sendable {
        let source: URL
        private let access: Bool
        var folder: URL
        var staging: URL?
        var move = false
        var inPlace = false
        /// The name the pack says it is for (its folder, or an N64 cache's name), when it says one.
        var packName: String?
        /// The game's own name as its console's packs use it.
        var gameName: String?
        var system: GameSystem = .n64

        init(source: URL, access: Bool) {
            self.source = source
            self.access = access
            folder = source
        }

        /// Whether the pack names a different game.
        var mismatch: Bool {
            guard let packName, let gameName else { return false }
            if packName.caseInsensitiveCompare(gameName) == .orderedSame { return false }
            // Dolphin also reads a pack named by the first three characters of the ID (all regions of a game).
            if [.gamecube, .wii].contains(system), packName.count == 3, gameName.uppercased().hasPrefix(packName.uppercased()) { return false }
            return true
        }

        func finish() {
            if let staging { try? FileManager.default.removeItem(at: staging) }
            staging = nil
            if access { source.stopAccessingSecurityScopedResource() }
        }
    }

    /// Unpacks an archive, fetches files still in iCloud and reads which game the pack is for. Nothing is copied yet.
    static func prepare(_ source: URL, for game: Game, file: URL, access: Bool,
                        progress: @escaping (String) -> Void = { _ in }) throws -> PreparedPack {
        let fm = FileManager.default
        linkFolders()
        let pack = PreparedPack(source: source, access: access)
        pack.system = game.system
        do {
            guard root(for: game.system) != nil else { throw InstallError.unknownGame }
            pack.inPlace = isInside(source, filesFolder)
            if pack.inPlace, isConsoleFolder(source) { throw InstallError.wholeFolder }
            try downloadFromICloud(source, progress: progress)
            pack.move = pack.inPlace
            // An N64 .htc cache is itself gzip data: copy it as it is, don't unpack it.
            if let kind = ArchiveKind.detect(source), !isDirectory(source), !isN64Cache(source) {
                progress("Unpacking the texture pack…".localized)
                let staging = fm.temporaryDirectory.appending(path: "TexturePack-" + UUID().uuidString, directoryHint: .isDirectory)
                pack.staging = staging
                try ArchiveExtractor.extract(source, kind: kind, to: staging)
                pack.folder = staging
                pack.move = true
            }
            pack.gameName = gameID(for: game, file: file)
            pack.packName = packName(of: pack)
            return pack
        } catch {
            pack.finish()
            throw error
        }
    }

    /// The name a pack gives for its game: an ID-named folder, or for N64 a cache's name or the pack's folder name.
    private static func packName(of pack: PreparedPack) -> String? {
        let folder = pack.folder
        guard pack.system == .n64 else { return idFolder(in: folder, console: pack.system, depth: 2)?.lastPathComponent }
        for cache in n64Caches(in: folder) {
            let name = cache.deletingPathExtension().lastPathComponent
            if let range = name.range(of: "_HIRESTEXTURES", options: [.caseInsensitive, .backwards]) {
                return String(name[..<range.lowerBound])
            }
        }
        guard isDirectory(folder), hasPNGs(folder) else { return nil }
        if let gameName = pack.gameName, self.folder(named: gameName, in: folder, depth: 2) != nil { return gameName }
        let content = singleWrapper(folder) ?? folder
        // An unpacked archive with no folder of its own says nothing about its game.
        if let staging = pack.staging, samePath(content, staging) { return nil }
        return content.lastPathComponent
    }

    /// Copies (or moves) a prepared pack into the console's texture folder. A pack for another game that the player
    /// chose to add anyway goes under this game's own name, so the game uses it and lists it.
    static func install(_ pack: PreparedPack, for game: Game, file: URL,
                        progress: @escaping (String) -> Void = { _ in }) throws -> Installed {
        let fm = FileManager.default
        guard let root = root(for: game.system) else { throw InstallError.unknownGame }
        let copier = Copier(move: pack.move, progress: progress)
        let other = pack.mismatch ? pack.packName : nil
        if game.system == .n64 {
            let done = try installN64(pack.folder, root: root, file: file, copier: copier)
            return Installed(name: done.name, packName: other, files: done.files)
        }

        // A folder named by the game's ID, at most two levels down, is the pack itself; otherwise its contents go
        // under the ID read from the game file.
        let id: String
        let content: URL
        if let named = idFolder(in: pack.folder, console: game.system, depth: 2) {
            id = (pack.mismatch ? pack.gameName : nil) ?? named.lastPathComponent
            content = named
        } else if let own = pack.gameName {
            id = own
            content = singleWrapper(pack.folder) ?? pack.folder
        } else {
            throw InstallError.unknownGame
        }
        guard hasFiles(content) else { throw InstallError.empty }

        // PCSX2 reads a game's replacements from a "replacements" folder inside the serial's.
        var destination = root.appending(path: id, directoryHint: .isDirectory)
        if game.system == .ps2, !fm.fileExists(atPath: content.appending(path: "replacements").path) {
            destination = destination.appending(path: "replacements", directoryHint: .isDirectory)
        }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        try copier.merge(content, into: destination)
        if pack.inPlace { removeEmptyFolders(content, keeping: destination) }
        return Installed(name: id, packName: other, files: copier.files)
    }

    // MARK: Pack names shown in Game settings

    private static func nameKey(_ id: UUID) -> String { "texturePack.packName." + id.uuidString }

    /// The pack's own name, kept when it was added to a game with a different name.
    static func packName(for game: Game) -> String? { UserDefaults.standard.string(forKey: nameKey(game.id)) }

    static func setPackName(_ name: String?, for game: Game) {
        if let name { UserDefaults.standard.set(name, forKey: nameKey(game.id)) }
        else { UserDefaults.standard.removeObject(forKey: nameKey(game.id)) }
    }

    /// N64: a folder of PNGs (Rice format, under the game's header name) and/or a ready-made .htc/.hts cache.
    /// The cache is renamed to `<name>_HIRESTEXTURES.<ext>`, the only name GLideN64 looks for.
    private static func installN64(_ source: URL, root: URL, file: URL, copier: Copier) throws -> Installed {
        let fm = FileManager.default
        guard let id = n64HeaderName(file) else { throw InstallError.unknownGame }
        var added = false
        for cache in n64Caches(in: source) {
            try fm.createDirectory(at: n64CacheRoot, withIntermediateDirectories: true)
            try copier.place(cache, at: n64CacheRoot.appending(path: id + "_HIRESTEXTURES." + cache.pathExtension.lowercased()))
            added = true
        }
        if isDirectory(source), hasPNGs(source) {
            let content = folder(named: id, in: source, depth: 2) ?? singleWrapper(source) ?? source
            let destination = root.appending(path: id, directoryHint: .isDirectory)
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            try copier.merge(content, into: destination) { isN64Cache($0) }
            if copier.move { removeEmptyFolders(content, keeping: destination) }
            added = true
        }
        guard added else { throw InstallError.empty }
        return Installed(name: id, packName: nil, files: copier.files)
    }

    /// Copies (or moves) files one by one, counting them for the progress line.
    private final class Copier {
        let move: Bool
        let progress: (String) -> Void
        private(set) var files = 0
        private var lastReport = Date.distantPast

        init(move: Bool, progress: @escaping (String) -> Void) {
            self.move = move
            self.progress = progress
        }

        /// Every file into the destination, replacing files of the same name, so a pack can be updated in place.
        func merge(_ source: URL, into destination: URL, skipping skip: (URL) -> Bool = { _ in false }) throws {
            let fm = FileManager.default
            for item in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey]) {
                let name = item.lastPathComponent
                guard !name.hasPrefix("."), name != "__MACOSX", !skip(item) else { continue }
                let target = destination.appending(path: name)
                if TexturePacks.isDirectory(item) {
                    // The destination itself (a pack chosen from its parent folder): leave it where it is.
                    if TexturePacks.samePath(item, destination) { continue }
                    try fm.createDirectory(at: target, withIntermediateDirectories: true)
                    try merge(item, into: target, skipping: skip)
                } else {
                    try place(item, at: target)
                }
            }
        }

        func place(_ item: URL, at target: URL) throws {
            let fm = FileManager.default
            // Already there (a pack picked from where it is installed): never delete it to copy it onto itself.
            if TexturePacks.samePath(item, target) { count(); return }
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            if move { try fm.moveItem(at: item, to: target) } else { try fm.copyItem(at: item, to: target) }
            count()
        }

        private func count() {
            files += 1
            if Date().timeIntervalSince(lastReport) > 0.25 {
                lastReport = Date()
                progress(String(format: "Copying the texture pack… %d files".localized, files))
            }
        }
    }

    private static func samePath(_ a: URL, _ b: URL) -> Bool {
        a.resolvingSymlinksInPath().standardizedFileURL.path == b.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func isInside(_ item: URL, _ folder: URL) -> Bool {
        let parent = folder.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let path = item.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return path.count > parent.count && Array(path.prefix(parent.count)) == parent
    }

    /// Texture Packs itself, or one console's folder in it: picking one of those would sweep up every game's pack.
    private static func isConsoleFolder(_ item: URL) -> Bool {
        samePath(item, filesFolder) || samePath(item.deletingLastPathComponent(), filesFolder)
    }

    /// Removes folders a moved pack left empty, up to (not including) the console's folder.
    private static func removeEmptyFolders(_ folder: URL, keeping kept: URL) {
        let fm = FileManager.default
        guard isInside(folder, filesFolder), !isConsoleFolder(folder), !samePath(folder, kept), !isInside(kept, folder) else { return }
        let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        while let item = walker?.nextObject() as? URL {
            if (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, !item.lastPathComponent.hasPrefix(".") { return }
        }
        try? fm.removeItem(at: folder)
    }

    /// Files in iCloud Drive that aren't on the iPhone yet show as hidden ".name.icloud" stand-ins and would be
    /// skipped. Ask for them all and wait until they're here (or give up after a while with no progress).
    private static func downloadFromICloud(_ source: URL, progress: (String) -> Void) throws {
        let fm = FileManager.default
        func pending() -> [URL] {
            var list: [URL] = []
            let parent = isDirectory(source) ? source : source.deletingLastPathComponent()
            let walker = fm.enumerator(at: parent, includingPropertiesForKeys: nil)
            while let item = walker?.nextObject() as? URL {
                let name = item.lastPathComponent
                guard name.hasPrefix("."), name.hasSuffix(".icloud") else { continue }
                let real = item.deletingLastPathComponent().appending(path: String(name.dropFirst().dropLast(".icloud".count)))
                if isDirectory(source) || samePath(real, source) { list.append(real) }
            }
            return list
        }
        var waiting = pending()
        guard !waiting.isEmpty else { return }
        for item in waiting { try? fm.startDownloadingUbiquitousItem(at: item) }
        var lastCount = waiting.count
        var lastChange = Date()
        while !waiting.isEmpty {
            progress(String(format: "Downloading from iCloud… %d files to go".localized, waiting.count))
            Thread.sleep(forTimeInterval: 1)
            waiting = pending()
            if waiting.count < lastCount { lastCount = waiting.count; lastChange = Date() }
            if Date().timeIntervalSince(lastChange) > 120 { throw InstallError.notDownloaded }
        }
    }

    private static func n64CacheFiles(_ id: String) -> [URL] {
        ["htc", "hts"].map { n64CacheRoot.appending(path: id + "_HIRESTEXTURES." + $0) }
    }

    /// Whether the game has a ready-made .hts cache: GLideN64 reads one only with its file storage on.
    static func hasN64FileStorageCache(_ file: URL) -> Bool {
        guard let id = n64HeaderName(file) else { return false }
        return FileManager.default.fileExists(atPath: n64CacheRoot.appending(path: id + "_HIRESTEXTURES.hts").path)
    }

    /// Core options an N64 game's pack needs beyond turning packs on: GLideN64 reads an .hts cache only with
    /// file storage on (which also loads textures as they're needed instead of all at once).
    static func coreOptions(for game: Game, file: URL, enabled: Bool) -> [String: String] {
        guard enabled, game.system == .n64, hasN64FileStorageCache(file) else { return [:] }
        return ["mupen64plus-EnableEnhancedHighResStorage": "True"]
    }

    private static func isN64Cache(_ url: URL) -> Bool { ["htc", "hts"].contains(url.pathExtension.lowercased()) }

    /// The pack's .htc and .hts files (the source itself when it is one), at most one of each.
    private static func n64Caches(in source: URL) -> [URL] {
        if !isDirectory(source) { return isN64Cache(source) ? [source] : [] }
        var found: [String: URL] = [:]
        let walker = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        while let item = walker?.nextObject() as? URL {
            guard isN64Cache(item), (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let ext = item.pathExtension.lowercased()
            // Prefer a file GLideN64 made (named …_HIRESTEXTURES) over any other.
            if found[ext] == nil || item.lastPathComponent.uppercased().contains("_HIRESTEXTURES") { found[ext] = item }
        }
        return Array(found.values)
    }

    private static func hasPNGs(_ folder: URL) -> Bool {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        while let item = walker?.nextObject() as? URL {
            if item.pathExtension.lowercased() == "png" { return true }
        }
        return false
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// A folder with this name (any case), at most `depth` levels down.
    private static func folder(named name: String, in folder: URL, depth: Int) -> URL? {
        if folder.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame { return folder }
        guard depth > 0 else { return nil }
        for child in subfolders(folder) {
            if let found = self.folder(named: name, in: child, depth: depth - 1) { return found }
        }
        return nil
    }

    /// Removes the game's packs.
    static func remove(for game: Game, file: URL) {
        setPackName(nil, for: game)
        guard let root = root(for: game.system) else { return }
        if game.system == .n64, let id = gameID(for: game, file: file) {
            try? FileManager.default.removeItem(at: root.appending(path: id, directoryHint: .isDirectory))
            for cache in n64CacheFiles(id) { try? FileManager.default.removeItem(at: cache) }
            return
        }
        for name in installed(for: game, file: file) {
            try? FileManager.default.removeItem(at: root.appending(path: name, directoryHint: .isDirectory))
        }
    }

    private static func idFolder(in folder: URL, console: GameSystem, depth: Int) -> URL? {
        if isGameID(folder.lastPathComponent, for: console) { return folder }
        guard depth > 0 else { return nil }
        for child in subfolders(folder) {
            if let found = idFolder(in: child, console: console, depth: depth - 1) { return found }
        }
        return nil
    }

    /// An archive's one top-level folder, which packs often wrap everything in.
    private static func singleWrapper(_ folder: URL) -> URL? {
        let items = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent != "__MACOSX" }
        guard items.count == 1, items[0].hasDirectoryPath else { return nil }
        return items[0]
    }

    private static func subfolders(_ folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && !$0.lastPathComponent.hasPrefix(".") }
    }

    private static func hasFiles(_ folder: URL) -> Bool {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        while let item = walker?.nextObject() as? URL {
            if (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { return true }
        }
        return false
    }

    /// ARMSX2 has no core option for texture replacement; its settings file has one. Set it for this game.
    static func setPS2Replacements(_ enabled: Bool, settings root: URL) {
        let file = root.appending(path: "pcsx2/inis/armsx2-libretro.ini")
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").components(separatedBy: "\n")
        let section = "[EmuCore/GS]", key = "LoadTextureReplacements"
        let value = "\(key) = \(enabled ? "true" : "false")"
        if let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == section }) {
            var index = start + 1
            while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("[") {
                if lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(key + " ") || lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(key + "=") {
                    lines[index] = value
                    try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
                    return
                }
                index += 1
            }
            lines.insert(value, at: start + 1)
        } else {
            if lines.last?.isEmpty == false { lines.append("") }
            lines += [section, value]
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}

/// Adds texture packs in the background, one game at a time, and keeps each game's progress and result while Game
/// settings is closed and reopened. A pack named for another game waits for the player's answer.
@MainActor @Observable
final class TexturePackInstaller {
    static let shared = TexturePackInstaller()

    enum State: Equatable {
        case working(String)
        case confirm(String)
        case added(String)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .working, .confirm: true
            default: false
            }
        }
    }

    private(set) var states: [UUID: State] = [:]
    @ObservationIgnored private var waiting: [UUID: TexturePacks.PreparedPack] = [:]

    func state(for game: Game) -> State? { states[game.id] }

    func start(_ url: URL, game: Game, file: URL) {
        guard states[game.id]?.isBusy != true else { return }
        let id = game.id
        states[id] = .working("Reading the texture pack…".localized)
        Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            let result = Result {
                try TexturePacks.prepare(url, for: game, file: file, access: access) { line in
                    Task { @MainActor in TexturePackInstaller.shared.progress(id, line) }
                }
            }
            await MainActor.run {
                switch result {
                case .success(let pack):
                    if pack.mismatch, let packName = pack.packName, let gameName = pack.gameName {
                        TexturePackInstaller.shared.waiting[id] = pack
                        TexturePackInstaller.shared.states[id] = .confirm(String(format: "This pack is for %@, but this game is %@. Add it anyway? It will be kept under %@.".localized, packName, gameName, gameName))
                    } else {
                        TexturePackInstaller.shared.commit(pack, game: game, file: file)
                    }
                case .failure(let error):
                    TexturePackInstaller.shared.states[id] = .failed(error.localizedDescription)
                }
            }
        }
    }

    /// The player's answer to a pack named for another game.
    func answer(addAnyway: Bool, game: Game, file: URL) {
        guard let pack = waiting.removeValue(forKey: game.id) else { return }
        if addAnyway {
            commit(pack, game: game, file: file)
        } else {
            pack.finish()
            states[game.id] = nil
        }
    }

    func clear(_ game: Game) {
        waiting.removeValue(forKey: game.id)?.finish()
        states[game.id] = nil
    }

    private func progress(_ id: UUID, _ line: String) {
        if case .working = states[id] { states[id] = .working(line) }
    }

    private func commit(_ pack: TexturePacks.PreparedPack, game: Game, file: URL) {
        let id = game.id
        states[id] = .working("Copying the texture pack…".localized)
        Task.detached(priority: .userInitiated) {
            let result = Result {
                try TexturePacks.install(pack, for: game, file: file) { line in
                    Task { @MainActor in TexturePackInstaller.shared.progress(id, line) }
                }
            }
            pack.finish()
            await MainActor.run {
                switch result {
                case .success(let done):
                    // Saved here too, so it holds even if Game settings was closed while copying.
                    var preferences = GamePreferences.read(id)
                    preferences.hdTextures = true
                    preferences.save(id)
                    TexturePacks.setPackName(done.packName, for: game)
                    let name = done.packName.map { String(format: "%@ (kept as %@)".localized, $0, done.name) } ?? done.name
                    TexturePackInstaller.shared.states[id] = .added(String(format: "Added %@: %d files. HD textures are on for this game.".localized, name, done.files))
                case .failure(let error):
                    TexturePackInstaller.shared.states[id] = .failed(error.localizedDescription)
                }
            }
        }
    }
}
