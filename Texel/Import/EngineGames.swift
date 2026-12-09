import Foundation

/// Games that run on a re-creation of their engine are folders of the game's own data files. This finds which engine a
/// folder is for and the file in it the engine opens, so the importer keeps the folder whole (`RomIdentifier.launchFile`).
///
/// - RPG Maker 2000/2003 (EasyRPG Player): RPG_RT.ldb.
/// - Cave Story (NXEngine): Doukutsu.exe with its data folder.
/// - Quake (TyrQuake): pak0.pak, on its own or in an id1 folder.
/// - Wolfenstein 3D and Spear of Destiny (ECWolf): VSWAP.WL6 and the other files with the game's extension.
/// - Doom (PrBoom): a game WAD (IWAD) with add-on WADs (PWADs) for it. A lone WAD is imported as a file of its own.
/// - ScummVM: the files its games are known by (`scummvmSignatures`), or a .scummvm file naming the game.
enum EngineGames {
    enum WADKind { case iwad, pwad }

    /// Doom's WADs open with "IWAD" (a whole game) or "PWAD" (an add-on). The Wii's WAD packages don't.
    static func wadKind(_ url: URL) -> WADKind? {
        guard let head = read(url, count: 4) else { return nil }
        if head == Array("IWAD".utf8) { return .iwad }
        if head == Array("PWAD".utf8) { return .pwad }
        return nil
    }

    /// The game WADs in the same folder as `file`, which PrBoom looks in for an add-on's game.
    static func iwads(beside file: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        return items.filter { isWADName($0.lastPathComponent) && wadKind($0) == .iwad }
    }

    /// Quake's packs open with "PACK". Other games' .pak files (Kyrandia's) don't.
    static func isQuakePak(_ url: URL) -> Bool { read(url, count: 4) == Array("PACK".utf8) }

    /// Wolfenstein 3D (wl6, shareware wl1), Spear of Destiny (sod, demo sdm) and Super 3-D Noah's Ark (n3d).
    static let wolfExtensions: Set<String> = ["wl6", "wl1", "sod", "sdm", "n3d"]

    /// Files a ScummVM game folder is known by: the SCUMM games' index files (000.LFL, MONKEY.000 with MONKEY.001,
    /// COMI.LA0, the Humongous .HE0), Sierra's RESOURCE.MAP and AGI's LOGDIR, and the main file of other engines'
    /// games (Beneath a Steel Sky, Broken Sword, Flight of the Amazon Queen, Simon the Sorcerer, Discworld,
    /// Gobliiins, Drascula, Lure of the Temptress, Touché). Only engines in the core's build (ScummVM's LITE list).
    static let scummvmSignatures: Set<String> = [
        "000.lfl", "00.lfl", "resource.map", "logdir", "sky.dsk", "swordres.rif", "queen.1", "queen.1c", "gamepc", "simon.gme",
        "dw.scn", "dw2.scn", "intro.stk", "packet.001", "disk1.vga", "touche.dat",
    ]
    static let scummvmSignatureExtensions: Set<String> = ["scummvm", "he0", "la0", "clu"]

    /// The engine a folder is a game for and the file in it to open; nil for any other folder.
    static func game(inFolder folder: URL) -> (system: GameSystem, launch: URL)? {
        let fm = FileManager.default
        let items = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [])
            .sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
        func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        let files = items.filter { !isFolder($0) }
        let folders = items.filter(isFolder)
        func file(_ name: String) -> URL? { files.first { $0.lastPathComponent.lowercased() == name } }
        func subfolder(_ name: String) -> URL? { folders.first { $0.lastPathComponent.lowercased() == name } }

