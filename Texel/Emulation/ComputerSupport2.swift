import Foundation

/// The second set of home computers: the ZX Spectrum (Fuse), Amstrad CPC (Caprice32), Atari 8-bit (Atari800), Atari ST
/// (Hatari), the VIC-20, Commodore 128, Plus/4 and PET (VICE), the ZX81 (81), the Macintosh (Mini vMac), the Sharp X1
/// (X Millennium), the PC-98 (Neko Project II Kai) and the Apple II (AppleWin).
///
/// What ships: Fuse, Caprice32 and 81 carry the Spectrum's, CPC's and ZX81's ROMs, which Amstrad lets anyone share.
/// Atari800 falls back on Altirra's free OS and BASIC, and the Atari ST boots EmuTOS (GPL, bundled in Cores/emutos).
/// Neko Project II Kai simulates the PC-98's BIOS when there is none. Everything else is the player's own, added in
/// Settings › System files: Commodore's ROMs for the four VICE machines (built without them, as for the C64), the Mac
/// II ROM, the X1's IPL ROM and the Apple II's ROMs.
extension Computers {
    // MARK: Folders

    /// The folder in MemoryCards each game of the second set keeps its saves, disk copies and core files in.
    static func secondSetSaveName(_ kind: LibretroCore.Kind) -> String? {
        switch kind {
        case .fuse: "ZXSpectrum"
        case .cap32: "AmstradCPC"
        case .atari800: "Atari8bit"
        case .hatari: "AtariST"
        case .viceVIC20: "VIC20"
        case .viceC128: "C128"
        case .vicePlus4: "Plus4"
        case .vicePET: "PET"
        case .zx81: "ZX81"
        case .minivmac: "Mac"
        case .xmil: "X1"
        case .np2kai: "PC98"
        case .applewin: "AppleII"
        default: extrasSaveName(kind)
        }
    }

    /// Cores of the second set that get a folder of their own as their system directory: Atari800 scans its whole
    /// system folder for ROMs by checksum, Hatari reads tos.img and writes a temporary state file there, and Mini vMac
    /// keeps its ROM there. The others read the shared System folder (Fuse from the folder itself, X Millennium from
    /// System/xmil, Neko Project II Kai from System/np2kai, AppleWin from System/applewin, VICE from System/vice).
    static func secondSetSystemFolder(_ kind: LibretroCore.Kind) -> URL? {
        switch kind {
        case .atari800: atari800Folder
        case .hatari: hatariFolder
        case .minivmac: minivmacFolder
        default: nil
        }
    }

    /// Fuse looks for the ROMs it doesn't carry in the System folder itself.
    static var fuseFolder: URL { systemFolder }
    static var atari800Folder: URL { systemFolder.appendingPathComponent("atari800", isDirectory: true) }
    static var hatariFolder: URL { systemFolder.appendingPathComponent("hatari", isDirectory: true) }
    static var minivmacFolder: URL { systemFolder.appendingPathComponent("minivmac", isDirectory: true) }
    static var xmilFolder: URL { systemFolder.appendingPathComponent("xmil", isDirectory: true) }
    static var np2kaiFolder: URL { systemFolder.appendingPathComponent("np2kai", isDirectory: true) }
    static var applewinFolder: URL { systemFolder.appendingPathComponent("applewin", isDirectory: true) }
    static func viceMachineFolder(_ name: String) -> URL { viceFolder.appendingPathComponent(name, isDirectory: true) }
    static var viceDrivesFolder: URL { viceMachineFolder("DRIVES") }

    // MARK: The player's own ROMs

    /// When a ROM is needed: for every game, only for disks, or never (it improves or widens what runs).
    enum ROMNeed: Equatable { case always, disks, optional }

    /// One ROM file a core opens by name, and how to tell a player's file is it.
    struct ROM {
        /// The name the core opens.
        let file: String
        let folder: URL
        /// The sizes a good dump has.
        let sizes: Set<Int>
        let title: String
        /// Pieces of a player's file name (lower case) that say it is this ROM: part numbers and the usual words.
        let hints: [String]
        var need: ROMNeed = .always
        /// Models this ROM is needed for (the `computerModel` choice). Empty: every model.
        var models: Set<String> = []
        var url: URL { folder.appendingPathComponent(file) }
    }

