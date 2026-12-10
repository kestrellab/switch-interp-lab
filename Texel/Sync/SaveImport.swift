import Foundation
import ZIPFoundation

/// Settings › Import saves: saves made by other emulators (Delta, RetroArch, Provenance, PPSSPP, DuckStation, ePSXe,
/// melonDS, DeSmuME, Dolphin, mGBA, VBA, Snes9x, Mupen64Plus, Citra/Azahar, AetherSX2/NetherSX2, Ryujinx, yuzu), from
/// files, a folder or a .zip.
///
/// Where each save goes:
///   - Cartridge saves (.sav, .srm, .sa1) become the game's battery save (SaveStateStore.batterySaveURL), the memory the
///     libretro core hands over, which is the same raw bytes those emulators write.
///   - DS saves also go where melonDS keeps them (System/<game file name>.sav, NintendoWFC.dsLegacySave). A DeSmuME .dsv
///     loses its footer; a save whose size isn't a power of two is trimmed or padded to one, as melonDS sizes the save
///     memory by the file.
///   - Nintendo 64: Mupen64Plus-Next keeps one combined save (EEPROM, four controller paks, SRAM, FlashRAM, in that
///     order), as RetroArch's .srm. Standalone Mupen64Plus' separate .eep, .mpk, .sra and .fla files are put in their
///     place inside it.
///   - PlayStation: memory card 1 is the battery save (128 KB). DexDrive (.gme), Connectix (.vgs) and PSP (.vmp) headers
///     are removed.
///   - PS2: a .ps2 card becomes slot 1 of the game's own ARMSX2 cards (GameMemoryCards).
///   - GameCube: a .gci goes into Dolphin's GCI folder for the game's region, card A (GameCubeSaveFiles).
///   - PSP: a SAVEDATA folder goes to the PSP's storage (ConsoleSaveTransfer).
///   - 3DS: a Citra/Azahar save folder (title/00040000/<id>/data) replaces the game's save (N3DSPackage).
///   - Switch: Kestrel Lab's Switch engine stores saves as Ryujinx does (a folder of plain files per save, SwitchSaves),
///     and yuzu's save folders hold the same files, so a save is copied into the folder the game made on this device.
///     A game that hasn't made one yet is skipped: the folder's owner record comes from the engine.
///
/// Every save that would be replaced is zipped into Save Backups first ("Before save import …"), and nothing is
/// replaced without the player confirming it.
enum SaveImport {
    enum N64Part: Equatable { case eeprom, mempak, sram, flash }

    enum Kind: Equatable {
        /// A raw cartridge save.
        case battery
        /// A DeSmuME save: raw bytes and a footer.
        case dsv
        /// Mupen64Plus-Next's (RetroArch's) combined Nintendo 64 save.
        case n64Combined
        /// One part of a standalone Mupen64Plus save.
        case n64(N64Part)
        /// A PlayStation memory card, after `header` bytes of another tool's header.
        case ps1Card(header: Int)
        case ps2Card
        /// A GameCube save, with the game ID from its header.
        case gci(String)
        /// A PSP save folder, by the game ID that starts its name.
        case psp(String)
        /// A Switch save for the program, already named as SwitchSaves names it.
        case switchSave(key: String, program: UInt64, from: String)
        /// A 3DS save folder, with the title ID from its path.
        case n3ds(UInt64)

        /// Saves matched by an ID rather than a file name.
        var matchesByID: Bool {
            switch self {
            case .gci, .psp, .switchSave, .n3ds: return true
            default: return false
            }
        }

        /// Saves that live in the console's own storage, so they can go in without the game in the library.
        var consoleWide: Bool {
            switch self {
            case .psp, .n3ds: return true
            default: return false
            }
        }

