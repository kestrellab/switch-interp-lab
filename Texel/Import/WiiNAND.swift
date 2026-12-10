import CommonCrypto
import Foundation

/// The Wii system storage (NAND) the Dolphin core uses: `System/User/Wii` in Application Support (the core's user folder
/// is the save directory plus `User`, see EmulatorSession's environment callback). Game saves, the Miis
/// (shared2/menu/FaceLib/RFL_DB.dat) and installed channels all live here; Cloud Sync carries the saves and the Miis
/// (ConsoleSave rules "wii" and "wii-miis").
///
/// Settings › System files › Wii imports the player's own console's NAND into it: a BootMii backup (nand.bin with the
/// keys.bin from the same Wii) decrypted here on the device, or a NAND folder already extracted from their own Wii.
/// Nothing is ever downloaded: no system software, no keys, no Nintendo servers.
enum WiiNAND {
    static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    static var root: URL { support.appendingPathComponent("System/User/Wii", isDirectory: true) }
    /// Kestrel Lab's own copies of anything an import replaced, one folder per import, in Files › Kestrel Lab so the
    /// player can find them.
    static var importBackups: URL { URL.documentsDirectory.appendingPathComponent("Wii import backups", isDirectory: true) }

    // MARK: Mii Channel

    /// The Mii Channel's title id (00010002-HACA).
    static let miiChannelTitle = "0001000248414341"
    static var miiChannelTMD: URL { root.appendingPathComponent("title/00010002/48414341/content/title.tmd") }
    static var miiChannelTicket: URL { root.appendingPathComponent("ticket/00010002/48414341.tik") }
    static var miiDatabase: URL { root.appendingPathComponent("shared2/menu/FaceLib/RFL_DB.dat") }

    /// The imported NAND holds the Mii Channel with its ticket (the core's ES refuses a title without one).
    static var miiChannelInstalled: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: miiChannelTMD.path) && fm.fileExists(atPath: miiChannelTicket.path)
    }

    /// The Dolphin core in this build boots an installed title from its title.tmd
    /// (Tools/patches/dolphin-0011-kestrel-nand-title-boot.patch exports `kestrel_dolphin_boots_nand_titles`). Read from
    /// the core file's symbol table without loading the core.
    static let coreBootsNANDTitles: Bool = {
        let name = LibretroCore.Kind.dolphin.rawValue
        let path = (Bundle.main.privateFrameworksPath ?? "") + "/\(name).framework/\(name)"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) else { return false }
        let needle = Array("kestrel_dolphin_boots_nand_titles".utf8)
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            return needle.withUnsafeBytes { n in memmem(base, raw.count, n.baseAddress!, n.count) != nil }
        }
    }()

    /// The Mii Channel can be opened: it's installed and the core can boot it.
    static var canOpenMiiChannel: Bool { miiChannelInstalled && coreBootsNANDTitles }

    /// A library-style entry that opens the Mii Channel. It isn't in the library: LibraryStore.fileURL(for:) gives its
    /// title.tmd, which the Dolphin core boots as the installed title.
    static let miiChannelGameID = UUID(uuidString: "6B657374-7265-6C00-4D69-694368616E6E")!
    static var miiChannelGame: Game {
        var game = Game(title: "Mii Channel", system: .wii, folder: "", fileName: "title.tmd", sizeBytes: 0)
        game.id = miiChannelGameID
        return game
    }

    // MARK: Folder names

    /// Top-level NAND folders an import takes. Left out: tmp and import (in-progress work), wfs, boot2, and anything a
    /// Dolphin user folder keeps beside the NAND (fst.bin, sd.raw, certificates).
    static let importedFolders: Set<String> = ["title", "ticket", "shared1", "shared2", "sys", "meta"]

    /// Dolphin's escaping of NAND file names for the host file system (Common::EscapeFileName), so files land where the
    /// core looks for them.
    static func escapedName(_ name: String) -> String {
        if !name.isEmpty && name.allSatisfy({ $0 == "." }) {
            return name.replacingOccurrences(of: ".", with: "__2e__")
        }
        let doubled = name.replacingOccurrences(of: "__", with: "__5f____5f__")
        let illegal: Set<UInt8> = [0x22, 0x2A, 0x2F, 0x3A, 0x3C, 0x3E, 0x3F, 0x5C, 0x7C, 0x7F]
        var result: [UInt8] = []
        for byte in doubled.utf8 {
            if byte <= 0x1F || illegal.contains(byte) {
                result += Array(String(format: "__%02x__", UInt32(byte)).utf8)
            } else {
                result.append(byte)
            }
        }
        return String(decoding: result, as: UTF8.self)
    }

    struct Problem: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message.localized }
    }
}