    /// Every ROM file of the player's own the system's core can use, for System files. Empty for machines that need none.
    static func roms(for system: GameSystem) -> [ROM] {
        let drives = viceDrivesFolder
        let drive1541II = ROM(file: "dos1541ii-251968-03.bin", folder: drives, sizes: [16384], title: "1541-II drive",
                              hints: ["1541ii", "1541-ii", "1541_ii", "251968"], need: .disks)
        let drive1541 = ROM(file: "dos1541-325302-01+901229-05.bin", folder: drives, sizes: [16384], title: "1541 drive",
                            hints: ["325302", "901229", "1541"], need: .optional)
        switch system {
        case .vic20:
            let folder = viceMachineFolder("VIC20")
            return [
                ROM(file: "kernal.901486-07.bin", folder: folder, sizes: [8192], title: "KERNAL", hints: ["901486-07", "kernal"]),
                ROM(file: "basic-901486-01.bin", folder: folder, sizes: [8192], title: "BASIC", hints: ["901486-01", "basic"]),
                ROM(file: "chargen-901460-03.bin", folder: folder, sizes: [4096], title: "Character ROM", hints: ["901460", "char"]),
                drive1541II, drive1541,
            ]
        case .c128:
            let folder = viceMachineFolder("C128")
            return [
                ROM(file: "kernal-318020-05.bin", folder: folder, sizes: [16384], title: "KERNAL", hints: ["318020", "kernal128", "kernal-128", "kernal"]),
                ROM(file: "basiclo-318018-04.bin", folder: folder, sizes: [16384], title: "BASIC (low)", hints: ["318018", "basiclo", "basic-lo", "basic_lo"]),
                ROM(file: "basichi-318019-04.bin", folder: folder, sizes: [16384], title: "BASIC (high)", hints: ["318019", "basichi", "basic-hi", "basic_hi"]),
                ROM(file: "chargen-390059-01.bin", folder: folder, sizes: [8192], title: "Character ROM", hints: ["390059", "char"]),
                ROM(file: "basic-901226-01.bin", folder: folder, sizes: [8192], title: "C64 BASIC", hints: ["901226", "basic64", "basic"]),
                ROM(file: "kernal-901227-03.bin", folder: folder, sizes: [8192], title: "C64 KERNAL", hints: ["901227", "kernal64", "kernal"]),
                ROM(file: "dos1571-310654-05.bin", folder: drives, sizes: [32768], title: "1571 drive", hints: ["310654", "1571"], need: .disks),
            ]
        case .plus4:
            let folder = viceMachineFolder("PLUS4")
            return [
                ROM(file: "kernal-318004-05.bin", folder: folder, sizes: [16384], title: "KERNAL", hints: ["318004", "kernal"]),
                ROM(file: "basic-318006-01.bin", folder: folder, sizes: [16384], title: "BASIC", hints: ["318006", "basic"]),
                ROM(file: "3plus1-317053-01.bin", folder: folder, sizes: [16384], title: "3-plus-1 (low)", hints: ["317053", "3plus1lo", "3plus1-lo", "3-plus-1-lo", "function_lo", "funclo"]),
                ROM(file: "3plus1-317054-01.bin", folder: folder, sizes: [16384], title: "3-plus-1 (high)", hints: ["317054", "3plus1hi", "3plus1-hi", "3-plus-1-hi", "function_hi", "funchi"]),
                drive1541II, drive1541,
            ]
        case .pet:
            let folder = viceMachineFolder("PET")
            return [
                ROM(file: "kernal-4.901465-22.bin", folder: folder, sizes: [4096], title: "KERNAL 4", hints: ["901465-22", "kernal"]),
                ROM(file: "basic-4.901465-23-20-21.bin", folder: folder, sizes: [12288], title: "BASIC 4", hints: ["901465-23", "basic"]),
                ROM(file: "edit-4-80-b-50Hz.901474-04_.bin", folder: folder, sizes: [2048], title: "Editor (8032)", hints: ["901474-04", "edit"]),
                ROM(file: "characters-2.901447-10.bin", folder: folder, sizes: [2048], title: "Character ROM", hints: ["901447-10", "char"]),
                ROM(file: "dos2031-901484-03+05.bin", folder: drives, sizes: [16384], title: "2031 drive", hints: ["901484", "2031"], need: .disks),
            ]
        case .zxSpectrum:
            // Only the Pentagon's ROMs and TR-DOS, for .trd and .scl disks; every Amstrad-era model is built into Fuse.
            let folder = fuseFolder
            return [
                ROM(file: "128p-0.rom", folder: folder, sizes: [16384], title: "Pentagon 128 ROM 0", hints: ["128p-0", "128p0", "pentagon-0", "pentagon0"], need: .optional),
                ROM(file: "128p-1.rom", folder: folder, sizes: [16384], title: "Pentagon 128 ROM 1", hints: ["128p-1", "128p1", "pentagon-1", "pentagon1"], need: .optional),
                ROM(file: "trdos.rom", folder: folder, sizes: [16384], title: "TR-DOS", hints: ["trdos", "tr-dos"], need: .optional),
            ]
        case .atari8bit:
            // Atari800 finds them by checksum, whatever their names; without them it runs Altirra's.
            let folder = atari800Folder
            return [
                ROM(file: "ATARIXL.ROM", folder: folder, sizes: [16384], title: "XL/XE OS", hints: ["atarixl", "xl", "xe"], need: .optional),
                ROM(file: "ATARIOSB.ROM", folder: folder, sizes: [10240], title: "400/800 OS B", hints: ["atariosb", "osb", "os-b"], need: .optional),
                ROM(file: "ATARIBAS.ROM", folder: folder, sizes: [8192], title: "BASIC", hints: ["ataribas", "basic"], need: .optional),
            ]
        case .atariST:
            return [ROM(file: "tos-own.img", folder: hatariFolder, sizes: [196608, 262144, 524288], title: "TOS", hints: ["tos"], need: .optional)]
        case .mac:
            return [ROM(file: "MacII.ROM", folder: minivmacFolder, sizes: [262144], title: "Macintosh II ROM", hints: ["macii", "mac2", "mac ii", "mac_ii", "mac-ii"])]
        case .x1:
            return [ROM(file: "IPLROM.X1", folder: xmilFolder, sizes: [4096, 8192, 16384, 32768], title: "IPL ROM", hints: ["iplrom", "ipl"])]
        case .pc98:
            // Recommended, not needed: Neko Project II Kai simulates the BIOS, but text needs the font.
            let folder = np2kaiFolder
            return [
                ROM(file: "font.rom", folder: folder, sizes: [], title: "Font", hints: ["font"], need: .optional),
                ROM(file: "bios.rom", folder: folder, sizes: [98304], title: "BIOS", hints: ["bios"], need: .optional),
                ROM(file: "itf.rom", folder: folder, sizes: [32768], title: "ITF", hints: ["itf"], need: .optional),
                ROM(file: "sound.rom", folder: folder, sizes: [16384], title: "Sound BIOS", hints: ["sound"], need: .optional),
            ]
        case .appleII:
            let folder = applewinFolder
            let enhanced: Set<String> = ["", "Apple //e (enhanced)"]
            return [
                ROM(file: "Apple2e_Enhanced.rom", folder: folder, sizes: [16384], title: "Apple IIe Enhanced ROM",
                    hints: ["apple2e_enhanced", "enhanced", "342-0304", "342-0303"], models: enhanced),
                ROM(file: "Apple2e_Enhanced_Video.rom", folder: folder, sizes: [4096], title: "Apple IIe Enhanced video ROM",
                    hints: ["enhanced_video", "342-0265", "video"], models: enhanced),
                ROM(file: "DISK2.rom", folder: folder, sizes: [256], title: "Disk II controller", hints: ["disk2", "341-0027"], need: .disks),
                ROM(file: "Apple2e.rom", folder: folder, sizes: [16384], title: "Apple IIe ROM", hints: ["apple2e.", "342-0135", "342-0134"],
                    models: ["Apple //e (original)"]),
                ROM(file: "Apple2_Plus.rom", folder: folder, sizes: [12288], title: "Apple II Plus ROM", hints: ["apple2_plus", "plus", "341-0011"],
                    models: ["Apple II Plus"]),
                ROM(file: "Apple2_Video.rom", folder: folder, sizes: [2048], title: "Apple II video ROM", hints: ["apple2_video", "341-0036", "video"],
                    models: ["Apple II Plus"]),
            ]
        default:
            // The extras batch (ExtrasBatch.swift).
            return extrasROMs(for: system)
        }
    }