        var summary: String {
            switch self {
            case .battery: return "Cartridge save".localized
            case .dsv: return "DeSmuME save (.dsv), its footer removed".localized
            case .n64Combined: return "Nintendo 64 save (RetroArch, Mupen64Plus-Next)".localized
            case .n64(.eeprom): return "Nintendo 64 EEPROM (.eep), put in the game's combined save".localized
            case .n64(.mempak): return "Nintendo 64 controller pak (.mpk), put in the game's combined save".localized
            case .n64(.sram): return "Nintendo 64 SRAM (.sra), put in the game's combined save".localized
            case .n64(.flash): return "Nintendo 64 FlashRAM (.fla), put in the game's combined save".localized
            case .ps1Card(let header):
                switch header {
                case 0: return "PlayStation memory card".localized
                case 64: return "PlayStation memory card, Connectix header removed".localized
                case 128: return "PlayStation memory card, PSP header removed".localized
                default: return "PlayStation memory card, DexDrive header removed".localized
                }
            case .ps2Card: return "PS2 memory card, for ARMSX2's slot 1".localized
            case .gci(let id): return String(format: "GameCube save (%@), for Dolphin's memory card folder".localized, id)
            case .psp(let id): return String(format: "PSP save folder (%@)".localized, id)
            case .switchSave(_, let program, let from):
                return String(format: "Switch save from %@ (%@)".localized, from, String(format: "%016llX", program))
            case .n3ds(let id): return String(format: "3DS save (%@)".localized, String(format: "%016llX", id))
            }
        }
    }

    enum Confidence { case sure, unsure, none }

    /// One save found in what the player picked, with a copy of it in the scan's staging folder.
    struct Candidate: Identifiable {
        let id = UUID()
        /// Its path inside what was picked, for the list.
        let name: String
        /// The staged copy: a file, or a folder for PSP, Switch and 3DS saves.
        let file: URL
        let kind: Kind
        /// Consoles whose games it can belong to.
        let systems: Set<GameSystem>
        /// The best match in the library.
        var suggestion: UUID?
        var confidence: Confidence = .none
        /// Why it can't be imported, when it can't.
        var problem: String?
        /// The game it goes to (saves matched by name). Set for a sure match; the player confirms an unsure one.
        var game: UUID?
        /// Whether it goes in (saves matched by ID).
        var include = false
    }

    /// A library game and the file a core opens for it (LibraryStore.fileURL), read on the main actor.
    struct LibraryEntry {
        let game: Game
        let file: URL
    }

