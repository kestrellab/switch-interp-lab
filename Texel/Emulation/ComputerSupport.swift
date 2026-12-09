import Foundation
import ZIPFoundation
import zlib

/// What the home computer cores need around them: the folders they keep their files in, the core options Kestrel Lab
/// starts them with, the player's own BIOS and Kickstart files, and the disk a game boots from.
///
/// Kestrel Lab ships no system ROM of any of these machines. MSX cartridges boot on C-BIOS (a free replacement BIOS,
/// bundled), Amiga games on AROS (built into PUAE); DOSBox Pure needs none. A real MSX2+ BIOS or Kickstart is optional, added in
/// Settings › System files. The Commodore 64 needs the player's own KERNAL, BASIC, character and 1541 ROMs (VICE is
/// built without Commodore's).
enum Computers {
    static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    static var systemFolder: URL { support.appendingPathComponent("System", isDirectory: true) }

    /// Each game keeps its saves, disk writes and the core's own files in a folder of its own, as on the Saturn.
    static func saveFolder(for kind: LibretroCore.Kind, game: UUID) -> URL? {
        let name: String
        switch kind {
        case .blueMSX: name = "MSX"
        case .vice: name = "C64"
        case .puae: name = "Amiga"
        case .dosboxPure: name = "DOS"
        default:
            guard let second = secondSetSaveName(kind) else { return nil }
            name = second
        }
        return support.appendingPathComponent("MemoryCards/\(name)/" + game.uuidString, isDirectory: true)
    }

    /// blueMSX reads its machines and databases from the system directory itself, so it gets a folder of its own there.
    static func systemFolder(for kind: LibretroCore.Kind) -> URL? {
        kind == .blueMSX ? blueMSXFolder : secondSetSystemFolder(kind)
    }

    // MARK: MSX

    static var blueMSXFolder: URL { systemFolder.appendingPathComponent("bluemsx", isDirectory: true) }
    /// Where blueMSX's machine configurations look for ROMs ("Machines/Shared Roms/…").
    static var msxROMFolder: URL { blueMSXFolder.appendingPathComponent("Machines/Shared Roms", isDirectory: true) }
    /// The ROMs of blueMSX's "MSX2+" machine as Kestrel Lab ships it (trimmed to these three): the MSX2+ BIOS, its
    /// extension (BASIC and the sub-ROM) and the disk drive's ROM. With all three, disks and tapes run; without them
    /// cartridges run on C-BIOS.
    static let msxBIOSNames = ["MSX2P.rom", "MSX2PEXT.rom", "PANASONICDISK.rom"]
    /// The size of each, in `msxBIOSNames` order.
    static let msxBIOSSizes = [32768, 16384, 16384]

    static var installedMSXBIOS: [String] {
        msxBIOSNames.filter { FileManager.default.fileExists(atPath: msxROMFolder.appendingPathComponent($0).path) }
    }

    static var hasMSXBIOS: Bool { installedMSXBIOS.count == msxBIOSNames.count }

    /// Unpacks blueMSX's databases, C-BIOS and machine files beside any BIOS the player added, without touching those.
    static func prepareBlueMSX() {
        let fm = FileManager.default
        let target = blueMSXFolder
        guard !fm.fileExists(atPath: target.appendingPathComponent("Databases/msxromdb.xml").path),
              BundledArchive.contains("bluemsx_assets") else { return }
        let staging = systemFolder.appendingPathComponent(".bluemsx-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        do {
            try BundledArchive.expand("bluemsx_assets", into: staging)
            let walker = fm.enumerator(at: staging, includingPropertiesForKeys: [.isRegularFileKey])
            let base = staging.standardizedFileURL.pathComponents.count
            while let item = walker?.nextObject() as? URL {
                guard (try? item.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let relative = item.standardizedFileURL.pathComponents.dropFirst(base)
                let destination = relative.reduce(target) { $0.appendingPathComponent($1) }
                guard !fm.fileExists(atPath: destination.path) else { continue }
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: item, to: destination)
            }
        } catch {
            NSLog("texel-emu couldn't unpack bluemsx_assets: %@", error.localizedDescription)
        }
    }

    // MARK: Amiga

    /// The Kickstart ROMs PUAE looks for in the system folder, by the names it uses: 1.3 for the A500 (floppy games),
    /// 3.1 for the A1200 (WHDLoad and hard disk games, AGA games), and the A500+ and A600 ones.
    static let kickstarts: [(file: String, title: String, size: Int, crc: UInt32)] = [
        ("kick34005.A500", "Kickstart 1.3 (A500)", 262_144, 0xC4F0_F55F),
        ("kick40068.A1200", "Kickstart 3.1 (A1200)", 524_288, 0x1483_A091),
        ("kick37175.A500", "Kickstart 2.04 (A500+)", 524_288, 0xC3BD_B240),
        ("kick40063.A600", "Kickstart 3.1 (A600)", 524_288, 0xFC24_AE0D),
    ]