    /// The ROMs installed now, by the names they have in the core's folder.
    static func installedROMs(for system: GameSystem) -> [String] {
        let fm = FileManager.default
        var names = roms(for: system).filter { fm.fileExists(atPath: $0.url.path) }.map(\.file)
        // The PC-98's font may be the bitmap version.
        if system == .pc98, fm.fileExists(atPath: np2kaiFolder.appendingPathComponent("font.bmp").path) { names.append("font.bmp") }
        return names
    }

    /// The ROMs still missing before this game can start, for the model chosen (nil: the default). Empty when it can.
    static func missingROMs(for system: GameSystem, file: URL, model: String? = nil) -> [ROM] {
        let fm = FileManager.default
        let disk = isDiskGame(file, system: system)
        let chosen = model ?? ""
        return roms(for: system).filter { rom in
            guard rom.need == .always || (rom.need == .disks && disk) else { return false }
            guard rom.models.isEmpty || rom.models.contains(chosen) else { return false }
            return !fm.fileExists(atPath: rom.url.path)
        }
    }

    /// The player's file as one of this system's ROMs: by the core's own name, then by the name's part numbers and words
    /// (among ROMs of its size), then by size alone when only one ROM has it, then by contents for Commodore's 8 KB ROMs.
    static func romName(for url: URL, system: GameSystem) -> ROM? {
        let all = roms(for: system)
        let name = url.lastPathComponent.lowercased()
        if let exact = all.first(where: { $0.file.lowercased() == name }) { return exact }
        if system == .pc98, name == "font.bmp" {
            return ROM(file: "font.bmp", folder: np2kaiFolder, sizes: [], title: "Font", hints: [], need: .optional)
        }
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { return nil }
        let sized = all.filter { $0.sizes.isEmpty || $0.sizes.contains(size) }
        if let hinted = sized.first(where: { rom in rom.hints.contains { name.contains($0) } }) { return hinted }
        if sized.count == 1 { return sized[0] }
        // Commodore's 8 KB BASIC V2 carries "CBMBASIC" after its two start vectors; a KERNAL ends with the 6502's vectors.
        if size == 8192, let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            let basic = data[4..<12].elementsEqual("CBMBASIC".utf8)
            return sized.first { rom in basic ? rom.title.contains("BASIC") : rom.title.contains("KERNAL") }
        }
        return nil
    }

    /// Copies the player's file into place. A plain 1541 ROM also stands in for the 1541-II VICE emulates for disks.
    static func installROM(_ data: Data, as rom: ROM) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: rom.folder, withIntermediateDirectories: true)
        try data.write(to: rom.url, options: .atomic)
        var url = rom.url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        let twin = viceDrivesFolder.appendingPathComponent("dos1541ii-251968-03.bin")
        if rom.file == "dos1541-325302-01+901229-05.bin", !fm.fileExists(atPath: twin.path) {
            try data.write(to: twin, options: .atomic)
        }
    }

    static func removeROMs(for system: GameSystem) {
        for name in installedROMs(for: system) {
            let rom = roms(for: system).first { $0.file == name }
            let url = rom?.url ?? np2kaiFolder.appendingPathComponent(name)
            // Drive ROMs are shared with the other Commodore machines: they stay.
            guard rom?.folder != viceDrivesFolder else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Models

    /// The core option that picks the machine, and the models to choose from (the first is the default), for the
    /// systems where a game can need a particular one.
    static func modelChoices(for system: GameSystem) -> (key: String, models: [(id: String, title: String)])? {
        switch system {
        case .zxSpectrum:
            return ("fuse_machine", [("Spectrum 48K", "48K"), ("Spectrum 128K", "128K"), ("Spectrum +2", "+2"), ("Spectrum +2A", "+2A"),
                              ("Spectrum +3", "+3"), ("Pentagon 128K", "Pentagon 128 (TR-DOS)")])
        case .amstradCPC:
            return ("cap32_model", [("6128", "CPC 6128"), ("464", "CPC 464"), ("664", "CPC 664"), ("6128+", "CPC 6128 Plus")])
        case .atari8bit:
            return ("atari800_system", [("130XE (128K)", "130XE"), ("800XL (64K)", "800XL"), ("400/800 (OS B)", "400/800"), ("XEGS", "XE Game System")])
        case .atariST:
            return ("hatari_machinetype", [("st", "ST"), ("ste", "STE"), ("megast", "Mega ST"), ("megaste", "Mega STE")])
        case .appleII:
            return ("applewin_machine", [("Apple //e (enhanced)", "Apple IIe Enhanced"), ("Apple //e (original)", "Apple IIe"), ("Apple II Plus", "Apple II Plus")])
        default:
            return extrasModelChoices(for: system)
        }
    }

    // MARK: Before a game starts

    /// Games on disks, which need a drive's ROM and get a copy of their disks to write to.
    static func isDiskGame(_ file: URL, system: GameSystem) -> Bool {
        let ext = file.pathExtension.lowercased()
        if ext == "m3u", let first = (try? DiscFiles.companions(of: file))?.first { return isDiskGame(first, system: system) }
        switch system {
        case .vic20, .c128, .plus4, .pet: return c64DiskExtensions.contains(ext)
        case .appleII: return ["dsk", "do", "po", "nib", "woz", "2mg", "2img", "gz"].contains(ext)
        default: return false
        }
    }

    /// Disk images each core writes into the file it was given: the game plays its own copy, kept in its save folder.
    private static func writtenDisks(_ kind: LibretroCore.Kind) -> Set<String> {
        switch kind {
        case .viceVIC20, .viceC128, .vicePlus4, .vicePET: return c64DiskExtensions
        case .hatari: return ["st", "msa", "dim", "stx"]
        case .atari800: return ["atr", "xfd", "atx"]
        case .minivmac: return ["dsk", "img", "hvf", "image"]
        case .xmil: return ["d88", "88d", "2d", "2hd", "hdm", "xdf", "dup", "dx1"]
        case .np2kai: return ["d88", "88d", "d98", "98d", "fdi", "xdf", "hdm", "dup", "2hd", "nfd", "fdd", "hdi", "nhd", "thd", "hdd"]
        case .cap32: return ["dsk"]
        case .applewin: return ["dsk", "do", "po", "nib", "woz", "2mg", "2img", "hdv"]
        default: return extrasWrittenDisks(kind)
        }
    }

    /// The file the core opens: for a core that writes to its disks, the game's own copy of them (copied on its first
    /// start, kept after), so the player's file stays as it was. Otherwise the file itself.
    static func launchFile(for kind: LibretroCore.Kind, file: URL, game: UUID) -> URL {
        if kind == .vice, let folder = saveFolder(for: kind, game: game) { return c64WorkingCopy(of: file, in: folder) }
        let disks = writtenDisks(kind)
        guard !disks.isEmpty, let folder = saveFolder(for: kind, game: game) else { return file }
        return workingCopy(of: file, in: folder, disks: disks)
    }

    static func workingCopy(of file: URL, in folder: URL, disks: Set<String>) -> URL {
        let fm = FileManager.default
        let ext = file.pathExtension.lowercased()
        let copies = folder.appendingPathComponent("Disks", isDirectory: true)
        do {
            if disks.contains(ext) {
                let copy = copies.appendingPathComponent(file.lastPathComponent)
                if !fm.fileExists(atPath: copy.path) {
                    try fm.createDirectory(at: copies, withIntermediateDirectories: true)
                    try fm.copyItem(at: file, to: copy)
                }
                return copy
            }
            if ext == "m3u" {
                let images = try DiscFiles.companions(of: file)
                guard !images.isEmpty, images.allSatisfy({ disks.contains($0.pathExtension.lowercased()) }) else { return file }
                try fm.createDirectory(at: copies, withIntermediateDirectories: true)
                for image in images {
                    let copy = copies.appendingPathComponent(image.lastPathComponent)
                    if !fm.fileExists(atPath: copy.path) { try fm.copyItem(at: image, to: copy) }
                }
                let list = copies.appendingPathComponent(file.lastPathComponent)
                try (images.map(\.lastPathComponent).joined(separator: "\n") + "\n").write(to: list, atomically: true, encoding: .utf8)
                return list
            }
        } catch {
            NSLog("texel-emu couldn't copy the disk %@: %@", file.lastPathComponent, error.localizedDescription)
        }
        return file
    }

    /// Sets up what a core of the second set reads at start: the Atari ST's TOS (the player's own, else EmuTOS for the
    /// chosen model), and the C64 BASIC and KERNAL a C128 shares with the C64 when the player added them for the C64.
    static func prepareSecondSet(_ kind: LibretroCore.Kind, model: String?) {
        let fm = FileManager.default
        switch kind {
        case .hatari:
            let target = hatariFolder.appendingPathComponent("tos.img")
            let own = hatariFolder.appendingPathComponent("tos-own.img")
            let ste = model == "ste" || model == "megaste"
            let source = fm.fileExists(atPath: own.path) ? own
                : Bundle.main.url(forResource: "emutos", withExtension: nil)?.appendingPathComponent(ste ? "etos256us.img" : "etos192us.img")
            guard let source, let data = try? Data(contentsOf: source) else { return }
            try? fm.createDirectory(at: hatariFolder, withIntermediateDirectories: true)
            if (try? Data(contentsOf: target)) != data { try? data.write(to: target, options: .atomic) }
        case .viceC128:
            for (file, size) in [("basic-901226-01.bin", 8192), ("kernal-901227-03.bin", 8192)] {
                let target = viceMachineFolder("C128").appendingPathComponent(file)
                let c64 = c64ROMURL(file)
                guard !fm.fileExists(atPath: target.path), let data = try? Data(contentsOf: c64), data.count == size else { continue }
                try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: target, options: .atomic)
            }
        default:
            break
        }
    }

    // MARK: Core options

    /// Options set for every game on these cores, unless the player chose otherwise. Each turns off what a phone player
    /// would hit by accident (the cores' own on-screen keyboards, status bars and hotkeys) and starts tapes and disks
    /// by themselves.
    static func secondSetOptionDefaults(for kind: LibretroCore.Kind) -> [String: String] {
        switch kind {
        case .fuse:
            // 128K tapes start on a 128K; no joystick or speed notices over the picture.
            return ["fuse_auto_machine": "enabled", "fuse_auto_load": "enabled", "fuse_fast_load": "enabled",
                    "fuse_display_joystick_type": "disabled", "fuse_display_emulation_speed": "disabled"]
        case .cap32:
            // The combo key (Select plus a button types CAT or RUN"DISC) and the status bar are off; disks start by themselves.
            return ["cap32_combokey": "disabled", "cap32_statusbar": "disabled", "cap32_autorun": "enabled", "cap32_model": "6128"]
        case .atari800:
            // The video standard is set (the core's own default isn't a valid choice). The keyboard is polled.
            return ["atari800_ntscpal": "NTSC", "atari800_system": "130XE (128K)", "atari800_keyboard": "poll",
                    "atari800_vkbd_enabled": "disabled", "atari800_sioaccel": "enabled", "atari800_cassboot": "enabled"]
        case .hatari:
            return ["hatari_vkbd": "disabled", "hatari_machinetype": "st", "hatari_floppy_write_protection": "off",
                    "hatari_patch_tos": "enabled", "hatari_fastboot": "enabled", "hatari_drive_leds": "disabled"]
        case .viceVIC20, .viceC128, .vicePlus4, .vicePET:
            // As for the C64 (Computers.optionDefaults). The machines stay PAL so one set of ROMs runs every game; the
            // VIC-20 takes the memory expansion a program asks for.
            var options = optionDefaults(for: .vice)
            switch kind {
            case .viceVIC20: options.merge(["vice_vic20_model": "VIC20 PAL", "vice_vic20_memory_expansions": "auto"]) { _, new in new }
            case .viceC128: options["vice_c128_model"] = "C128 PAL"
            case .vicePlus4: options["vice_plus4_model"] = "PLUS4 PAL"
            case .vicePET: options["vice_pet_model"] = "8032"
            default: break
            }
            return options
        case .zx81:
            // 81 polls the keyboard; its own overlay stays shut (Select is patched out).
            return ["81_fast_load": "enabled"]
        case .minivmac:
            return ["minivmac_kbdtype": "Callback", "minivmac_Statusbar": "disabled"]
        case .np2kai:
            // F12 opens Neko Project's own menu; the pad's Select stays the joystick's, not that menu.
            return ["np2kai_joynp2menu": "OFF"]
        case .applewin:
            return ["applewin_machine": "Apple //e (enhanced)"]
        default:
            return extrasOptionDefaults(for: kind)
        }
    }

    /// Options that follow the game file: the Spectrum model its disks need, the CPC Plus for cartridges.
    static func secondSetOptionDefaults(for kind: LibretroCore.Kind, file: URL) -> [String: String] {
        let ext = file.pathExtension.lowercased()
        switch kind {
        case .fuse where ext == "dsk": return ["fuse_machine": "Spectrum +3"]
        case .fuse where ext == "trd" || ext == "scl": return ["fuse_machine": "Pentagon 128K"]
        case .cap32 where ext == "cpr": return ["cap32_model": "6128+"]
        default: return [:]
        }
    }

    /// Why a game of the second set can't start, when it is something the player can fix.
    static func secondSetLoadProblem(for kind: LibretroCore.Kind, system: GameSystem, file: URL, model: String?) -> String? {
        let ext = file.pathExtension.lowercased()
        if kind == .hatari, ext == "ipf" {
            return "This build can't open IPF disk images. Use an ST or MSA copy of the disk instead.".localized
        }
        if kind == .fuse, ext == "trd" || ext == "scl" || model == "Pentagon 128K" {
            let missing = roms(for: .zxSpectrum).filter { !FileManager.default.fileExists(atPath: $0.url.path) }
            if !missing.isEmpty {
                return "TR-DOS disks run on the Pentagon 128, whose ROMs aren't included: add 128p-0.rom, 128p-1.rom and trdos.rom in Settings › System files.".localized
            }
        }
        let missing = missingROMs(for: system, file: file, model: model)
        guard !missing.isEmpty else { return nil }
        return String(format: "Add your %@ ROMs in Settings › System files to play this game. Still missing: %@.".localized,
                      system.name, missing.map(\.title).joined(separator: ", "))
    }

    // MARK: Controller ports

    /// The joystick a ZX Spectrum game reads, a per-game choice.
    static let spectrumJoysticks: [(id: String, title: String, device: UInt32)] = [
        ("kempston", "Kempston", 0x201), ("sinclair", "Sinclair (keys 6 to 0)", 0x301), ("cursor", "Cursor (keys 5 to 8)", 0x101),
    ]

    /// The libretro device each port of these cores takes, where it isn't the plain joypad: Fuse's joystick type and its
    /// keyboard, and 81's joystick and keyboard (81 forgets its devices when a game loads, so this runs after the load).
    /// Nil leaves the port as the frontend connects it.
    static func portDevice(_ kind: LibretroCore.Kind, port: Int, joystick: String?) -> UInt32? {
        switch (kind, port) {
        case (.fuse, 0): return (spectrumJoysticks.first { $0.id == joystick } ?? spectrumJoysticks[0]).device
        case (.fuse, 1): return 0x401 // Sinclair 2: the second player's keys 1 to 5.
        case (.zx81, 0): return 0x101
        default: return nil
        }
    }

    /// Ports past the players' that hold the keyboard: Fuse reads it on port 3, 81 on port 2.
    static func keyboardPorts(_ kind: LibretroCore.Kind) -> [(port: UInt32, device: UInt32)] {
        switch kind {
        case .fuse: return [(2, 0x103)]
        case .zx81: return [(1, 0x103)]
        default: return []
        }
    }
}
