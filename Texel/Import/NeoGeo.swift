import Foundation
import ZIPFoundation

/// Neo Geo cartridges (AES and MVS) and Neo Geo CD discs, both run by Geolith.
///
/// Geolith opens cartridges only in TerraOnion's .neo format: one file with a 4 KB header and the P, S, M, V and C ROM
/// regions decrypted and laid end to end. A MAME Neo Geo set (mslug.zip) the player files under Neo Geo is turned into a
/// .neo with lithogen (Tools/lithogen, BSD-3, by Geolith's author) when the game first starts, and the result is kept in
/// Caches, so the player's zip stays as it is and still runs as an Arcade game if they move it back.
///
/// BIOS files are the player's own MAME BIOS zips, in System (Geolith's libretro.c): aes.zip (home console) or
/// neogeo.zip (arcade MVS, also Universe BIOS), neocdz.zip for the Neo Geo CD (plus neocd.zip for the front and top
/// loaders), irrmaze.zip for The Irritating Maze. A neogeo.zip added for Arcade games (System/mame/bios) is used too.
enum NeoGeo {
    static let cartridgeBIOS = ["aes.zip", "neogeo.zip", "irrmaze.zip"]
    static let cdBIOS = ["neocdz.zip", "neocd.zip"]

    static var systemFolder: URL { URL.applicationSupportDirectory.appending(path: "System", directoryHint: .isDirectory) }

