import Foundation

/// Kestrel Lab › BIOS in the Files app: every BIOS, key and system file the player has added, one folder per console.
/// The files there are hard links to the copies the cores read, so they take no extra space. Files the player copies
/// in are checked and installed like ones picked in Settings › System files, then replaced by the installed copy.
/// Deleting a file here doesn't remove it from the app (it comes back); Remove in System files does.
/// Switch firmware is left out (hundreds of files); a firmware zip or folder copied into Switch is installed.
enum BIOSFolder {
    static var url: URL { URL.documentsDirectory.appending(path: "BIOS", directoryHint: .isDirectory) }

    private static let queue = DispatchQueue(label: "kestrel.biosFolder", qos: .utility)
    private static let mirroredKey = "kestrel.biosFolder.mirrored"
    private static let triedKey = "kestrel.biosFolder.tried"
    /// Brings the folder up to date in the background. Called when the app becomes active and after a system file
    /// is installed or removed.
    static func changed() {
        // Installs made by a sync call this again; the queue runs that pass after, and it finds nothing new.
        queue.async { sync() }
    }

    static func folderName(_ system: GameSystem) -> String {
        system.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func sync() {
        let fm = FileManager.default
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        writeReadMe()
        let defaults = UserDefaults.standard
        var mirrored = Set(defaults.stringArray(forKey: mirroredKey) ?? [])
        var tried = Set(defaults.stringArray(forKey: triedKey) ?? [])

        // 1. Links whose installed file is gone (removed in the app) go too.
        let current = Set(sources().map(\.relative))
        for relative in mirrored.subtracting(current) {
            try? fm.removeItem(at: url.appending(path: relative))
            mirrored.remove(relative)
        }

        // 2. Files the player copied in: install them, then let step 3 put the installed copy back.
        var present = Set<String>()
        for folder in (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let kinds = SystemFile.allCases.filter { folderName($0.system) == folder.lastPathComponent }
            let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                                                     options: [.skipsHiddenFiles])) ?? []
            for item in items {
                let relative = "\(folder.lastPathComponent)/\(item.lastPathComponent)"
                if mirrored.contains(relative) { continue }
                let signature = signature(item)
                present.insert(signature)
                if tried.contains(signature) || isStillCopying(item) { continue }
                var installed = false
                for kind in kinds {
                    do { _ = try kind.install([item]); installed = true; break } catch { continue }
                }
                if installed { try? fm.removeItem(at: item) } else { tried.insert(signature) }
            }
        }
        // Forget failed files once they're gone, so a fixed copy with the same name is tried again.
        tried.formIntersection(present)

        // 3. Every installed file, linked into its console's folder.
        for source in sources() {
            let destination = url.appending(path: source.relative)
            try? fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) {
                if sameFile(source.url, destination) { mirrored.insert(source.relative); continue }
                // The player's own file with this name: leave it (step 2 installs it next time).
                guard mirrored.contains(source.relative) else { continue }
                try? fm.removeItem(at: destination)
            }
            do {
                try fm.linkItem(at: source.url, to: destination)
            } catch {
                guard (try? fm.copyItem(at: source.url, to: destination)) != nil else { continue }
            }
            mirrored.insert(source.relative)
        }
        defaults.set(Array(mirrored), forKey: mirroredKey)
        defaults.set(Array(tried), forKey: triedKey)
    }

    /// Every installed file and where it shows in the BIOS folder ("Console/name").
    private static func sources() -> [(url: URL, relative: String)] {
        var list: [(URL, String)] = []
        var seen = Set<String>()
        for kind in SystemFile.allCases {
            for file in kind.installedFiles {
                let resolved = file.resolvingSymlinksInPath()
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
                let relative = "\(folderName(kind.system))/\(file.lastPathComponent)"
                if seen.insert(relative).inserted { list.append((resolved, relative)) }
            }
        }
        return list
    }

    private static func sameFile(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        guard let x = try? fm.attributesOfItem(atPath: a.path)[.systemFileNumber] as? Int,
              let y = try? fm.attributesOfItem(atPath: b.path)[.systemFileNumber] as? Int else { return false }
        return x == y
    }

    private static func signature(_ item: URL) -> String {
        let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return "\(item.deletingLastPathComponent().lastPathComponent)/\(item.lastPathComponent)|\(size)"
    }

    private static func isStillCopying(_ item: URL) -> Bool {
        guard let modified = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return false }
        return Date().timeIntervalSince(modified) < 3
    }

    private static func writeReadMe() {
        let file = url.appending(path: "Read me.txt")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let text = """
        Kestrel Lab BIOS folder

        Every BIOS, key and system file you have added to Kestrel Lab shows here, in a folder per console. \
        They take no extra space: each is the same file the emulator reads.

        To add one, copy it into its console's folder (make the folder if it isn't here yet, named as in the app, \
        for example "PlayStation" or "Saturn") and open Kestrel Lab. It is checked and installed like a file picked \
        in Settings › System files. A file that isn't the right kind stays where it is.

        Deleting a file here doesn't remove it from the app; use Remove in Settings › System files.
        Switch firmware isn't listed (it is hundreds of files); a firmware zip or folder copied into Switch is installed.
        """
        try? Data(text.utf8).write(to: file, options: .atomic)
    }
}

