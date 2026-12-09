import Foundation

extension ArcadeSet {
    /// Played with a light gun (MAME's control type "lightgun"): American Laser Games, Laser Ghost, Desert Gun...
    var usesLightgun: Bool { i?.split(separator: " ").contains("lightgun") == true }
    /// Discs MAME 0.289 has no dump of (every American Laser Games laserdisc): no verified file exists, so the game
    /// can't normally run. MAME still opens a disc image of that name as it is.
    var undumpedDisks: [String] { u.map { $0.split(separator: " ").map(String.init) } ?? [] }
    /// Discs whose only dump MAME marks as bad.
    var imperfectDisks: [String] { q.map { $0.split(separator: " ").map(String.init) } ?? [] }
}

/// Disc images (CHD files) that some arcade sets need besides their ROM zip: CPS3 CDs (Street Fighter III), American
/// Laser Games and Gottlieb laserdiscs. The player adds their own; Kestrel Lab never provides them.
///
/// MAME opens a set's disc by the name in its game list (`h`), looking in a folder named after the set (then after its
/// parent) inside each ROM folder: the game's own library folder, System/mame/bios and System/mame/roms
/// (libretro MAME's retro_init.cpp). Discs are kept in System/mame/roms/<set>/<disc>.chd, where `linkLibrary` leaves
/// real folders alone. A disc that several unrelated sets name is linked into each of their folders (hard links, no
/// extra space).
extension ArcadeSets {
    /// CHD files open with this tag.
    private static let chdMagic = Array("MComprHD".utf8)

    /// The folder MAME looks in for a set's discs.
    static func diskFolder(for set: String) -> URL { romsFolder.appendingPathComponent(set.lowercased(), isDirectory: true) }

    /// A set and its parents, nearest first.
    private static func lineage(of name: String) -> [String] {
        var chain: [String] = []
        var next: String? = name.lowercased()
        while let current = next, !chain.contains(current), chain.count < 8 {
            chain.append(current)
            next = set(named: current)?.parent
        }
        return chain
    }

    /// The sets whose folders should hold this disc: for every game that names it, the oldest ancestor that names it
    /// too (a clone finds its parent's disc by itself).
    static func diskOwners(of disk: String) -> [String] {
        let disk = disk.lowercased()
        var owners = Set<String>()
        for (name, set) in listedSets where set.isGame && set.disks.contains(where: { $0.lowercased() == disk }) {
            var owner = name
            for ancestor in lineage(of: name).dropFirst() {
                guard self.set(named: ancestor)?.disks.contains(where: { $0.lowercased() == disk }) == true else { break }
                owner = ancestor
            }
            owners.insert(owner)
        }
        return owners.sorted()
    }