// MARK: - BootMii backups

/// Decrypts a BootMii NAND backup (nand.bin, with or without its ECC data) into a folder, as Dolphin's NANDImporter does:
/// the newest SFFS superblock gives the file table and cluster chains, and each 16 KiB cluster is AES-128-CBC encrypted
/// with the console's NAND key (keys.bin offset 0x158, zero IV).
struct BootMiiNAND {
    static let plainSize = 0x2000_0000
    static let eccSize = 0x2100_0000
    static let keysSize = 0x400
    private static let pageSize = 0x800
    private static let pageWithSpare = 0x840
    private static let clusterSize = 0x4000
    private static let clusterCount = 0x8000
    private static let superblockStart = 0x1FC0_0000
    private static let superblockSize = 0x40000
    private static let fatOffset = 0x0C
    private static let fstOffset = 0x1000C
    private static let fstEntryCount = 0x17FF
    private static let nandKeyOffset = 0x158

    /// Tells nand.bin from keys.bin among the picked files by their sizes.
    static func identify(_ urls: [URL]) throws -> (nand: URL, keys: URL?) {
        func size(_ url: URL) -> Int { ((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? 0 }
        let nand = urls.first { [plainSize, eccSize, plainSize + keysSize, eccSize + keysSize].contains(size($0)) }
        guard let nand else {
            throw WiiNAND.Problem("Choose the nand.bin from a BootMii backup (about 528 MB) and the keys.bin saved with it.")
        }
        let keys = urls.first { $0 != nand && size($0) == keysSize }
        return (nand, keys)
    }

    private struct Entry {
        let name: String
        let mode: UInt8
        let sub: Int
        let sib: Int
        let size: Int
    }

    /// Writes every file of the backup's NAND (only `WiiNAND.importedFolders` at the top) into `destination`.
    /// Returns the number of files written.
    static func extract(nand nandURL: URL, keys keysURL: URL?, to destination: URL) throws -> Int {
        let nand = try Data(contentsOf: nandURL, options: .alwaysMapped)
        let hasECC: Bool
        var appendedKeys: Data?
        switch nand.count {
        case plainSize: hasECC = false
        case eccSize: hasECC = true
        case plainSize + keysSize:
            hasECC = false
            appendedKeys = nand.subdata(in: plainSize ..< plainSize + keysSize)
        case eccSize + keysSize:
            hasECC = true
            appendedKeys = nand.subdata(in: eccSize ..< eccSize + keysSize)
        default:
            throw WiiNAND.Problem("This file isn't a BootMii nand.bin: its size doesn't match a Wii NAND backup.")
        }
        let keys: Data
        if let keysURL {
            keys = try Data(contentsOf: keysURL)
        } else if let appendedKeys {
            keys = appendedKeys
        } else {
            throw WiiNAND.Problem("This nand.bin has no keys inside it. Choose it together with the keys.bin BootMii saved from the same Wii.")
        }
        guard keys.count == keysSize else { throw WiiNAND.Problem("This keys.bin isn't a BootMii keys file (it should be 1 KB).") }
        let key = [UInt8](keys[keys.startIndex + nandKeyOffset ..< keys.startIndex + nandKeyOffset + 16])

        return try nand.withUnsafeBytes { (raw: UnsafeRawBufferPointer) throws -> Int in
            guard let base = raw.baseAddress else { throw WiiNAND.Problem("The nand.bin can't be read.") }

            /// Copies `count` bytes from a position of the NAND without ECC data.
            func read(_ offset: Int, _ count: Int, into out: UnsafeMutableRawPointer) {
                guard hasECC else {
                    out.copyMemory(from: base + offset, byteCount: count)
                    return
                }
                var done = 0
                while done < count {
                    let position = offset + done
                    let page = position / pageSize, within = position % pageSize
                    let length = min(pageSize - within, count - done)
                    (out + done).copyMemory(from: base + page * pageWithSpare + within, byteCount: length)
                    done += length
                }
            }
            func bytes(_ offset: Int, _ count: Int) -> [UInt8] {
                var result = [UInt8](repeating: 0, count: count)
                result.withUnsafeMutableBytes { read(offset, count, into: $0.baseAddress!) }
                return result
            }

            // The newest superblock.
            var best: (offset: Int, version: UInt32)?
            for offset in stride(from: superblockStart, to: plainSize, by: superblockSize) {
                let head = bytes(offset, 8)
                guard head[0] == 0x53, head[1] == 0x46, head[2] == 0x46, head[3] == 0x53 else { continue } // "SFFS"
                let version = UInt32(head[4]) << 24 | UInt32(head[5]) << 16 | UInt32(head[6]) << 8 | UInt32(head[7])
                if best == nil || version > best!.version { best = (offset, version) }
            }
            guard let superblock = best else {
                throw WiiNAND.Problem("No Wii file system was found in this nand.bin. Make a new backup with BootMii and try again.")
            }
            let block = bytes(superblock.offset, superblockSize)
            func u16(_ at: Int) -> Int { Int(block[at]) << 8 | Int(block[at + 1]) }
            func u32(_ at: Int) -> Int { Int(block[at]) << 24 | Int(block[at + 1]) << 16 | Int(block[at + 2]) << 8 | Int(block[at + 3]) }
            func entry(_ index: Int) -> Entry {
                let at = fstOffset + index * 0x20
                let nameBytes = block[at ..< at + 12].prefix { $0 != 0 }
                return Entry(name: String(decoding: nameBytes, as: UTF8.self), mode: block[at + 12],
                             sub: u16(at + 14), sib: u16(at + 16), size: u32(at + 18))
            }
            func nextCluster(_ current: Int) -> Int { u16(fatOffset + current * 2) }

            let fm = FileManager.default
            var cluster = [UInt8](repeating: 0, count: clusterSize)
            var plain = [UInt8](repeating: 0, count: clusterSize)
            let iv = [UInt8](repeating: 0, count: 16)
            var checkedKeys = false
            var written = 0

            func decryptCluster(_ index: Int) throws {
                cluster.withUnsafeMutableBytes { read(index * clusterSize, clusterSize, into: $0.baseAddress!) }
                var moved = 0
                let status = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), 0, key, 16, iv,
                                     cluster, clusterSize, &plain, clusterSize, &moved)
                guard Int(status) == kCCSuccess, moved == clusterSize else { throw WiiNAND.Problem("A part of the nand.bin couldn't be decrypted.") }
            }

            func writeFile(_ item: Entry, to url: URL) throws {
                guard fm.createFile(atPath: url.path, contents: nil), let handle = try? FileHandle(forWritingTo: url) else {
                    throw WiiNAND.Problem("Kestrel Lab couldn't write the unpacked files. Check that your device has free space.")
                }
                defer { try? handle.close() }
                var remaining = item.size
                var index = item.sub
                var steps = 0
                while remaining > 0 {
                    guard index < clusterCount, steps < clusterCount else {
                        throw WiiNAND.Problem("This nand.bin is damaged (a file runs past the end of the file system).")
                    }
                    try decryptCluster(index)
                    // The keys belong to this Wii: every installed title's metadata starts with its signature type (RSA-2048).
                    if !checkedKeys && item.name == "title.tmd" {
                        guard plain[0] == 0, plain[1] == 1, plain[2] == 0, plain[3] == 1 else {
                            throw WiiNAND.Problem("These keys don't belong to this nand.bin. Choose the keys.bin BootMii saved together with it, from the same Wii.")
                        }
                        checkedKeys = true
                    }
                    let length = min(remaining, clusterSize)
                    try handle.write(contentsOf: Data(plain[0 ..< length]))
                    remaining -= length
                    index = nextCluster(index)
                    steps += 1
                }
                written += 1
            }

            // The file table, from the root ("/", entry 0), without recursion. Each entry is visited once at most.
            let rootEntry = entry(0)
            guard rootEntry.mode & 3 == 2 else { throw WiiNAND.Problem("This nand.bin's file system is damaged.") }
            var visited: Set<Int> = [0]
            var pending: [(first: Int, folder: URL, depth: Int)] = [(rootEntry.sub, destination, 1)]
            while let work = pending.popLast() {
                let (first, folder, depth) = work
                var index = first
                while index != 0xFFFF {
                    guard index < fstEntryCount, visited.insert(index).inserted else {
                        throw WiiNAND.Problem("This nand.bin's file system is damaged.")
                    }
                    let item = entry(index)
                    index = item.sib
                    guard !item.name.isEmpty, depth > 1 || WiiNAND.importedFolders.contains(item.name) else { continue }
                    let url = folder.appendingPathComponent(WiiNAND.escapedName(item.name), isDirectory: item.mode & 3 == 2)
                    switch item.mode & 3 {
                    case 1:
                        try writeFile(item, to: url)
                    case 2:
                        try fm.createDirectory(at: url, withIntermediateDirectories: true)
                        pending.append((item.sub, url, depth + 1))
                    default:
                        continue
                    }
                }
            }
            guard checkedKeys else {
                throw WiiNAND.Problem("This nand.bin holds no installed titles. Make a new backup with BootMii and try again.")
            }
            return written
        }
    }
}