    struct Scan {
        var candidates: [Candidate] = []
        /// Files looked at that aren't saves Kestrel Lab can import.
        var ignored = 0
        /// Holds the staged copies; removed with `discard`.
        let staging: URL
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message.localized }
    }

    private static var support: URL { .applicationSupportDirectory }

    /// Consoles whose saves are the core's battery memory as a raw file. PlayStation and Nintendo 64 saves are told
    /// apart by their contents; the Saturn and Sega CD keep theirs in the cores' own formats.
    static let batterySystems: Set<GameSystem> = [.gb, .gbc, .gba, .nes, .snes, .pcEngine, .wonderSwan, .virtualBoy, .jaguar,
                                                  .genesis, .sg1000, .masterSystem, .gameGear, .colecoVision, .pcfx, .nds]

    private static let n64Size = 0x48800
    private static let n64EEPROM = 0
    private static let n64Mempak = 0x800
    private static let n64SRAM = 0x20800
    private static let n64Flash = 0x28800
    private static let ps1CardSize = 128 << 10
    private static let maxFile = 72 << 20
    private static let dsvMarker = Data("|<--Snip above here to create a raw sav by excluding this DeSmuME savedata footer:".utf8)
    private static let dsvEnd = Data("|-DESMUME SAVE-|".utf8)
    private static let ps2Magic = Data("Sony PS2 Memory Card Format ".utf8)

    // MARK: Scanning

    /// Looks through the picked files, folders and zips for saves, copies each into a staging folder and matches it to a
    /// game. Call it off the main thread.
    static func scan(_ picked: [URL], library: [LibraryEntry]) throws -> Scan {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appending(path: "save-import-" + UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var scan = Scan(staging: staging)
        var budget = 50_000
        for url in picked {
            try Task.checkCancellation()
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            try coordinated(url) { readable in
                let isFolder = (try? readable.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                if isFolder {
                    try walk(readable, relative: readable.lastPathComponent, depth: 0, budget: &budget, into: &scan)
                } else if readable.pathExtension.lowercased() == "zip" {
                    let folder = staging.appending(path: "zip-" + UUID().uuidString, directoryHint: .isDirectory)
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    try fm.unzipItem(at: readable, to: folder)
                    try walk(folder, relative: readable.lastPathComponent, depth: 0, budget: &budget, into: &scan)
                } else {
                    try consider(readable, relative: readable.lastPathComponent, into: &scan)
                }
            }
        }
        match(&scan.candidates, library: library)
        return scan
    }

    static func discard(_ scan: Scan) {
        try? FileManager.default.removeItem(at: scan.staging)
    }

    private static func coordinated(_ url: URL, _ body: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var bodyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readable in
            do { try body(readable) } catch { bodyError = error }
        }
        if let error = coordinationError ?? bodyError as NSError? { throw error }
    }

    private static func isHex(_ text: String, count: Int) -> Bool {
        text.utf8.count == count && text.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }

    private static func walk(_ folder: URL, relative: String, depth: Int, budget: inout Int, into scan: inout Scan) throws {
        let fm = FileManager.default
        let name = folder.lastPathComponent
        guard depth <= 12, name != "__MACOSX" else { return }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
        let children = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        let names = Set(children.map(\.lastPathComponent))
        let parent = folder.deletingLastPathComponent()

        // PSP: a SAVEDATA folder holds one folder per save, named after the game ID (ULUS10041DATA00), with PARAM.SFO.
        if names.contains(where: { $0.uppercased() == "PARAM.SFO" }), name.range(of: "^[A-Z]{4}[0-9]{5}", options: .regularExpression) != nil {
            let id = String(name.prefix(9))
            try stage(folder, relative: relative, kind: .psp(id), systems: [.psp], into: &scan)
            return
        }
        // Ryujinx (and Kestrel Lab's Switch engine): bis/user/save/<number>/ holds ExtraData0/1, which names the owner,
        // and the committed save in 0.
        if names.contains("0"), names.contains("ExtraData0") || names.contains("ExtraData1") {
            if let owner = SwitchSaves.owner(of: folder) {
                try stage(folder.appending(path: SwitchSaves.committed, directoryHint: .isDirectory), relative: relative,
                          kind: .switchSave(key: owner.key, program: owner.program, from: "Ryujinx"), systems: [.nintendoSwitch], into: &scan)
            } else { scan.ignored += 1 }
            return
        }
        // yuzu (and its successors): nand/user/save/0000000000000000/<user ID>/<title ID>/ holds the save's files.
        if isHex(name, count: 16), isHex(parent.lastPathComponent, count: 32), let program = UInt64(name, radix: 16), program != 0 {
            let key = String(format: "%016llx-1-0", program)
            try stage(folder, relative: relative, kind: .switchSave(key: key, program: program, from: "yuzu"), systems: [.nintendoSwitch], into: &scan)
            return
        }
        // Citra and Azahar: sdmc/Nintendo 3DS/<id0>/<id1>/title/00040000/<title>/data/ holds 00000001.
        if name.lowercased() == "data", isHex(parent.lastPathComponent, count: 8),
           ["00040000", "00040002"].contains(parent.deletingLastPathComponent().lastPathComponent.lowercased()),
           let low = UInt64(parent.lastPathComponent, radix: 16), let high = UInt64(parent.deletingLastPathComponent().lastPathComponent, radix: 16) {
            try stage(folder, relative: relative, kind: .n3ds(high << 32 | low), systems: [.n3ds], into: &scan)
            return
        }

        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try Task.checkCancellation()
            budget -= 1
            guard budget > 0 else { return }
            let values = try child.resourceValues(forKeys: Set(keys))
            guard values.isSymbolicLink != true else { continue }
            let path = relative + "/" + child.lastPathComponent
            if values.isDirectory == true {
                try walk(child, relative: path, depth: depth + 1, budget: &budget, into: &scan)
            } else if values.isRegularFile == true {
                try consider(child, relative: path, into: &scan)
            }
        }
    }

    /// Copies a save folder into staging, refusing links: one could point anywhere on the device.
    private static func stage(_ folder: URL, relative: String, kind: Kind, systems: Set<GameSystem>, into scan: inout Scan) throws {
        let fm = FileManager.default
        if let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                scan.ignored += 1
                return
            }
        }
        let target = scan.staging.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let copy = target.appending(path: folder.lastPathComponent, directoryHint: .isDirectory)
        try fm.copyItem(at: folder, to: copy)
        scan.candidates.append(Candidate(name: relative, file: copy, kind: kind, systems: systems))
    }

    private static func read(_ url: URL, from offset: UInt64, count: Int) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil else { return Data() }
        return (try? handle.read(upToCount: count)) ?? Data()
    }

    /// Where a PlayStation memory card starts in a file: after no header, a Connectix (64 bytes), PSP (128 bytes) or
    /// DexDrive (3904 bytes) header. Nil when the file isn't one.
    private static func ps1CardOffset(head: Data, size: Int) -> Int? {
        for offset in [0, 64, 128, 3904] where size == offset + ps1CardSize && head.count >= offset + 2 {
            let start = head.startIndex + offset
            if head[start] == 0x4D, head[start + 1] == 0x43 { return offset } // "MC"
        }
        return nil
    }

    private static func consider(_ file: URL, relative: String, into scan: inout Scan) throws {
        let ext = file.pathExtension.lowercased()
        let saveExtensions: Set<String> = ["sav", "srm", "sa1", "dsv", "eep", "sra", "fla", "mpk", "mcr", "mcd", "mc", "gme",
                                           "vmp", "vgs", "ddf", "vm1", "psm", "gci", "ps2"]
        guard saveExtensions.contains(ext) else { scan.ignored += 1; return }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size > 0, size <= maxFile else { scan.ignored += 1; return }
        let head = read(file, from: 0, count: 0x1000)

        var kind: Kind?
        var systems: Set<GameSystem> = []
        switch ext {
        case "eep" where size <= 0x800: kind = .n64(.eeprom)
        case "sra" where size <= 0x8000: kind = .n64(.sram)
        case "fla" where size == 0x20000: kind = .n64(.flash)
        case "mpk" where size == 0x8000 || size == 0x20000: kind = .n64(.mempak)
        case "gci":
            if head.count >= 64, size >= 64 + 8192, head.prefix(6).allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }) {
                kind = .gci(String(decoding: head.prefix(6), as: UTF8.self))
                systems = [.gamecube]
            }
        case "ps2":
            kind = .ps2Card
        case "mcd" where head.starts(with: ps2Magic):
            kind = .ps2Card
        default:
            if let offset = ps1CardOffset(head: head, size: size) {
                kind = .ps1Card(header: offset)
            } else if ["sav", "srm"].contains(ext), size == n64Size {
                kind = .n64Combined
            } else if ext == "dsv" || (ext == "sav" && read(file, from: UInt64(max(0, size - dsvEnd.count)), count: dsvEnd.count) == dsvEnd) {
                kind = .dsv
            } else if ["sav", "srm", "sa1"].contains(ext), size <= 16 << 20 {
                kind = .battery
            }
        }
        guard let kind else { scan.ignored += 1; return }
        switch kind {
        case .battery: systems = batterySystems
        case .dsv: systems = [.nds]
        case .n64, .n64Combined: systems = [.n64]
        case .ps1Card: systems = [.ps1]
        case .ps2Card: systems = [.ps2]
        default: break
        }
        let folder = scan.staging.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: copy)
        scan.candidates.append(Candidate(name: relative, file: copy, kind: kind, systems: systems))
    }

    // MARK: Matching

    /// Words of a name, without tags in brackets: "Super Mario World (USA) [!]" → super, mario, world.
    static func words(_ name: String) -> [String] {
        let text = name.lowercased().replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
        return text.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    private static func stem(_ name: String) -> String {
        (name as NSString).deletingPathExtension
    }

    /// How well a save's file name matches a game: 1 for the same file name, 0.95 for the same words, otherwise the share
    /// of words in common.
    static func score(save: String, game: LibraryEntry) -> Double {
        var save = stem(save)
        // DuckStation's per-game cards: "<game>_1.mcd", "<game>_2.mcd".
        if let range = save.range(of: #"_[12]$"#, options: .regularExpression) { save.removeSubrange(range) }
        let names = [stem(game.game.fileName), game.game.originalName, game.game.title, game.game.displayTitle,
                     stem(game.file.lastPathComponent)].compactMap { $0 }.filter { !$0.isEmpty }
        if names.contains(where: { $0.caseInsensitiveCompare(save) == .orderedSame }) { return 1 }
        let saveWords = words(save)
        guard !saveWords.isEmpty else { return 0 }
        var best = 0.0
        for name in names {
            let gameWords = words(name)
            if gameWords == saveWords { return 0.95 }
            let a = Set(saveWords).subtracting(["the", "a", "of"]), b = Set(gameWords).subtracting(["the", "a", "of"])
            guard !a.isEmpty, !b.isEmpty else { continue }
            best = max(best, 2 * Double(a.intersection(b).count) / Double(a.count + b.count))
        }
        return best
    }

    private static func match(_ candidates: inout [Candidate], library: [LibraryEntry]) {
        // IDs are read from the games' files only for the consoles that have a save to match.
        let needed = Set(candidates.filter { $0.kind.matchesByID }.flatMap(\.systems))
        var ids: [UUID: String] = [:]
        for entry in library where needed.contains(entry.game.system) {
            switch entry.game.system {
            case .gamecube:
                ids[entry.game.id] = GameCubeSaveFiles(disc: entry.file, support: support)?.title.gameID
            case .psp:
                ids[entry.game.id] = GameIdentifier.serial(primary: entry.file, extras: [], system: .psp)
            case .nintendoSwitch:
                ids[entry.game.id] = SwitchPackage.titleID(of: entry.file).map { String(format: "%016llx", $0 & ~UInt64(0x1FFF)) }
            case .n3ds:
                ids[entry.game.id] = N3DSPackage.titleID(of: entry.file).map { String(format: "%016llx", $0) }
            default: break
            }
        }

        for index in candidates.indices {
            let candidate = candidates[index]
            let games = library.filter { candidate.systems.contains($0.game.system) }
            if candidate.kind.matchesByID {
                let found: [LibraryEntry]
                switch candidate.kind {
                case .gci(let id): found = games.filter { ids[$0.game.id] == id }
                case .psp(let id): found = games.filter { ids[$0.game.id].map { id.hasPrefix($0) } == true }
                case .switchSave(_, let program, _):
                    found = games.filter { ids[$0.game.id] == String(format: "%016llx", program & ~UInt64(0x1FFF)) }
                case .n3ds(let id): found = games.filter { ids[$0.game.id] == String(format: "%016llx", id) }
                default: found = []
                }
                candidates[index].suggestion = found.first?.game.id
                if found.count == 1 {
                    candidates[index].confidence = .sure
                    candidates[index].include = true
                } else if !found.isEmpty || candidate.kind.consoleWide {
                    // Two copies of the game, or a console-wide save without its game: the player decides.
                    candidates[index].confidence = .unsure
                } else {
                    candidates[index].problem = "No game with this ID is in your library. Add the game, then import again.".localized
                }
                continue
            }
            let scored = games.map { (entry: $0, score: score(save: (candidate.file.lastPathComponent), game: $0)) }
                .sorted { $0.score > $1.score }
            guard let best = scored.first, best.score >= 0.5 else {
                if games.isEmpty { candidates[index].problem = "None of your games can use this save.".localized }
                continue
            }
            candidates[index].suggestion = best.entry.game.id
            let strong = scored.filter { $0.score >= 0.95 }.count
            if best.score >= 0.95 && strong == 1 {
                candidates[index].confidence = .sure
                candidates[index].game = best.entry.game.id
            } else {
                candidates[index].confidence = .unsure
            }
        }
    }

    // MARK: Preparing

    /// A save the player chose and the game it goes to (nil only for a console-wide save without its game).
    struct Selection {
        let candidate: Candidate
        let entry: LibraryEntry?
    }

    enum Action {
        /// Whole files written in place.
        case write([(data: Data, url: URL)])
        case gci(GameCubeSaveFiles, GameCubeSaveFiles.Import)
        /// A save folder named as the console names it, put in place by ConsoleSaveTransfer (which zips what it
        /// replaces into Save Backups itself).
        case console(ConsoleSaveTransfer.Target, URL)
        case n3ds(UInt64, URL)
    }

    struct Ready {
        let name: String
        let game: String
        /// True when a save is already there.
        let replaces: Bool
        /// Files and folders to copy into the backup before anything is written.
        let backups: [URL]
        let action: Action
    }

    struct Prepared {
        var ready: [Ready] = []
        var skipped: [(name: String, reason: String)] = []
        var replacing: [Ready] { ready.filter(\.replaces) }
    }

    /// Converts the chosen saves and works out what each replaces; writes nothing except a staged folder for Switch
    /// saves and the PS2 card folder a first start of the game would also make. Off the main thread.
    static func prepare(_ selections: [Selection], staging: URL) -> Prepared {
        var prepared = Prepared()
        let fm = FileManager.default

        // Nintendo 64 saves for one game are combined into one file.
        var n64: [UUID: [Selection]] = [:]
        for selection in selections {
            guard let entry = selection.entry else {
                if case .psp(let id) = selection.candidate.kind {
                    preparePSP(selection, target: ConsoleSaveTransfer.Target(system: .psp, titleID: id, title: id), into: &prepared)
                } else if case .n3ds(let id) = selection.candidate.kind {
                    prepare3DS(selection, titleID: id, title: String(format: "%016llX", id), into: &prepared)
                }
                continue
            }
            do {
                switch selection.candidate.kind {
                case .n64, .n64Combined:
                    n64[entry.game.id, default: []].append(selection)
                case .battery, .dsv, .ps1Card:
                    prepared.ready.append(try prepareBattery(selection.candidate, entry))
                case .ps2Card:
                    prepared.ready.append(try preparePS2(selection.candidate, entry))
                case .gci:
                    prepared.ready.append(try prepareGCI(selection.candidate, entry))
                case .psp(let id):
                    preparePSP(selection, target: ConsoleSaveTransfer.Target(system: .psp, titleID: id, title: entry.game.displayTitle), into: &prepared)
                case .n3ds(let id):
                    prepare3DS(selection, titleID: id, title: entry.game.displayTitle, into: &prepared)
                case .switchSave(let key, let program, _):
                    guard SwitchSaves.folder(for: key, in: support) != nil else {
                        throw Problem("Start this Switch game once on this device and save in it, then import again.")
                    }
                    let folder = staging.appending(path: "switch-" + UUID().uuidString, directoryHint: .isDirectory)
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    let named = folder.appending(path: key, directoryHint: .isDirectory)
                    try fm.copyItem(at: selection.candidate.file, to: named)
                    let target = ConsoleSaveTransfer.Target(system: .nintendoSwitch, titleID: String(format: "%016llX", program),
                                                            title: entry.game.displayTitle)
                    prepared.ready.append(Ready(name: selection.candidate.name, game: entry.game.displayTitle, replaces: true,
                                                backups: [], action: .console(target, named)))
                }
            } catch {
                prepared.skipped.append((selection.candidate.name, error.localizedDescription))
            }
        }
        for group in n64.values {
            guard let entry = group.first?.entry else { continue }
            prepareN64(group.map(\.candidate), entry, into: &prepared)
        }
        return prepared
    }

    private static func preparePSP(_ selection: Selection, target: ConsoleSaveTransfer.Target, into prepared: inout Prepared) {
        let name = selection.candidate.file.lastPathComponent
        let existing = support.appending(path: "System/PSP/SAVEDATA/" + name, directoryHint: .isDirectory)
        prepared.ready.append(Ready(name: selection.candidate.name, game: target.title,
                                    replaces: FileManager.default.fileExists(atPath: existing.path),
                                    backups: [], action: .console(target, selection.candidate.file)))
    }

    private static func prepare3DS(_ selection: Selection, titleID: UInt64, title: String, into prepared: inout Prepared) {
        let replaces = N3DSPackage.hasSave(forGame: titleID)
        prepared.ready.append(Ready(name: selection.candidate.name, game: title, replaces: replaces,
                                    backups: replaces ? [N3DSPackage.saveFolder(forGame: titleID)] : [],
                                    action: .n3ds(titleID, selection.candidate.file)))
    }

    private static func contents(_ url: URL, limit: Int = 72 << 20) throws -> Data {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !data.isEmpty, data.count <= limit else { throw Problem("This save is empty or too large.") }
        return Data(data)
    }

    /// A DS save as melonDS opens it: no DeSmuME footer, and a power-of-two size, which is how melonDS picks the save
    /// memory. A few bytes over a size (another emulator's trailer) are trimmed; anything else is padded with 0xFF, the
    /// value of erased memory.
    static func dsSave(_ data: Data) -> Data {
        var raw = data
        if let marker = raw.range(of: dsvMarker) {
            raw = raw.subdata(in: raw.startIndex..<marker.lowerBound)
        } else if raw.count > 122, raw.suffix(dsvEnd.count) == dsvEnd {
            raw = raw.prefix(raw.count - 122)
        }
        let count = raw.count
        guard count > 0, count & (count - 1) != 0 else { return raw }
        let floor = 1 << (Int.bitWidth - 1 - count.leadingZeroBitCount)
        if floor >= 512, count - floor <= 1024 { return raw.prefix(floor) }
        return raw + Data(repeating: 0xFF, count: floor * 2 - count)
    }

    private static func prepareBattery(_ candidate: Candidate, _ entry: LibraryEntry) throws -> Ready {
        var data = try contents(candidate.file, limit: 16 << 20)
        let gameID = entry.game.id
        var targets: [(data: Data, url: URL)] = []
        switch entry.game.system {
        case .ps1:
            guard case .ps1Card(let header) = candidate.kind, data.count == header + ps1CardSize else {
                throw Problem("This isn't a PlayStation memory card.")
            }
            data = data.subdata(in: data.startIndex + header..<data.endIndex)
            targets.append((data, SaveStateStore.batterySaveURL(for: gameID)))
        case .nds:
            data = dsSave(data)
            // melonDS DS reads the app's battery save; melonDS keeps its own file in System, which melonDS DS also copies
            // in before a game starts (NintendoWFC.dsLegacySave).
            targets.append((data, SaveStateStore.batterySaveURL(for: gameID)))
            targets.append((data, NintendoWFC.dsLegacySave(launchURL: entry.file)))
            // DeSmuME keeps a .dsv of its own: updated only when one of the same size is there, whose footer is kept.
            let dsv = support.appending(path: "MemoryCards/More/" + gameID.uuidString + "/"
                                        + entry.file.deletingPathExtension().lastPathComponent + ".dsv")
            if let old = try? Data(contentsOf: dsv), let marker = old.range(of: dsvMarker),
               marker.lowerBound - old.startIndex == data.count {
                targets.append((data + old.subdata(in: marker.lowerBound..<old.endIndex), dsv))
            }
        default:
            guard batterySystems.contains(entry.game.system), case .battery = candidate.kind else {
                throw Problem("This save is for another console.")
            }
            targets.append((data, SaveStateStore.batterySaveURL(for: gameID)))
        }
        let existing = targets.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        return Ready(name: candidate.name, game: entry.game.displayTitle, replaces: !existing.isEmpty, backups: existing,
                     action: .write(targets))
    }

    private static func prepareN64(_ candidates: [Candidate], _ entry: LibraryEntry, into prepared: inout Prepared) {
        let target = SaveStateStore.batterySaveURL(for: entry.game.id)
        let existing = try? Data(contentsOf: target)
        var buffer: [UInt8]
        // Without a full save, only what comes first can be written: the core keeps its own formatted memory past the
        // end of a shorter file (EmulatorSession.restoreBatterySave copies what there is).
        var partial = false
        var used: [String] = []
        if let combined = candidates.last(where: { $0.kind == .n64Combined }), let data = try? contents(combined.file),
           data.count == n64Size {
            buffer = [UInt8](data)
            used.append(combined.name)
        } else if let existing, existing.count == n64Size {
            buffer = [UInt8](existing)
        } else {
            buffer = [UInt8](repeating: 0xFF, count: n64Mempak) // Erased EEPROM.
            partial = true
        }
        for candidate in candidates {
            guard case .n64(let part) = candidate.kind else { continue }
            guard let data = try? contents(candidate.file) else {
                prepared.skipped.append((candidate.name, "The save couldn’t be read.".localized))
                continue
            }
            let offset: Int
            switch part {
            case .eeprom: offset = n64EEPROM
            case .mempak: offset = n64Mempak
            case .sram: offset = n64SRAM
            case .flash: offset = n64Flash
            }
            if partial {
                guard part == .eeprom || part == .mempak else {
                    prepared.skipped.append((candidate.name,
                        "Play this game once in Kestrel Lab and quit it, then import again: its save has to exist first.".localized))
                    continue
                }
                if buffer.count < offset + data.count { buffer += [UInt8](repeating: 0, count: offset + data.count - buffer.count) }
            }
            buffer.replaceSubrange(offset..<offset + data.count, with: data)
            used.append(candidate.name)
        }
        guard !used.isEmpty else { return }
        let replaces = existing != nil
        prepared.ready.append(Ready(name: used.joined(separator: ", "), game: entry.game.displayTitle, replaces: replaces,
                                    backups: replaces ? [target] : [], action: .write([(Data(buffer), target)])))
    }

    private static func preparePS2(_ candidate: Candidate, _ entry: LibraryEntry) throws -> Ready {
        let file = candidate.file
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        // 8 MB cards with ECC (PCSX2, AetherSX2, NetherSX2), larger ones, or 8 MB without ECC.
        let sizes = [8_388_608, 8_650_752, 17_301_504, 34_603_008, 69_206_016]
        guard read(file, from: 0, count: ps2Magic.count) == ps2Magic, sizes.contains(size) else {
            throw Problem("This isn't a PS2 memory card.")
        }
        // The game's own card folder, as its first start makes it.
        _ = try GameMemoryCards.preparePS2(for: entry.game.id, support: support)
        let cards = GameMemoryCards.ps2Directory(for: entry.game.id, support: support)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: cards.path)) ?? []).sorted()
        let slot1 = names.first { $0.caseInsensitiveCompare("Mcd001.ps2") == .orderedSame }
            ?? names.first { $0.lowercased().hasPrefix("mcd001.") } ?? "Mcd001.ps2"
        let target = cards.appending(path: slot1)
        let replaces = FileManager.default.fileExists(atPath: target.path)
        let data = try contents(file)
        return Ready(name: candidate.name, game: entry.game.displayTitle, replaces: replaces, backups: replaces ? [target] : [],
                     action: .write([(data, target)]))
    }

    private static func prepareGCI(_ candidate: Candidate, _ entry: LibraryEntry) throws -> Ready {
        guard let store = GameCubeSaveFiles(disc: entry.file, support: support) else {
            throw Problem("The GameCube title ID could not be read from this disc.")
        }
        let location = GameCubeSaveFiles.Location(region: store.title.region ?? store.suggestedRegion, slot: .a)
        let item = try store.prepare(candidate.file, into: location)
        let backups = try item.replacesSave ? store.entries().filter { $0.location == location }.map(\.file) : []
        return Ready(name: candidate.name, game: entry.game.displayTitle, replaces: item.replacesSave, backups: backups,
                     action: .gci(store, item))
    }

    // MARK: Importing

    struct Report {
        var imported: [String] = []
        var skipped: [(name: String, reason: String)] = []
        /// The zip of the saves that were replaced.
        var backup: URL?
    }

    /// Backs up every save about to be replaced, then puts the new ones in place. Nothing is written when the backup
    /// fails. Off the main thread, with no game running.
    static func commit(_ prepared: Prepared) throws -> Report {
        var report = Report(skipped: prepared.skipped)
        let fm = FileManager.default
        let backups = prepared.ready.flatMap(\.backups).filter { fm.fileExists(atPath: $0.path) }
        if !backups.isEmpty {
            let staging = fm.temporaryDirectory.appending(path: "save-import-backup-" + UUID().uuidString, directoryHint: .isDirectory)
            defer { try? fm.removeItem(at: staging) }
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for (index, url) in backups.enumerated() {
                // The path inside Application Support, so the zip shows where each save came from.
                var relative = String(url.resolvingSymlinksInPath().path.dropFirst(support.resolvingSymlinksInPath().path.count))
                while relative.hasPrefix("/") { relative.removeFirst() }
                if relative.isEmpty || relative.hasPrefix("..") { relative = "\(index)-" + url.lastPathComponent }
                let target = staging.appending(path: relative)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: url, to: target) }
            }
            try fm.createDirectory(at: SaveBackup.folder, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let file = SaveBackup.folder.appending(path: "Before save import " + formatter.string(from: Date()) + ".zip")
            if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
            try fm.zipItem(at: staging, to: file, shouldKeepParent: false, compressionMethod: .deflate)
            report.backup = file
        }

        for item in prepared.ready {
            do {
                switch item.action {
                case .write(let files):
                    for file in files {
                        try fm.createDirectory(at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try file.data.write(to: file.url, options: .atomic)
                    }
                case .gci(let store, let save):
                    try store.install(save, replacing: save.replacesSave)
                case .console(let target, let folder):
                    _ = try ConsoleSaveTransfer.importSaves(from: folder, into: target)
                case .n3ds(let titleID, let folder):
                    try N3DSPackage.importSave(from: folder, forGame: titleID)
                }
                report.imported.append(item.name + " → " + item.game)
            } catch {
                report.skipped.append((item.name, error.localizedDescription))
            }
        }
        return report
    }
}