    static var installedKickstarts: [String] {
        kickstarts.map(\.file).filter { FileManager.default.fileExists(atPath: systemFolder.appendingPathComponent($0).path) }
    }

    /// Games that boot from a hard disk (WHDLoad archives and hard disk images) rather than a floppy.
    static func amigaBootsFromHardDisk(_ file: URL) -> Bool {
        ["lha", "hdf", "hdz"].contains(file.pathExtension.lowercased())
    }

    /// The Kickstart a player's file is: by PUAE's and Amiga Forever's names, then by checksum. Nil when it isn't one.
    static func kickstartName(for url: URL) -> String? {
        let name = url.lastPathComponent.lowercased()
        let byName: [String: String] = [
            "kick34005.a500": "kick34005.A500", "amiga-os-130.rom": "kick34005.A500",
            "kick40068.a1200": "kick40068.A1200", "amiga-os-310-a1200.rom": "kick40068.A1200",
            "kick37175.a500": "kick37175.A500", "amiga-os-204.rom": "kick37175.A500",
            "kick40063.a600": "kick40063.A600", "amiga-os-310-a600.rom": "kick40063.A600",
        ]
        if let known = byName[name] { return known }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let crc = data.withUnsafeBytes { CRC32.checksum($0) }
        return kickstarts.first { $0.crc == crc && $0.size == data.count }?.file
    }

    // MARK: Commodore 64

    static let c64DiskExtensions: Set<String> = ["d64", "d71", "d81", "g64", "x64", "g41", "d6z", "d7z", "d8z", "g6z", "g4z", "x6z", "nib", "nbz",
                                                 "d80", "d82", "d2m", "d4m"]

    /// VICE is built with no Commodore ROMs inside (Tools/patches/vice-0002 on the cores/c64-norom branch): it loads
    /// the player's own from its folder in the system directory, the machine's ROMs from vice/C64 and the drive's from
    /// vice/DRIVES, by VICE's own names.
    static var viceFolder: URL { systemFolder.appendingPathComponent("vice", isDirectory: true) }
    /// The ROMs a C64 game needs, by VICE's names: the KERNAL, BASIC and character ROMs for every game, and a 1541
    /// drive ROM for disks. For disks VICE emulates a 1541-II (`drive1541II`); a plain 1541 ROM is copied to that name
    /// too, as the two drives run the same DOS.
    static let c64ROMs: [(file: String, folder: String, size: Int, title: String)] = [
        ("kernal-901227-03.bin", "C64", 8192, "KERNAL"),
        ("basic-901226-01.bin", "C64", 8192, "BASIC"),
        ("chargen-901225-01.bin", "C64", 4096, "Character ROM"),
        ("dos1541ii-251968-03.bin", "DRIVES", 16384, "1541-II drive"),
        ("dos1541-325302-01+901229-05.bin", "DRIVES", 16384, "1541 drive"),
    ]
    static let drive1541II = "dos1541ii-251968-03.bin"

    static func c64ROMURL(_ file: String) -> URL {
        let folder = c64ROMs.first { $0.file == file }?.folder ?? "C64"
        return viceFolder.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(file)
    }

    static var installedC64ROMs: [String] {
        c64ROMs.map(\.file).filter { FileManager.default.fileExists(atPath: c64ROMURL($0).path) }
    }

    /// The ROMs still missing before this game can start: KERNAL, BASIC and character ROM always, a 1541-II drive ROM
    /// for disk games. Empty when the game can start.
    static func missingC64ROMs(for file: URL) -> [String] {
        let fm = FileManager.default
        var needed = c64ROMs.prefix(3).map(\.file)
        let ext = file.pathExtension.lowercased()
        if c64DiskExtensions.contains(ext) || ext == "m3u" { needed.append(drive1541II) }
        return needed.filter { !fm.fileExists(atPath: c64ROMURL($0).path) }
    }