// MARK: - Merging into Kestrel Lab's NAND

/// What an import would change. Files Kestrel Lab doesn't have yet are simply added; anything it has that differs is a
/// `Conflict` the player decides about. Nothing is overwritten unless they say so, and Kestrel Lab's copy of anything
/// replaced is kept in `WiiNAND.importBackups`.
struct WiiImportPlan {
    enum Kind { case save, miis, system }

    struct Conflict: Identifiable {
        /// The save's folder (title/00010000/52535045/data), the Mii file, or "system".
        let id: String
        let kind: Kind
        let title: String
        let detail: String
        /// Files from the backup (NAND-relative paths) that replace Kestrel Lab's.
        let files: [String]
        /// The player's choice: true takes the backup's copy.
        var useBackup: Bool
    }

    /// The NAND folder to import from (the player's folder, or the decrypted backup).
    let source: URL
    /// The source is a scratch copy (a decrypted backup): its files are moved instead of copied.
    let movesFiles: Bool
    var newFiles: [String]
    var conflicts: [Conflict]
    let hasMiiChannel: Bool

    private static let saveTypes: Set<String> = ["00010000", "00010001", "00010004", "00010005"]
    private static let miiFile = "shared2/menu/FaceLib/RFL_DB.dat"

    /// Finds the NAND inside the picked folder: the folder itself, or a Dolphin user folder's Wii or User/Wii.
    static func nandRoot(in folder: URL) throws -> URL {
        let fm = FileManager.default
        for candidate in [folder, folder.appendingPathComponent("Wii"), folder.appendingPathComponent("User/Wii")] {
            var isFolder: ObjCBool = false
            if fm.fileExists(atPath: candidate.appendingPathComponent("title").path, isDirectory: &isFolder), isFolder.boolValue {
                return candidate
            }
        }
        throw WiiNAND.Problem("This folder isn't a Wii NAND. Choose the folder that holds title, shared2 and sys (in Dolphin, the Wii folder inside its user folder).")
    }