extension SystemFile {
    /// Where each installed file of this kind lives. Switch firmware is left out of the BIOS folder.
    var installedFiles: [URL] {
        let fm = FileManager.default
        func existing(_ urls: [URL]) -> [URL] { urls.filter { fm.fileExists(atPath: $0.path) } }
        switch self {
        case .switchFirmware: return []
        case .switchKeys: return existing([SwitchCore.keysURL])
        case .switchTitleKeys: return existing([SwitchCore.keysURL.deletingLastPathComponent().appending(path: "title.keys")])
        case .wiiuKeys: return existing([Self.wiiuKeysFile]).isEmpty ? existing([Self.wiiuEngineKeys]) : existing([Self.wiiuKeysFile])
        case .ps2BIOS: return existing(installed.map { Self.ps2BIOSFolder.appending(path: $0) })
        case .n3dsKeys: return existing([Self.n3dsKeysFile])
        case .n3dsSeeds: return existing([Self.n3dsSeedsFile])
        case .vitaKeys: return existing([Self.vitaKeysFile])
        case .arcadeBIOS: return existing(ArcadeSets.installedSupportFiles.map { ArcadeSets.biosFolder.appending(path: $0) }) + ArcadeSets.installedDisks
        case .neoGeoBIOS, .neoGeoCDBIOS: return existing(installed.map { NeoGeo.systemFolder.appending(path: $0) })
        // blueMSX reads its BIOS from its own Machines/Shared Roms folder, not the shared System folder.
        case .msxBIOS: return existing(installed.map { Computers.msxROMFolder.appending(path: $0) })
        // VICE reads the C64's ROMs from vice/C64 and vice/DRIVES inside the System folder.
        case .c64ROMs: return existing(installed.map { Computers.c64ROMURL($0) })
        // The second set of computers keeps each ROM in its core's own folder (Computers.roms(for:)).
        case .vic20ROMs, .c128ROMs, .plus4ROMs, .petROMs, .spectrumROMs, .atari8bitROMs, .atariSTTOS, .macROM, .x1ROM, .pc98BIOS, .appleIIROMs:
            let roms = computerSystem.map(Computers.roms(for:)) ?? []
            return existing(installed.map { name in roms.first { $0.file == name }?.url ?? Computers.np2kaiFolder.appendingPathComponent(name) })
        // Flycast reads the boards' BIOS sets from System/dc; the disc images are kept in NAOMI/disks.
        case .naomiBIOS: return existing(NaomiSets.installedBIOS.map { NaomiSets.biosFolder.appending(path: $0) }) + NaomiSets.installedDisks
        default:
            // BIOS files kept in the shared System folder under the names `installed` lists.
            return existing(installed.map { Self.system.appending(path: $0) })
        }
    }
}
