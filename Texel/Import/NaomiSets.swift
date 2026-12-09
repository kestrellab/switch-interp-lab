import Foundation

/// Sega's NAOMI (and NAOMI 2) and Sammy's Atomiswave arcade boards, run by Flycast from MAME-style ROM sets.
///
/// The sets are MAME's (driver naomi or dc_atomiswave in MAME's list of every set, `ArcadeSets.knownSet`); the arcade
/// core doesn't include those drivers, so the importer files them here instead of saying the game can't run. Flycast
/// finds a clone's parent set beside the game's ZIP, its BIOS (naomi.zip, awbios.zip...) in System/dc, and a GD-ROM
/// game's disc as `<set>/<disc>.chd` beside the ZIP (MAME's layout). Each library game has a folder of its own, so a
/// game starts from a folder of links that puts all of them where Flycast looks (`stage`).
enum NaomiSets {
    static let drivers: Set<String> = ["naomi", "dc_atomiswave"]

    /// The boards' BIOS sets, by MAME's names (Flycast's naomi_roms.cpp). The player's own; none is shipped.
    static let biosNames: [String] = ["naomi", "naomi2", "naomigd", "hod2bios", "f355dlx", "f355bios", "airlbios", "awbios"]

    /// Light-gun games: the finger on the picture aims and fires.
    private static let gunGames: Set<String> = [
        "hotd2", "hotd2e", "hotd2o", "hotd2p", "confmiss", "deathcox", "deathcoxo", "mok", "ninjaslt", "ninjaslta", "ninjasltj",
        "ninjasltu", "lupinsho", "gunsur2", "gunsur2e", "gunsur2j",
        "xtrmhunt", "xtrmhnt2", "rangrmsn", "sprtshot", "claychal",
    ]

    static var support: URL { URL.applicationSupportDirectory }
    /// Where Flycast looks for the boards' BIOS sets (its system folder's dc folder).
    static var biosFolder: URL { support.appending(path: "System/dc", directoryHint: .isDirectory) }
    /// The player's GD-ROM disc images, by MAME's names (gdl-0001.chd).
    static var disksFolder: URL { support.appending(path: "NAOMI/disks", directoryHint: .isDirectory) }
    /// The folder of links a game starts from.
    static var stagingFolder: URL { support.appending(path: "NAOMI/roms", directoryHint: .isDirectory) }

    private static func setName(_ url: URL) -> String? {
        guard ArcadeSets.extensions.contains(url.pathExtension.lowercased()) else { return nil }
        return url.deletingPathExtension().lastPathComponent.lowercased()
    }

    /// The board a ZIP or 7z is a game for, by its MAME set name. Nil for anything else, BIOS sets included.
    static func system(for url: URL) -> GameSystem? {
        guard let name = setName(url), !biosNames.contains(name), let set = ArcadeSets.knownSet(named: name),
              drivers.contains(set.driver), ArcadeSets.otherSet(for: url) != nil else { return nil }
        return set.driver == "dc_atomiswave" ? .atomiswave : .naomi
    }

    static func isGame(_ url: URL) -> Bool { system(for: url) != nil }

    /// MAME's title for a NAOMI or Atomiswave set.
    static func title(of url: URL) -> String? {
        guard let name = setName(url), let set = ArcadeSets.knownSet(named: name), drivers.contains(set.driver) else { return nil }
        return set.title
    }

    static func isBIOS(_ url: URL) -> Bool {
        guard let name = setName(url) else { return false }
        return biosNames.contains(name)
    }

    /// A GD-ROM disc image named as MAME names them (gdl-0001.chd, gds-0007.chd).
    static func isDisk(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "chd" else { return false }
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        return name.range(of: #"^gd[lst]-\d{4}[a-z]?$"#, options: .regularExpression) != nil
    }

    static func usesLightgun(_ url: URL) -> Bool {
        guard let name = setName(url) else { return false }
        return gunGames.contains(name)
    }

    static var installedBIOS: [String] {
        biosNames.flatMap { name in ArcadeSets.extensions.map { name + "." + $0 } }
            .filter { FileManager.default.fileExists(atPath: biosFolder.appending(path: $0).path) }.sorted()
    }

    static var installedDisks: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: disksFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .filter { $0.pathExtension.lowercased() == "chd" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Keeps a BIOS set or disc image. Hard-linked when it can be (a disc image is up to a gigabyte), else copied.
    static func install(_ url: URL) throws {
        let fm = FileManager.default
        let folder = isDisk(url) ? disksFolder : biosFolder
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = isDisk(url) ? url.lastPathComponent.lowercased() : setName(url).map { $0 + "." + url.pathExtension.lowercased() } ?? url.lastPathComponent
        let destination = folder.appending(path: name)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        do { try fm.linkItem(at: url, to: destination) } catch { try fm.copyItem(at: url, to: destination) }
    }

    static func removeAll() {
        let fm = FileManager.default
        for name in installedBIOS { try? fm.removeItem(at: biosFolder.appending(path: name)) }
        for disk in installedDisks { try? fm.removeItem(at: disk) }
    }

    /// Takes a BIOS set or disc image the player added with their games, and says where it went. Nil for anything else.
    static func importSupportFile(_ url: URL) -> String? {
        guard isBIOS(url) || isDisk(url) else { return nil }
        do {
            try install(url)
            return String(format: "%@ was added to System files for NAOMI and Atomiswave games.".localized, url.lastPathComponent)
        } catch {
            return String(format: "%@ couldn't be added to System files: %@".localized, url.lastPathComponent, error.localizedDescription)
        }
    }

    /// The file Flycast opens for a game: a link to it in a folder that also links every other NAOMI and Atomiswave set in
    /// the library (a clone's parent) and, in `<set>/`, the player's disc images, for GD-ROM games.
    static func stage(_ file: URL, gamesFolder: URL) -> URL {
        let fm = FileManager.default
        guard let name = setName(file) else { return file }
        let folder = stagingFolder
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var wanted: [String: URL] = [:]
        for game in (try? fm.contentsOfDirectory(at: gamesFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] {
            for item in (try? fm.contentsOfDirectory(at: game, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] {
                guard let set = setName(item), let known = ArcadeSets.knownSet(named: set), drivers.contains(known.driver) else { continue }
                wanted[set + "." + item.pathExtension.lowercased()] = item
            }
        }
        wanted[name + "." + file.pathExtension.lowercased()] = file
        for item in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let link = folder.appending(path: item)
            if let target = try? fm.destinationOfSymbolicLink(atPath: link.path) {
                if wanted[item]?.path == target { wanted[item] = nil } else { try? fm.removeItem(at: link) }
            } else if ArcadeSets.extensions.contains((item as NSString).pathExtension.lowercased()) {
                try? fm.removeItem(at: link)
            }
        }
        for (item, target) in wanted {
            try? fm.createSymbolicLink(at: folder.appending(path: item), withDestinationURL: target)
        }
        // GD-ROM games: every disc image the player added, in the set's own folder, where Flycast looks by the disc's name.
        let disks = installedDisks + (((try? fm.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "chd" })
        if !disks.isEmpty {
            let discFolder = folder.appending(path: name, directoryHint: .isDirectory)
            try? fm.createDirectory(at: discFolder, withIntermediateDirectories: true)
            for disk in disks {
                let link = discFolder.appending(path: disk.lastPathComponent.lowercased())
                try? fm.removeItem(at: link)
                try? fm.createSymbolicLink(at: link, withDestinationURL: disk)
            }
        }
        return folder.appending(path: name + "." + file.pathExtension.lowercased())
    }
}
