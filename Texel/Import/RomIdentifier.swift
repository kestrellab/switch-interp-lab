import Foundation

/// Decides which system a file belongs to, by extension first and by disc header when the extension is shared.
enum RomIdentifier {
    /// Extensions that can be the main file of a game.
    static let romExtensions: Set<String> = Set<String>([
        "nes", "fds", "unf", "sfc", "smc", "n64", "z64", "v64", "gb", "gbc", "gba", "nds", "dsi",
        "md", "gen", "smd", "cue", "ccd", "pbp", "chd", "m3u", "cso", "cdi", "gdi", "gcm", "gcz", "wbfs", "wad",
        "rvz", "wia", "wud", "wux", "wua", "rpx", "iso", "ciso", "bin", "3ds", "cci", "cia", "cxi", "3dsx", "elf", "pkg", "nsp", "nro", "xci",
        "sms", "gg", "sg", "pce", "a26", "lnx", "lyx", "ngp", "ngc", "ngpc", "npc", "ws", "wsc", "pc2", "vb", "vboy", "neo", "j64", "jag",
        // The second batch: Atari 7800 and 5200, ColecoVision, Intellivision, Pokémon Mini. PC-FX discs come as .cue, .ccd
        // or .chd, recognised by their boot sector.
        "a78", "a52", "col", "cv", "int", "min",
    ]).union(computerExtensions)

    // MARK: Home computers
    /// MSX (cartridges, disks, tapes), Commodore 64 (disks, tapes, cartridges, programs), Amiga (floppies, hard disks,
    /// WHDLoad archives) and DOS (a ZIP of the game's folder renamed .dosz; plain ZIPs are checked by `DOSGames`).
    /// IPF floppies aren't taken: the library that reads them isn't free software.
    static let computerExtensions: Set<String> = [
        "mx1", "mx2", "rom", "dsk", "cas",
        "d64", "d71", "d81", "g64", "x64", "t64", "tap", "prg", "crt",
        "adf", "adz", "dms", "hdf", "hdz", "lha",
        "dosz",
    ]

    static func computer(for url: URL) -> GameSystem? {
        switch url.pathExtension.lowercased() {
        case "mx1", "mx2", "dsk", "cas": return .msx
        // An MSX cartridge opens with "AB" at its start (or at 16 KB, for those that start at page 2).
        case "rom": return romSystem(url)
        case "d64", "d71", "d81", "g64", "x64", "t64", "tap", "prg", "crt": return .c64
        case "adf", "adz", "dms", "hdf", "hdz", "lha": return .amiga
        case "dosz": return .dos
        default: return nil
        }
    }

    /// .rom is used by several consoles; the file's own header tells most of them apart.
    static func romSystem(_ url: URL) -> GameSystem? {
        if isMSXCartridge(url) { return .msx }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        // Jaguar cartridges carry the boot ROM's memory-width word, 04 04 04 04, at 0x400 (0x2400 with a copier header).
        let width: [UInt8] = [4, 4, 4, 4]
        if read(url, at: 0x400, count: 4) == width || read(url, at: 0x2400, count: 4) == width { return .jaguar }
        if let head = read(url, at: 0, count: 2), head.count == 2 {
            // ColecoVision cartridges open with AA 55 (or 55 AA for the test cartridge), and are at most 32 KB.
            if (head == [0xAA, 0x55] || head == [0x55, 0xAA]) && size <= 32 * 1024 { return .colecoVision }
            // Intellicart .rom images open with A8.
            if head[0] == 0xA8 && size <= 256 * 1024 { return .intellivision }
        }
        // Anything else this large is a Jaguar dump without the usual header; smaller ones are left for Change system.
        return size >= 1 << 20 ? .jaguar : nil
    }

    private static func isMSXCartridge(_ url: URL) -> Bool {
        let magic = Array("AB".utf8)
        return read(url, at: 0, count: 2) == magic || read(url, at: 0x4000, count: 2) == magic
    }