    /// Which C64 ROM a player's file is: by its name, then by size and contents. Nil when it isn't one.
    static func c64ROMName(for url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let name = url.lastPathComponent.lowercased()
        switch data.count {
        case 8192:
            if name.contains("kernal") || name.contains("901227") { return c64ROMs[0].file }
            if name.contains("basic") || name.contains("901226") { return c64ROMs[1].file }
            // BASIC V2 carries its name after the two start vectors; the KERNAL ends with the 6502's NMI, reset and
            // IRQ vectors, which point into it ($E000-$FFFF).
            if data.count > 12, data[4..<12].elementsEqual("CBMBASIC".utf8) { return c64ROMs[1].file }
            let reset = Int(data[data.count - 4]) | Int(data[data.count - 3]) << 8
            return reset >= 0xE000 ? c64ROMs[0].file : nil
        case 4096:
            return c64ROMs[2].file
        case 16384:
            return name.contains("1541ii") || name.contains("1541-ii") || name.contains("1541_ii") || name.contains("251968")
                ? c64ROMs[3].file : c64ROMs[4].file
        default:
            return nil
        }
    }

    /// The disk a C64 game boots from. VICE writes saves and high scores to the disk itself, so each game plays a copy
    /// of its disks kept in its save folder (copied on first start, kept after); tapes, cartridges and programs are
    /// opened where they are.
    static func c64WorkingCopy(of file: URL, in folder: URL) -> URL {
        let fm = FileManager.default
        let ext = file.pathExtension.lowercased()
        let disks = folder.appendingPathComponent("Disks", isDirectory: true)
        do {
            if c64DiskExtensions.contains(ext) {
                let copy = disks.appendingPathComponent(file.lastPathComponent)
                if !fm.fileExists(atPath: copy.path) {
                    try fm.createDirectory(at: disks, withIntermediateDirectories: true)
                    try fm.copyItem(at: file, to: copy)
                }
                return copy
            }
            if ext == "m3u" {
                let images = try DiscFiles.companions(of: file)
                guard !images.isEmpty, images.allSatisfy({ c64DiskExtensions.contains($0.pathExtension.lowercased()) }) else { return file }
                try fm.createDirectory(at: disks, withIntermediateDirectories: true)
                for image in images {
                    let copy = disks.appendingPathComponent(image.lastPathComponent)
                    if !fm.fileExists(atPath: copy.path) { try fm.copyItem(at: image, to: copy) }
                }
                // The playlist names the disks by file name, which the copies keep.
                let list = disks.appendingPathComponent(file.lastPathComponent)
                let text = images.map(\.lastPathComponent).joined(separator: "\n") + "\n"
                try text.write(to: list, atomically: true, encoding: .utf8)
                return list
            }
        } catch {
            NSLog("texel-emu couldn't copy the C64 disk %@: %@", file.lastPathComponent, error.localizedDescription)
        }
        return file
    }

    // MARK: Core options

    /// Options set for every game on these cores, unless the player chose otherwise.
    static func optionDefaults(for kind: LibretroCore.Kind) -> [String: String] {
        switch kind {
        case .blueMSX:
            // The machine follows the file: MSX2+ (the player's BIOS) when it is there, otherwise C-BIOS for cartridges
            // (blueMSX's own fallback). Select would open blueMSX's own keyboard; Kestrel Lab draws its own.
            return ["bluemsx_msxtype": "Auto"]
        case .vice:
            // Keys type what the iPhone's keyboard shows (symbolic). No vicerc from an earlier session, no status bar.
            // Hotkeys that a typing player would hit by accident (End resets, F12 shows the status bar, Select opens
            // VICE's own keyboard) are off: Select is F1 and Start is Return, which most games start with.
            return ["vice_keyboard_keymap": "symbolic", "vice_read_vicerc": "disabled", "vice_statusbar_startup": "disabled",
                    "vice_mapper_reset": "---", "vice_mapper_statusbar": "---", "vice_mapper_vkbd": "---",
                    "vice_mapper_select": "RETROK_F1", "vice_mapper_start": "RETROK_RETURN",
                    "vice_floppy_write_protection": "disabled", "vice_joyport": "2"]
        case .puae:
            // Disk writes go to a copy in the game's save folder ("…_save.adf"), never into the game's own file. The
            // mouse/joystick toggle (Right Ctrl), the status bar (F12) and PUAE's own keyboard (Select) are off.
            return ["puae_floppy_write_redirect": "enabled", "puae_use_whdload": "enabled",
                    "puae_mapper_mouse_toggle": "---", "puae_mapper_statusbar": "---",
                    "puae_mapper_select": "RETROK_ESCAPE", "puae_mapper_start": "RETROK_RETURN",
                    "puae_physicalmouse": "enabled", "puae_statusbar_startup": "disabled"]
        case .dosboxPure:
            // The mouse moves by relative steps (a finger drags it, `ComputerMouseSurface`). Its 3dfx Voodoo emulation
            // draws in software on several threads (no OpenGL context). Save states on; gamepad mapping from DOSBox
            // Pure's own database of games.
            return ["dosbox_pure_mouse_input": "virtual", "dosbox_pure_voodoo_perf": "1", "dosbox_pure_savestate": "on",
                    "dosbox_pure_auto_mapping": "true"]
        default:
            return secondSetOptionDefaults(for: kind)
        }
    }