    private static func isCHD(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "chd", let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: chdMagic.count) else { return false }
        return [UInt8](head) == chdMagic
    }

    /// Where an arcade disc goes: the disc's name as MAME knows it and the set folders to keep it in. A file named the
    /// way MAME names the disc (maddog.chd, cap-33s-2.chd) is recognised anywhere; a differently named one only inside
    /// a folder named after a set that needs exactly one disc ("maddog/Mad Dog McCree.chd"). Nil for other files.
    static func diskPlacement(of url: URL, forSet chosen: String? = nil) -> (disk: String, sets: [String])? {
        guard isCHD(url) else { return nil }
        let base = url.deletingPathExtension().lastPathComponent.lowercased()
        let named = chosen?.lowercased() ?? url.deletingLastPathComponent().lastPathComponent.lowercased()
        if let game = set(named: named), game.isGame, !game.disks.isEmpty {
            // In a set's folder (or added from its game page): its disc by name, else its only disc.
            let disks = game.disks.map { $0.lowercased() }
            let disk = disks.contains(base) ? base : (disks.count == 1 ? disks[0] : nil)
            if let disk {
                let owners = diskOwners(of: disk)
                let mine = lineage(of: named).last(where: { ancestor in
                    self.set(named: ancestor)?.disks.contains { $0.lowercased() == disk } == true
                }) ?? named
                return (disk, owners.contains(mine) ? [mine] + owners.filter { $0 != mine } : [mine])
            }
            if chosen != nil { return nil }
        }
        let owners = diskOwners(of: base)
        return owners.isEmpty ? nil : (base, owners)
    }

    /// An arcade game's disc image (by its name, or its folder's name).
    static func isArcadeDisk(_ url: URL) -> Bool { diskPlacement(of: url) != nil }

    /// Copies a disc image to where the core looks for it. Returns the title of the game it is for.
    @discardableResult
    static func installDisk(_ url: URL, forSet chosen: String? = nil) throws -> String {
        guard let placement = diskPlacement(of: url, forSet: chosen) else {
            let wanted = chosen.flatMap { set(named: $0) }?.disks.map { $0 + ".chd" }.joined(separator: ", ")
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: wanted.map {
                String(format: "%@ isn't the disc image this game needs (%@, a CHD file).".localized, url.lastPathComponent, $0)
            } ?? String(format: "%@ isn't a disc image an arcade game in this build needs.".localized, url.lastPathComponent)])
        }
        let fm = FileManager.default
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        try fm.createDirectory(at: romsFolder, withIntermediateDirectories: true)
        if let free = (try? romsFolder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage,
           size + 300 * 1024 * 1024 > free {
            let format = { ByteCountFormatter.string(fromByteCount: max($0, 0), countStyle: .file) }
            throw CocoaError(.fileWriteOutOfSpace, userInfo: [NSLocalizedDescriptionKey: String(
                format: "%@: not enough space. It needs about %@ and %@ is free.".localized, url.lastPathComponent, format(size), format(free))])
        }
        var first: URL?
        for owner in placement.sets {
            let folder = diskFolder(for: owner)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(placement.disk + ".chd")
            if fm.fileExists(atPath: destination.path) || (try? fm.destinationOfSymbolicLink(atPath: destination.path)) != nil {
                try fm.removeItem(at: destination)
            }
            if let first {
                // The same disc for another set: a hard link, so it takes no more space.
                if (try? fm.linkItem(at: first, to: destination)) == nil { try fm.copyItem(at: first, to: destination) }
            } else {
                // A file already inside the app (the Files app's BIOS folder, an Inbox copy) is linked rather than copied.
                if (try? fm.linkItem(at: url, to: destination)) == nil { try fm.copyItem(at: url, to: destination) }
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var file = destination
                try? file.setResourceValues(values)
                first = destination
            }
        }
        let owner = placement.sets[0]
        return set(named: owner)?.title ?? owner
    }

    /// For the importer: saves an arcade disc and says so (or why not). Nil when the file isn't one.
    static func importDiskIfArcade(_ url: URL) -> String? {
        guard isArcadeDisk(url) else { return nil }
        do {
            let title = try installDisk(url)
            return String(format: "%@: disc image saved for %@.".localized, url.lastPathComponent, title)
        } catch {
            return "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// The BIOS and device sets a game needs (its own, its parents') that aren't where the core looks: alg_bios for
    /// American Laser Games, neogeo, qsound_hle...
    static func missingSupportSets(for name: String, gameFolder: URL? = nil) -> [String] {
        guard let game = set(named: name) else { return [] }
        let fm = FileManager.default
        let roots = [gameFolder, biosFolder, romsFolder].compactMap { $0 }
        var needed: [String] = []
        for member in lineage(of: name) {
            if let bios = set(named: member)?.bios, !needed.contains(bios) { needed.append(bios) }
        }
        needed += game.devices.filter { !needed.contains($0) && set(named: $0)?.crcs.isEmpty == false }
        return needed.filter { support in
            !roots.contains { root in extensions.contains { fm.fileExists(atPath: root.appendingPathComponent(support + "." + $0).path) } }
        }
    }

    /// The discs a set needs that aren't where the core looks, by MAME's names (without .chd).
    static func missingDisks(for name: String, gameFolder: URL? = nil) -> [String] {
        guard let game = set(named: name) else { return [] }
        let fm = FileManager.default
        let roots = [gameFolder, biosFolder, romsFolder].compactMap { $0 }
        let chain = lineage(of: name)
        return game.disks.filter { disk in
            !roots.contains { root in
                chain.contains { fm.fileExists(atPath: root.appendingPathComponent($0).appendingPathComponent(disk + ".chd").path) }
            }
        }
    }

    /// Disc images added so far.
    static var installedDisks: [URL] {
        let fm = FileManager.default
        var files: [URL] = []
        for folder in (try? fm.contentsOfDirectory(at: romsFolder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? [] {
            let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where file.pathExtension.lowercased() == "chd" { files.append(file) }
        }
        // One entry per disc, however many set folders it is linked into.
        var seen = Set<String>()
        return files.sorted { $0.path < $1.path }.filter { seen.insert($0.lastPathComponent).inserted }
    }

    static func removeDisks() {
        let fm = FileManager.default
        for folder in (try? fm.contentsOfDirectory(at: romsFolder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? [] {
            // Only the set folders: the links to library games beside them stay.
            let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where file.pathExtension.lowercased() == "chd" { try? fm.removeItem(at: file) }
            if ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty { try? fm.removeItem(at: folder) }
        }
    }
}