    static func isRom(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        // An arcade ROM set (a ZIP named and filled the way MAME expects) is opened by the core as it is, never unpacked.
        // A ZIP that isn't an arcade set can still be a DOS game, opened by DOSBox Pure as it is.
        if ArcadeSets.extensions.contains(ext) { return ArcadeSets.isArcadeFile(url) || DOSGames.isGame(url) }
        if ext == "rom" { return romSystem(url) != nil }
        return ext == "md" ? isMegaDriveImage(url) : romExtensions.contains(ext)
    }

    static func system(for url: URL) -> GameSystem? {
        switch url.pathExtension.lowercased() {
        case "nes", "fds", "unf": return .nes
        case "sfc", "smc": return .snes
        case "n64", "z64", "v64": return .n64
        case "gb": return .gb
        case "gbc": return .gbc
        case "gba": return .gba
        case "nds", "dsi": return .nds
        case "md": return isMegaDriveImage(url) ? .genesis : nil
        case "gen", "smd": return .genesis
        case "sms": return .masterSystem
        case "gg": return .gameGear
        case "sg": return .sg1000
        case "pce": return .pcEngine
        case "a26": return .atari2600
        case "lnx", "lyx": return .lynx
        case "ngp", "ngc", "ngpc", "npc": return .ngp
        case "ws", "wsc", "pc2": return .wonderSwan
        case "vb", "vboy": return .virtualBoy
        // Jaguar cartridges. Virtual Jaguar also opens .rom, .abs, .cof and .bin, which other consoles share; a file in one of
        // those can be moved to the Jaguar with Change system.
        case "j64", "jag": return .jaguar
        // TerraOnion's Neo Geo cartridge format. A MAME Neo Geo zip stays an Arcade game unless the player moves it.
        case "neo": return .neoGeo
        // The second batch. Their cores also open .bin and .rom, which other consoles share; such a file can be moved
        // with Change system.
        case "a78": return .atari7800
        case "a52": return .atari5200
        case "col", "cv": return .colecoVision
        case "int": return .intellivision
        case "min": return .pokemonMini
        case let ext where computerExtensions.contains(ext): return computer(for: url)
        case "zip", "7z":
            if ArcadeSets.isArcadeFile(url) { return ArcadeSets.set(for: url)?.isGame == true ? .arcade : nil }
            return DOSGames.isGame(url) ? .dos : nil
        case "m3u":
            guard let discs = try? DiscFiles.companions(of: url), let first = discs.first else { return nil }
            // A list of a computer's floppies (or tapes).
            if let computer = computer(for: first) { return computer }
            // Only follow disc images here. A playlist can name itself or another playlist.
            if ["gcm", "gcz", "rvz", "wia", "iso", "ciso", "gdi", "cdi", "chd", "cue", "ccd"].contains(first.pathExtension.lowercased()),
               let console = system(for: first), [.gamecube, .dreamcast, .saturn, .segaCD, .pcEngine, .neoGeoCD, .pcfx].contains(console) { return console }
            return .ps1
        case "chd":
            if isGDROM(url) { return .dreamcast }
            let tracks = chdTrackTypes(url)
            if startsWithAudioThenData(tracks) { return .pcEngine }
            guard tracks.first?.hasPrefix("MODE1") == true else { return .ps1 }
            // Saturn and Sega CD discs both open with a Mode 1 track; the boot header in the first sector tells them
            // apart. When that sector can't be read (an unusual codec) the game goes to the Saturn, and the player can
            // move it with Change system. A Mode 1 disc whose first sector reads but carries no Sega header is a Neo Geo
            // CD, the other Mode 1 console the app runs (its first sectors are the empty ISO 9660 system area).
            guard let head = CHDFirstSector.bytes(of: url) else { return .saturn }
            return segaDiscSystem(head) ?? .neoGeoCD
        case "cue":
            if let tracks = try? DiscFiles.companions(of: url),
               tracks.contains(where: { track in
                   guard let header = read(track, at: 0, count: 48) else { return false }
                   let magic = "SEGA SEGAKATANA".utf8
                   return header.starts(with: magic) || header.dropFirst(16).starts(with: magic)
               }) { return .dreamcast }
            if let tracks = try? DiscFiles.companions(of: url), let first = tracks.first,
               let console = read(first, at: 0, count: 48).flatMap(segaDiscSystem) { return console }
            if let tracks = try? DiscFiles.companions(of: url), tracks.contains(where: isSaturnDisc) { return .saturn }
            // PC-FX discs open, like PC Engine CDs, with an audio track; their first data track carries the PC-FX mark.
            if isPCFXCue(url) { return .pcfx }
            // Jaguar CD discs are written as audio tracks only (the game data sits in the second session's audio
            // tracks), which no other disc console here does.
            if isJaguarCD(cueTrackTypes(url)) { return .jaguar }
            if startsWithAudioThenData(cueTrackTypes(url)) { return .pcEngine }
            if let type = cueTrackTypes(url).first, type.hasPrefix("MODE1"), let first = (try? DiscFiles.companions(of: url))?.first,
               hasNeoGeoBootFile(first, sectorBytes: type.hasSuffix("2048") ? 2048 : 2352) { return .neoGeoCD }
            return .ps1
        case "ccd":
            // CloneCD images are only taken for the Saturn, the PC Engine CD and the PC-FX, whose cores open them.
            if let image = (try? DiscFiles.companions(of: url))?.first, isSaturnDisc(image) { return .saturn }
            if isPCFXCloneCD(url) { return .pcfx }
            if let text = try? String(contentsOf: url, encoding: .ascii),
               text.range(of: #"(?i)\[TRACK 1\]\s*MODE=0"#, options: .regularExpression) != nil { return .pcEngine }
            return nil
        case "pbp": return .ps1
        case "cso": return sniffDisc(url) ?? GameIdentifier.playStationSystem(in: url) ?? .psp
        case "gcm", "gcz": return .gamecube
        case "wbfs", "wad": return .wii
        case "rvz", "wia": return sniffWIA(url) ?? .wii
        case "nsp", "nro", "xci": return .nintendoSwitch
        case "wud", "wux", "wua", "rpx", "tmd": return .wiiu
        case "3ds", "cci", "cia", "cxi", "3dsx": return .n3ds
        case "iso", "ciso": return sniffDisc(url) ?? .ps2
        case "cdi", "gdi": return .dreamcast
        case "elf":
            // ELF32, little endian, EM_SH (42). PS2 executables have EM_MIPS.
            if let header = read(url, at: 0, count: 20), header.count == 20,
               header.starts(with: [127, 69, 76, 70, 1, 1]), header[18] == 42, header[19] == 0 { return .dreamcast }
            return .ps2
        case "pkg": return VitaContent.inPackage(url) == nil ? nil : .vita
        case "bin":
            if url.lastPathComponent.lowercased() == "eboot.bin" {
                return VitaContent.inFolder(url.deletingLastPathComponent()) == nil ? nil : .vita
            }
            if let console = read(url, at: 0, count: 48).flatMap(segaDiscSystem) { return console }
            // A lone .bin is a cartridge dump when small and a disc track when large.
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return size <= 8 * 1024 * 1024 ? .genesis : .ps1
        default: return nil
        }
    }

    /// Recognizes installed Vita titles and both Wii U directory layouts before collecting individual files.
    static func launchFile(inGameFolder folder: URL) -> URL? {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        if items.contains(where: { $0.lastPathComponent == "eboot.bin" }), VitaContent.inFolder(folder) != nil {
            return folder.appendingPathComponent("eboot.bin")
        }
        if let tmd = items.first(where: { $0.lastPathComponent.lowercased() == "title.tmd" }) { return tmd }
        guard let code = items.first(where: { $0.lastPathComponent.lowercased() == "code" }),
              items.contains(where: { ["content", "meta"].contains($0.lastPathComponent.lowercased()) }) else { return nil }
        let programs = (try? fm.contentsOfDirectory(at: code, includingPropertiesForKeys: nil)) ?? []
        return programs.first { $0.pathExtension.lowercased() == "rpx" }
    }

    /// A game folder's name as a title. Names in capitals ("SOME GAME 3D") become "Some Game 3D".
    static func cleanTitle(fromFolder folder: URL) -> String {
        let name = cleanTitle(from: folder.appendingPathExtension("x"))
        guard name == name.uppercased() else { return name }
        return name.split(separator: " ").map { word -> String in
            guard let first = word.first, first.isLetter, word.count > 3 || word.allSatisfy(\.isLetter) else { return String(word) }
            return first.uppercased() + word.dropFirst().lowercased()
        }.joined(separator: " ")
    }

    /// Turns "Some_Game (USA) [!].iso" into "Some Game".
    static func cleanTitle(from url: URL) -> String {
        var name = url.deletingPathExtension().lastPathComponent
        // NKit images keep their format in a second extension ("Mario Kart Wii.nkit.iso").
        if name.lowercased().hasSuffix(".nkit") { name = String(name.dropLast(5)) }
        name = name.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: "_", with: " ")
        name = name.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? url.deletingPathExtension().lastPathComponent : name
    }