    /// Options that depend on the game file and on the player's own system files.
    static func optionDefaults(for kind: LibretroCore.Kind, file: URL) -> [String: String] {
        guard kind == .puae else { return secondSetOptionDefaults(for: kind, file: file) }
        // The model PUAE picks for the file wants a Kickstart; with none, AROS (built in). When the player has only the
        // other machine's Kickstart, the machine follows it rather than falling back to AROS.
        let installed = Set(installedKickstarts)
        let hardDisk = amigaBootsFromHardDisk(file)
        let wanted = hardDisk ? "kick40068.A1200" : "kick34005.A500"
        if installed.contains(wanted) { return [:] }
        if !hardDisk, installed.contains("kick40068.A1200") { return ["puae_model": "A1200"] }
        if hardDisk, installed.contains("kick34005.A500") { return ["puae_model": "A500"] }
        return ["puae_kickstart": "aros"]
    }

    /// Why a computer game couldn't start, when it is something the player can fix.
    static func loadProblem(for kind: LibretroCore.Kind, system: GameSystem, file: URL, model: String? = nil) -> String? {
        if kind.isSecondComputer { return secondSetLoadProblem(for: kind, system: system, file: file, model: model) }
        let ext = file.pathExtension.lowercased()
        switch kind {
        case .blueMSX where ["dsk", "cas", "m3u"].contains(ext) && !hasMSXBIOS:
            return "MSX disks and tapes need an MSX2+ BIOS from your own computer (MSX2P.rom, MSX2PEXT.rom and PANASONICDISK.rom). Add them in Settings › System files. Cartridges run without them.".localized
        case .puae where ext == "ipf":
            return "This build can't open IPF disk images. Use an ADF copy of the disk instead.".localized
        default:
            return nil
        }
    }
}

/// zlib's CRC-32, for telling system files apart.
enum CRC32 {
    static func checksum(_ bytes: UnsafeRawBufferPointer) -> UInt32 {
        guard let base = bytes.bindMemory(to: UInt8.self).baseAddress, !bytes.isEmpty else { return 0 }
        return UInt32(truncatingIfNeeded: crc32(0, base, UInt32(bytes.count)))
    }
}

/// DOS games come as a ZIP of the game's folder (or the same renamed .dosz), opened by DOSBox Pure as they are.
enum DOSGames {
    /// File types only console and computer games use: a ZIP holding any of these is not a DOS game.
    private static let consoleOnly: Set<String> = [
        "nes", "sfc", "smc", "gb", "gbc", "gba", "nds", "n64", "z64", "v64", "md", "gen", "smd", "sms", "gg", "sg", "pce",
        "a26", "lnx", "ngp", "ngc", "ws", "wsc", "vb", "j64", "jag", "3ds", "cia", "nsp", "xci", "wbfs", "rvz", "gcz", "cso",
        "pbp", "adf", "adz", "dms", "d64", "t64", "crt", "mx1", "mx2", "neo",
        "st", "msa", "stx", "atr", "xex", "tzx", "cdt", "woz", "d88", "hdm", "d98",
        "unif", "sgb", "ids", "tgc", "a78", "a52", "ngpc", "vboy", "zso",
    ]

    /// A ZIP is taken for a DOS game when it holds a program (.exe, .com or .bat) and nothing only a console runs. MAME
    /// sets are checked before this, by their checksums, so an arcade ZIP is never taken. Anything else can be moved to
    /// DOS with Change system.
    static func isGame(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "dosz" { return true }
        guard ext == "zip", let archive = try? Archive(url: url, accessMode: .read) else { return false }
        var program = false
        var paths: [String] = []
        for entry in archive where entry.type == .file {
            let name = (entry.path as NSString).pathExtension.lowercased()
            if consoleOnly.contains(name) { return false }
            if name == "exe" || name == "com" || name == "bat" { program = true }
            paths.append(entry.path)
        }
        // A game one of the engines runs (Doom, Quake, a ScummVM adventure, an RPG Maker game) is unpacked and played
        // there instead (EngineGames).
        return program && EngineGames.system(forArchiveNames: paths) == nil
    }
}