        if let database = file("rpg_rt.ldb") { return (.rpgMaker, database) }
        if let program = file("doukutsu.exe"), subfolder("data") != nil { return (.caveStory, program) }
        // Doom 3 and Quake II (ExtrasBatch.swift), before Quake: their packs open with "PACK" too.
        if let extra = extrasGame(inFolder: folder) { return extra }
        if let id1 = subfolder("id1"),
           let pak = ((try? fm.contentsOfDirectory(at: id1, includingPropertiesForKeys: nil)) ?? []).first(where: { $0.lastPathComponent.lowercased() == "pak0.pak" }),
           isQuakePak(pak) { return (.quake, pak) }
        if let pak = file("pak0.pak"), isQuakePak(pak) { return (.quake, pak) }
        let wolf = files.filter { wolfExtensions.contains($0.pathExtension.lowercased()) }
        if let vswap = wolf.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == "vswap" }) { return (.wolf3d, vswap) }
        // Doom: a game WAD and one or more add-ons for it, and nothing that belongs to another console. The add-on is
        // opened when there is one; PrBoom finds the game beside it.
        let wads = files.filter { isWADName($0.lastPathComponent) }
        let games = wads.filter { wadKind($0) == .iwad }, addOns = wads.filter { wadKind($0) == .pwad }
        if !games.isEmpty, !addOns.isEmpty,
           !files.contains(where: { !isWADName($0.lastPathComponent) && RomIdentifier.isRom($0) }) {
            return (.doom, addOns.count == 1 ? addOns[0] : games[0])
        }
        if let hook = files.first(where: { $0.pathExtension.lowercased() == "scummvm" }) { return (.scummvm, hook) }
        if let known = files.first(where: { isScummVMSignature($0.lastPathComponent.lowercased(), among: files) }) { return (.scummvm, known) }
        return nil
    }

    private static func isScummVMSignature(_ name: String, among files: [URL]) -> Bool {
        if scummvmSignatures.contains(name) { return true }
        let ext = (name as NSString).pathExtension
        if scummvmSignatureExtensions.contains(ext) { return true }
        // SCUMM v5 and v6 games: MONKEY.000 (the index) with MONKEY.001 (the data); Sierra's RESOURCE.000 too.
        if ext == "000" {
            let stem = (name as NSString).deletingPathExtension
            return files.contains { $0.lastPathComponent.lowercased() == stem + ".001" }
        }
        return false
    }

    /// The engine a ZIP's files look like, from their names alone. Used to keep such a ZIP from being taken for a DOS
    /// game (`DOSGames.isGame`): it is unpacked instead, and the folder inside is recognised by `game(inFolder:)`.
    static func system(forArchiveNames paths: [String]) -> GameSystem? {
        var names = Set<String>()
        var folders = Set<String>()
        for path in paths {
            let parts = path.lowercased().split(separator: "/").map(String.init)
            guard let last = parts.last else { continue }
            if path.hasSuffix("/") { folders.insert(last) } else { names.insert(last) }
            folders.formUnion(parts.dropLast())
        }
        if names.contains("rpg_rt.ldb") { return .rpgMaker }
        if names.contains("doukutsu.exe") && folders.contains("data") { return .caveStory }
        if let extra = extrasSystem(forArchiveNames: names, folders: folders) { return extra }
        if names.contains("pak0.pak") { return .quake }
        if names.contains(where: { $0.hasPrefix("vswap.") && wolfExtensions.contains(($0 as NSString).pathExtension) }) { return .wolf3d }
        if names.contains(where: { gameWADNames.contains($0) }) { return .doom }
        if names.contains(where: { name in
            let ext = (name as NSString).pathExtension
            return scummvmSignatures.contains(name) || scummvmSignatureExtensions.contains(ext)
                || (ext == "000" && names.contains((name as NSString).deletingPathExtension + ".001"))
        }) { return .scummvm }
        return nil
    }

    /// The game WADs of id's and Raven's games and of Freedoom, by name.
    static let gameWADNames: Set<String> = [
        "doom.wad", "doom1.wad", "doom2.wad", "doomu.wad", "plutonia.wad", "tnt.wad", "heretic.wad", "heretic1.wad", "hexen.wad",
        "freedoom1.wad", "freedoom2.wad", "freedm.wad", "chex.wad",
    ]

    static func isWADName(_ name: String) -> Bool { ["wad", "iwad", "pwad"].contains((name as NSString).pathExtension.lowercased()) }

    private static func read(_ url: URL, count: Int) -> [UInt8]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: count), data.count == count else { return nil }
        return [UInt8](data)
    }
}