    // MARK: Header sniffing

    /// Markdown documents commonly accompany games in archives. A binary reset vector also
    /// identifies headerless Mega Drive homebrew, so the SEGA header need not be present.
    private static func isMegaDriveImage(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return true }
        defer { try? file.close() }
        guard let prefix = try? file.read(upToCount: 512), !prefix.isEmpty else { return false }
        if prefix.dropFirst(0x100).starts(with: "SEGA".utf8) { return true }
        if prefix.starts(with: [0xff, 0xfe]) || prefix.starts(with: [0xfe, 0xff]) { return false }
        return prefix.contains { byte in
            byte == 0x7f || (byte < 0x20 && byte != 0x09 && byte != 0x0a && byte != 0x0d)
        }
    }

    private static func read(_ url: URL, at offset: UInt64, count: Int) -> [UInt8]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.read(upToCount: count), data.count == count else { return nil }
        return [UInt8](data)
    }

    /// A Saturn disc's first data sector opens with "SEGA SEGASATURN ": at the start of a 2048-byte-sector image, or after
    /// the 16-byte header of a raw 2352-byte sector.
    static func isSaturnDisc(_ url: URL) -> Bool {
        guard let header = read(url, at: 0, count: 32) else { return false }
        let magic = "SEGA SEGASATURN ".utf8
        return header.starts(with: magic) || header.dropFirst(16).starts(with: magic)
    }

    /// Sega's two CD consoles open their first data sector with a boot header: "SEGADISCSYSTEM" (or "SEGABOOTDISC") on
    /// the Sega CD, "SEGA SEGASATURN " on the Saturn. It sits at the start of a 2048-byte sector, or after the 16-byte
    /// sync and header of a raw 2352-byte one.
    static func segaDiscSystem(_ header: [UInt8]) -> GameSystem? {
        for start in [0, 16] where header.count >= start + 16 {
            let text = header[start..<(start + 16)]
            if text.starts(with: "SEGA SEGASATURN ".utf8) { return .saturn }
            if text.starts(with: "SEGADISCSYSTEM".utf8) || text.starts(with: "SEGABOOTDISC".utf8) { return .segaCD }
        }
        return nil
    }

    /// A Neo Geo CD keeps its boot list, IPL.TXT, in the root directory of the ISO 9660 data track that opens the disc
    /// (as rcheevos finds it to identify these discs). `sectorBytes` is 2048 for a cooked track and 2352 for a raw one,
    /// whose sectors open with 16 bytes of sync and header.
    private static func hasNeoGeoBootFile(_ track: URL, sectorBytes: Int) -> Bool {
        let skip = sectorBytes == 2352 ? 16 : 0
        func sector(_ index: Int) -> [UInt8]? { read(track, at: UInt64(index * sectorBytes + skip), count: 2048) }
        func word(_ bytes: [UInt8], _ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) } }
        guard let volume = sector(16), volume[0] == 1, Array(volume[1..<6]) == Array("CD001".utf8) else { return false }
        let root = word(volume, 158), size = word(volume, 166)
        for index in 0..<min(max(size / 2048, 1), 8) {
            guard let records = sector(root + index) else { return false }
            var offset = 0
            while offset + 33 < 2048 {
                let length = Int(records[offset])
                guard length >= 33, offset + length <= 2048 else { break }
                let nameLength = Int(records[offset + 32])
                if offset + 33 + nameLength <= 2048 {
                    let name = String(decoding: records[(offset + 33)..<(offset + 33 + nameLength)], as: UTF8.self).uppercased()
                    if name == "IPL.TXT" || name.hasPrefix("IPL.TXT;") { return true }
                }
                offset += length
            }
        }
        return false
    }

    /// A PC Engine CD opens with an audio track (the warning that plays in a CD player) and keeps its program on a Mode 1
    /// data track after it. Sega's CD consoles and the PlayStation open with their data track.
    /// A PC-FX disc's first data sector opens with "PC-FX:Hu_CD-ROM" (mednafen's pcfx.cpp looks for the same mark).
    private static let pcfxMark = Array("PC-FX:Hu_CD-ROM".utf8)

    /// Reads the first sector of a cue sheet's first Mode 1 track (FILE, TRACK and INDEX 01 lines) and looks for the PC-FX
    /// mark. The track's offset in its file is its INDEX 01 time, in sectors of the track's own size.
    private static func isPCFXCue(_ url: URL) -> Bool {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 1 << 20,
              let text = try? String(contentsOf: url, encoding: .isoLatin1) else { return false }
        var file: String?, sectorBytes: Int?
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let words = trimmed.split(separator: " ", omittingEmptySubsequences: true)
            guard let keyword = words.first?.uppercased() else { continue }
            if keyword == "FILE" {
                // FILE "name with spaces.bin" BINARY
                if let quote = trimmed.firstIndex(of: "\""), let close = trimmed[trimmed.index(after: quote)...].firstIndex(of: "\"") {
                    file = String(trimmed[trimmed.index(after: quote)..<close])
                } else if words.count >= 2 { file = String(words[1]) }
                sectorBytes = nil
            } else if keyword == "TRACK", words.count >= 3 {
                let type = words[2].uppercased()
                sectorBytes = type.hasPrefix("MODE1") ? (type.hasSuffix("2048") ? 2048 : 2352) : nil
            } else if keyword == "INDEX", words.count >= 3, words[1] == "01", let bytes = sectorBytes, let name = file {
                let parts = words[2].split(separator: ":").compactMap { Int($0) }
                guard parts.count == 3, !name.contains("/"), !name.contains("\\") else { return false }
                let sector = (parts[0] * 60 + parts[1]) * 75 + parts[2]
                let track = url.deletingLastPathComponent().appendingPathComponent(name)
                let skip = bytes == 2352 ? 16 : 0
                return read(track, at: UInt64(sector * bytes + skip), count: pcfxMark.count) == pcfxMark
            }
        }
        return false
    }

    /// The same for a CloneCD sheet: its first Mode 1 track's INDEX 1 is a sector number in the raw (2352-byte) .img.
    private static func isPCFXCloneCD(_ url: URL) -> Bool {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 1 << 20,
              let text = try? String(contentsOf: url, encoding: .isoLatin1),
              let image = (try? DiscFiles.companions(of: url))?.first else { return false }
        var inDataTrack = false
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces).uppercased()
            if trimmed.hasPrefix("[") { inDataTrack = false; continue }
            if trimmed == "MODE=1" { inDataTrack = true; continue }
            if inDataTrack, trimmed.hasPrefix("INDEX 1="), let sector = Int(trimmed.dropFirst(8).trimmingCharacters(in: .whitespaces)) {
                return read(image, at: UInt64(sector * 2352 + 16), count: pcfxMark.count) == pcfxMark
            }
        }
        return false
    }

    /// Every track audio, and more than one: a Jaguar CD (a music CD has nothing else either, but isn't a game).
    private static func isJaguarCD(_ types: [String]) -> Bool {
        types.count > 1 && types.allSatisfy { $0 == "AUDIO" }
    }

    private static func startsWithAudioThenData(_ types: [String]) -> Bool {
        types.first == "AUDIO" && types.dropFirst().contains { $0.hasPrefix("MODE1") }
    }

    /// The track types of a cue sheet, in order ("MODE1/2352", "AUDIO", ...).
    private static func cueTrackTypes(_ url: URL) -> [String] {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 1 << 20,
              let text = try? String(contentsOf: url, encoding: .isoLatin1) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            return words.count >= 3 && words[0].uppercased() == "TRACK" ? words[2].uppercased() : nil
        }
    }

    /// The sectors of a CHD are compressed, but its track list is plain text in the metadata chain ("TRACK:1 TYPE:MODE1_RAW
    /// ..."), one record per track. Every Saturn and Sega CD disc starts with a Mode 1 data track; PlayStation discs
    /// start with a Mode 2 one. Returns the types in track order ("MODE1_RAW", "AUDIO", ...).
    private static func chdTrackTypes(_ url: URL) -> [String] {
        guard let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 56), header.count == 56,
              header.starts(with: "MComprHD".utf8) else { return [] }
        let version = header[12..<16].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard (3...5).contains(version) else { return [] }
        let field = version == 5 ? 48 : 36
        var offset = header[field..<(field + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        var visited = Set<UInt64>()
        var tracks: [Int: String] = [:]
        while offset != 0, visited.count < 128, visited.insert(offset).inserted {
            guard (try? file.seek(toOffset: offset)) != nil,
                  let record = try? file.read(upToCount: 16), record.count == 16 else { break }
            if record.starts(with: "CHT2".utf8) || record.starts(with: "CHTR".utf8) {
                let length = record[5..<8].reduce(0) { ($0 << 8) | Int($1) }
                guard let data = try? file.read(upToCount: min(length, 256)) else { break }
                let text = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
                var number: Int?, type: String?
                for word in text.split(separator: " ") {
                    if word.hasPrefix("TRACK:") { number = Int(word.dropFirst(6)) }
                    if word.hasPrefix("TYPE:") { type = String(word.dropFirst(5)) }
                }
                if let number, let type { tracks[number] = type }
            }
            offset = record[8..<16].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        }
        // Track 1 must be there, or the list says nothing.
        guard tracks[1] != nil else { return [] }
        return tracks.keys.sorted().compactMap { tracks[$0] }
    }

    /// libchdr identifies Dreamcast discs by a GD-ROM track record in the metadata chain.
    private static func isGDROM(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 56), header.count == 56,
              header.starts(with: "MComprHD".utf8) else { return false }
        let version = header[12..<16].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard (3...5).contains(version) else { return false }
        let field = version == 5 ? 48 : 36
        var offset = header[field..<(field + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        var visited = Set<UInt64>()
        while offset != 0, visited.count < 128, visited.insert(offset).inserted {
            guard (try? file.seek(toOffset: offset)) != nil,
                  let record = try? file.read(upToCount: 16), record.count == 16 else { break }
            if record.starts(with: "CHGD".utf8) || record.starts(with: "CHGT".utf8) { return true }
            offset = record[8..<16].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        }
        return false
    }

    /// .iso is shared by five systems. GameCube and Wii discs carry magic words; PSP and PS2 name themselves in the ISO 9660 volume descriptor.
    private static func sniffDisc(_ url: URL) -> GameSystem? {
        guard let image = DiscImageReader(url: url) else { return nil }
        if let head = image.read(at: 0, count: 0x20) {
            if Array(head[0x1C..<0x20]) == [0xC2, 0x33, 0x9F, 0x3D] { return .gamecube }
            if Array(head[0x18..<0x1C]) == [0x5D, 0x1C, 0x9E, 0xA3] { return .wii }
        }
        if let descriptor = image.read(at: 0x8008, count: 32) {
            let systemID = String(decoding: descriptor, as: UTF8.self)
            if systemID.contains("PSP GAME") { return .psp }
            if systemID.contains("PLAYSTATION") { return .ps2 }
        }
        // The Saturn's and the Sega CD's boot headers open sector zero.
        if let head = image.read(at: 0, count: 32) { return segaDiscSystem([UInt8](head)) }
        return nil
    }

    /// RVZ and WIA store the disc type as a big-endian word at 0x48: 1 is GameCube, 2 is Wii.
    private static func sniffWIA(_ url: URL) -> GameSystem? {
        guard let word = read(url, at: 0x48, count: 4) else { return nil }
        switch word {
        case [0, 0, 0, 1]: return .gamecube
        case [0, 0, 0, 2]: return .wii
        default: return nil
        }
    }
}