    /// Every file below `folder`, as paths relative to it.
    private static func files(in folder: URL, topLevel: Set<String>? = nil) -> [String] {
        let fm = FileManager.default
        var result: [String] = []
        var pending: [String] = [""]
        while let relative = pending.popLast() {
            let url = relative.isEmpty ? folder : folder.appendingPathComponent(relative)
            guard let names = try? fm.contentsOfDirectory(atPath: url.path) else { continue }
            for name in names {
                if relative.isEmpty, let topLevel, !topLevel.contains(name) { continue }
                let child = relative.isEmpty ? name : relative + "/" + name
                var isFolder: ObjCBool = false
                guard fm.fileExists(atPath: folder.appendingPathComponent(child).path, isDirectory: &isFolder) else { continue }
                if isFolder.boolValue { pending.append(child) } else { result.append(child) }
            }
        }
        return result
    }

    private static func same(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        guard let sizeA = (try? fm.attributesOfItem(atPath: a.path))?[.size] as? NSNumber,
              let sizeB = (try? fm.attributesOfItem(atPath: b.path))?[.size] as? NSNumber,
              sizeA == sizeB else { return false }
        return fm.contentsEqual(atPath: a.path, andPath: b.path)
    }

    /// The four-letter game code in a save's title id (52535045 is RSPE), when it is one.
    private static func gameCode(_ hex: String) -> String? {
        guard hex.count == 8, let value = UInt32(hex, radix: 16) else { return nil }
        let bytes = [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
        guard bytes.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) }) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Compares the source NAND with Kestrel Lab's.
    static func make(source: URL, movesFiles: Bool, destination: URL = WiiNAND.root) -> WiiImportPlan {
        let fm = FileManager.default
        var newFiles: [String] = []
        var conflicts: [Conflict] = []
        var systemFiles: [String] = []
        var saves: [String: [String]] = [:]
        var others: [String] = []

        for file in files(in: source, topLevel: WiiNAND.importedFolders) {
            let parts = file.components(separatedBy: "/")
            if parts.count >= 5, parts[0] == "title", saveTypes.contains(parts[1].lowercased()), parts[3] == "data" {
                saves[parts[0 ..< 4].joined(separator: "/"), default: []].append(file)
            } else {
                others.append(file)
            }
        }

        // A game's save is one unit: it is taken whole or left whole, never mixed.
        for (folder, sourceFiles) in saves.sorted(by: { $0.key < $1.key }) {
            let existing = files(in: destination.appendingPathComponent(folder))
            if existing.isEmpty {
                newFiles += sourceFiles
                continue
            }
            let base = folder + "/"
            let theirs = Set(sourceFiles.map { String($0.dropFirst(base.count)) })
            let identical = theirs == Set(existing) && theirs.allSatisfy {
                same(source.appendingPathComponent(base + $0), destination.appendingPathComponent(base + $0))
            }
            guard !identical else { continue }
            let id = folder.components(separatedBy: "/")[2]
            let name = gameCode(id).map { String(format: "Save for %@".localized, $0) } ?? String(format: "Save for title %@".localized, id)
            conflicts.append(Conflict(id: folder, kind: .save, title: name,
                                      detail: "Kestrel Lab already has a save for this game, and the backup's is different.".localized,
                                      files: sourceFiles, useBackup: false))
        }

        for file in others.sorted() {
            let target = destination.appendingPathComponent(file)
            guard fm.fileExists(atPath: target.path) else {
                newFiles.append(file)
                continue
            }
            // The core's record of which title owns which user id: its saves' permissions depend on it. Kestrel Lab's stays.
            if file == "sys/uid.sys" { continue }
            if same(source.appendingPathComponent(file), target) { continue }
            if file == miiFile {
                conflicts.append(Conflict(id: file, kind: .miis, title: "Mii characters".localized,
                                          detail: "Your Miis in Kestrel Lab differ from the backup's. Taking the backup's replaces Kestrel Lab's Mii file (Cloud Sync then sends it to your other devices).".localized,
                                          files: [file], useBackup: false))
            } else {
                systemFiles.append(file)
            }
        }
        if !systemFiles.isEmpty {
            conflicts.append(Conflict(id: "system", kind: .system,
                                      title: String(format: "Console system files (%lld)".localized, systemFiles.count),
                                      detail: "Settings, installed channels and system data that differ from Kestrel Lab's copies. Taking the backup's keeps the imported channels working.".localized,
                                      files: systemFiles, useBackup: true))
        }
        let hasMiiChannel = fm.fileExists(atPath: source.appendingPathComponent("title/00010002/48414341/content/title.tmd").path)
        return WiiImportPlan(source: source, movesFiles: movesFiles, newFiles: newFiles, conflicts: conflicts, hasMiiChannel: hasMiiChannel)
    }

    struct Outcome {
        var added = 0
        var replaced = 0
        var kept = 0
        var failed = 0
        var backupFolder: URL?
    }

    /// Adds the new files and the conflicts the player chose to take from the backup. Kestrel Lab's copy of anything
    /// replaced moves to a dated folder in `WiiNAND.importBackups` first.
    func apply(destination: URL = WiiNAND.root) -> Outcome {
        let fm = FileManager.default
        var outcome = Outcome()
        let stamp: String = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HHmmss"
            return formatter.string(from: Date())
        }()
        let backups = WiiNAND.importBackups.appendingPathComponent(stamp, isDirectory: true)

        func place(_ file: String) -> Bool {
            let from = source.appendingPathComponent(file), to = destination.appendingPathComponent(file)
            do {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
                if movesFiles { try fm.moveItem(at: from, to: to) } else { try fm.copyItem(at: from, to: to) }
                return true
            } catch {
                return false
            }
        }
        func setAside(_ relative: String) -> Bool {
            let from = destination.appendingPathComponent(relative)
            guard fm.fileExists(atPath: from.path) else { return true }
            let to = backups.appendingPathComponent(relative)
            do {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
                try fm.moveItem(at: from, to: to)
                outcome.backupFolder = backups
                return true
            } catch {
                return false
            }
        }

        try? fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for file in newFiles {
            if place(file) { outcome.added += 1 } else { outcome.failed += 1 }
        }
        for conflict in conflicts {
            guard conflict.useBackup else {
                outcome.kept += 1
                continue
            }
            // A save is replaced whole: Kestrel Lab's folder is set aside, then the backup's goes in.
            let asideOK = conflict.kind == .save ? setAside(conflict.id) : conflict.files.allSatisfy(setAside)
            guard asideOK else {
                outcome.failed += conflict.files.count
                continue
            }
            for file in conflict.files {
                if place(file) { outcome.replaced += 1 } else { outcome.failed += 1 }
            }
        }
        return outcome
    }
}