    static func hasBIOS(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: systemFolder.appending(path: name).path)
    }

    /// The BIOS zip a game needs that isn't there, or nil. Cartridges take aes.zip or neogeo.zip, CDs neocdz.zip.
    static func missingBIOS(cd: Bool) -> String? {
        linkSharedBIOS()
        if cd { return hasBIOS("neocdz.zip") ? nil : "neocdz.zip" }
        return hasBIOS("aes.zip") || hasBIOS("neogeo.zip") ? nil : "neogeo.zip"
    }

    /// Arcade games keep neogeo.zip in System/mame/bios. Geolith reads System/neogeo.zip, so a link there lets both use
    /// one copy. A neogeo.zip the player added for the Neo Geo itself is left alone.
    static func linkSharedBIOS() {
        let fm = FileManager.default
        let own = systemFolder.appending(path: "neogeo.zip")
        let shared = ArcadeSets.biosFolder.appending(path: "neogeo.zip")
        if let target = try? fm.destinationOfSymbolicLink(atPath: own.path) {
            // A link left behind after the arcade copy went away.
            if !fm.fileExists(atPath: target) { try? fm.removeItem(at: own) } else { return }
        }
        guard !fm.fileExists(atPath: own.path), fm.fileExists(atPath: shared.path) else { return }
        try? fm.createDirectory(at: systemFolder, withIntermediateDirectories: true)
        try? fm.createSymbolicLink(at: own, withDestinationURL: shared)
    }

    /// Core option values for the game about to start: the home console when its BIOS is there (no coins), otherwise the
    /// arcade MVS; a 4:3 picture, as a TV showed it and as the Arcade system shows Neo Geo games.
    static func coreOptions(for file: URL) -> [String: String] {
        linkSharedBIOS()
        var options = ["geolith_aspect": "4:3"]
        if !isDisc(file) {
            options["geolith_system_type"] = hasBIOS("aes.zip") ? "aes" : "mvs"
        } else {
            // The CDZ needs only neocdz.zip; the front loader also needs neocd.zip.
            options["geolith_cd_system_type"] = "cdz"
        }
        return options
    }

    /// Whether the game runs on the arcade BIOS, where the Select button inserts a coin.
    static var runsAsArcade: Bool { !hasBIOS("aes.zip") }

    static func isDisc(_ file: URL) -> Bool { ["cue", "chd", "m3u"].contains(file.pathExtension.lowercased()) }

    // MARK: Titles

    /// The MAME set a zip is, when lithogen can convert it ("mslug.zip" is mslug).
    static func setName(of url: URL) -> String? {
        guard url.pathExtension.lowercased() == "zip" else { return nil }
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        return lithogen_find_game(name) >= 0 ? name : nil
    }

    /// MAME's title for a set lithogen knows ("Metal Slug - Super Vehicle-001"), which is also how the cover art
    /// database names Neo Geo pictures.
    static func mameTitle(ofSet name: String) -> String? {
        let index = lithogen_find_game(name.lowercased())
        guard index >= 0 else { return nil }
        var desc = lithogen_game_desc()
        guard lithogen_game_desc_get(Int(index), &desc) != 0, let title = desc.mame_title else { return nil }
        return String(cString: title)
    }

    /// The title a .neo file or a MAME zip gives itself: MAME's title for a known set name, otherwise the name in the
    /// .neo header (bytes 44 to 76).
    static func title(of url: URL) -> String? {
        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
        if let title = mameTitle(ofSet: stem) ?? ArcadeSets.set(named: stem)?.title { return title }
        guard url.pathExtension.lowercased() == "neo", let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 77), header.count == 77, header.starts(with: [0x4E, 0x45, 0x4F, 0x01]) else { return nil }
        let name = String(decoding: header[44..<77].prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// A .neo file opens with "NEO" and format version 1.
    static func isNeoFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data([0x4E, 0x45, 0x4F, 0x01])
    }

    // MARK: MAME sets to .neo

    struct ConversionError: LocalizedError {
        let errorDescription: String?
    }

    /// A MAME zip has to be converted before Geolith can open it.
    static func needsConversion(_ file: URL) -> Bool { file.pathExtension.lowercased() == "zip" }

    /// lithogen's decryption code keeps state between calls, so conversions run one at a time.
    private static let conversionLock = NSLock()

    /// The .neo made from a MAME Neo Geo set, converting it the first time (a few seconds for the largest games). Kept in
    /// Caches/NeoGeo/<game>, named after the set so Geolith names the game's saves the same way every time. Call it off
    /// the main thread.
    static func convertedFile(for zip: URL, gameID: UUID) throws -> URL {
        guard let set = setName(of: zip) else {
            throw ConversionError(errorDescription: String(
                format: "%@ isn't a Neo Geo set Kestrel Lab can convert. Neo Geo games are .neo files, or MAME Neo Geo sets named the way MAME names them (mslug.zip).".localized,
                zip.lastPathComponent))
        }
        let fm = FileManager.default
        let folder = URL.cachesDirectory.appending(path: "NeoGeo/" + gameID.uuidString, directoryHint: .isDirectory)
        let output = folder.appending(path: set + ".neo")
        let zipDate = (try? zip.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        if let made = (try? output.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
           made >= zipDate, isNeoFile(output) { return output }

        // A clone needs its parent's ROMs, and some sets read from the BIOS zip: the library's other sets are linked in
        // System/mame/roms (ArcadeSets), BIOS sets sit in System/mame/bios or System.
        ArcadeSets.linkLibrary(gamesFolder: zip.deletingLastPathComponent().deletingLastPathComponent())
        linkSharedBIOS()
        var aux: [String] = []
        var desc = lithogen_game_desc()
        let index = lithogen_find_game(set)
        if index >= 0, lithogen_game_desc_get(Int(index), &desc) != 0, let parent = desc.parent.map({ String(cString: $0) }) {
            for folderURL in [zip.deletingLastPathComponent(), ArcadeSets.romsFolder] {
                let candidate = folderURL.appending(path: parent + ".zip")
                if fm.fileExists(atPath: candidate.path) { aux.append(candidate.path); break }
            }
        }
        for candidate in [systemFolder.appending(path: "neogeo.zip"), ArcadeSets.biosFolder.appending(path: "neogeo.zip")]
        where fm.fileExists(atPath: candidate.path) {
            aux.append(candidate.path)
            break
        }

        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let staged = folder.appending(path: "." + UUID().uuidString + ".neo")
        defer { try? fm.removeItem(at: staged) }

        conversionLock.lock()
        defer { conversionLock.unlock() }
        var report = lithogen_report()
        let auxCopies = aux.map { strdup($0) }
        defer { auxCopies.forEach { free($0) } }
        let auxPointers: [UnsafePointer<CChar>?] = auxCopies.map { $0.map { UnsafePointer($0) } }
        let status = auxPointers.withUnsafeBufferPointer { list in
            var options = lithogen_options()
            lithogen_options_init(&options)
            // Parents and BIOS are passed above; nothing beside the library file is looked for.
            options.no_auto_parent = 1
            options.aux_zips = list.count > 0 ? list.baseAddress : nil
            options.num_aux_zips = list.count
            return lithogen_convert(zip.path, staged.path, &options, &report)
        }
        guard status.rawValue == LITHOGEN_OK.rawValue else {
            let detail = withUnsafeBytes(of: report.errstr) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            let reason = detail.isEmpty ? String(cString: lithogen_status_str(status)) : detail
            throw ConversionError(errorDescription: String(
                format: "%@ couldn't be turned into a Neo Geo cartridge: %@. A clone set also needs its parent set (add it like a game), and sets from a much older MAME may not match.".localized,
                zip.lastPathComponent, reason))
        }
        try? fm.removeItem(at: output)
        try fm.moveItem(at: staged, to: output)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var file = output
        try? file.setResourceValues(values)
        return output
    }

    // MARK: Why a game didn't start

    static func loadProblem(for file: URL) -> String {
        let cd = isDisc(file)
        if let missing = missingBIOS(cd: cd) {
            return cd
                ? String(format: "Neo Geo CD games need the BIOS from your own console: %@ (MAME's set). Add it in Settings › System files.".localized, missing)
                : "Neo Geo games need a BIOS from your own console: aes.zip (home console) or neogeo.zip (arcade), MAME's sets. Add one in Settings › System files.".localized
        }
        if !cd, hasBIOS("aes.zip") {
            return "Geolith couldn't start this game. Some games (and many bootlegs) run only on the arcade BIOS: remove aes.zip in Settings › System files to use neogeo.zip, or check the game file.".localized
        }
        return "Geolith couldn't start this game. Check that the BIOS zips are MAME's current sets and the game file is complete.".localized
    }

    // MARK: BIOS files in Settings

    /// Which Neo Geo BIOS zip a file is, by its name or else by what it holds. Nil when it is none of them.
    static func biosName(of url: URL, cd: Bool) -> String? {
        let names = cd ? cdBIOS : cartridgeBIOS
        let lower = url.lastPathComponent.lowercased()
        guard url.pathExtension.lowercased() == "zip", let archive = try? Archive(url: url, accessMode: .read) else { return nil }
        let entries = Set(archive.compactMap { entry -> String? in
            entry.type == .file ? (entry.path as NSString).lastPathComponent.lowercased() : nil
        })
        // The ROM inside each zip that Geolith reads first (geo.c).
        let marks: [String: [String]] = [
            "aes.zip": ["neo-po.bin", "neo-epo.bin"], "neogeo.zip": ["sfix.sfix", "000-lo.lo"], "irrmaze.zip": ["236-bios.sp1"],
            "neocdz.zip": ["neocd.bin"], "neocd.zip": ["front-sp1.bin", "top-sp1.bin"],
        ]
        if names.contains(lower), marks[lower]?.contains(where: entries.contains) == true { return lower }
        return names.first { name in marks[name]?.contains(where: entries.contains) == true }
    }

    static func installedBIOS(cd: Bool) -> [String] {
        if !cd { linkSharedBIOS() }
        let fm = FileManager.default
        return (cd ? cdBIOS : cartridgeBIOS).filter { name in
            let url = systemFolder.appending(path: name)
            // A link to the Arcade system's copy counts once it is made; a broken one doesn't.
            return fm.fileExists(atPath: url.path)
        }
    }

    static func installBIOS(_ url: URL, cd: Bool) throws {
        guard let name = biosName(of: url, cd: cd) else {
            let expected = cd ? "neocdz.zip (Neo Geo CDZ) or neocd.zip (front or top loader)" : "aes.zip (home console), neogeo.zip (arcade) or irrmaze.zip"
            throw ConversionError(errorDescription: String(format: "%@ isn't a Neo Geo BIOS Kestrel Lab knows. Use MAME's BIOS sets, zipped: %@.".localized,
                                                           url.lastPathComponent, expected))
        }
        let fm = FileManager.default
        try fm.createDirectory(at: systemFolder, withIntermediateDirectories: true)
        let destination = systemFolder.appending(path: name)
        var staged = systemFolder.appending(path: ".\(UUID().uuidString)")
        try fm.copyItem(at: url, to: staged)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? staged.setResourceValues(values)
        // A link to the arcade copy is replaced by the player's own file.
        if (try? fm.destinationOfSymbolicLink(atPath: destination.path)) != nil { try? fm.removeItem(at: destination) }
        if fm.fileExists(atPath: destination.path) { _ = try fm.replaceItemAt(destination, withItemAt: staged) }
        else { try fm.moveItem(at: staged, to: destination) }
    }

    static func removeBIOS(cd: Bool) {
        for name in cd ? cdBIOS : cartridgeBIOS { try? FileManager.default.removeItem(at: systemFolder.appending(path: name)) }
    }
}
