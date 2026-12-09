import Foundation

/// What the game-engine cores need around them: the folders they keep their files in, the support files Kestrel Lab
/// ships for them, the core options they start with and the file each one is handed.
///
/// Kestrel Lab ships only the engines and their own free support files: ScummVM's themes and engine data (GPL); PrBoom
/// has its prboom.wad built in. The games' data always comes from the player. Freedoom (freedoom.github.io) is a free Doom
/// game the player can add themselves.
enum Engines {
    static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    static var systemFolder: URL { support.appendingPathComponent("System", isDirectory: true) }

    /// Each game keeps its saves in a folder of its own, as the computers do. EasyRPG Player saves beside the game in its
    /// library folder, as RPG Maker games always have.
    static func saveFolder(for kind: LibretroCore.Kind, game: UUID) -> URL? {
        let name: String
        switch kind {
        case .scummvm: name = "ScummVM"
        case .prboom: name = "Doom"
        case .tyrquake: name = "Quake"
        case .ecwolf: name = "Wolf3D"
        case .nxengine: name = "CaveStory"
        default:
            // Doom 3 and Quake II (ExtrasBatch.swift).
            guard let extra = extrasSaveName(kind) else { return nil }
            name = extra
        }
        return support.appendingPathComponent("MemoryCards/\(name)/" + game.uuidString, isDirectory: true)
    }

    /// ScummVM keeps its settings (scummvm.ini), themes and engine data in the system directory, so it gets a folder of
    /// its own there.
    static func systemFolder(for kind: LibretroCore.Kind) -> URL? {
        kind == .scummvm ? scummvmFolder : nil
    }

    static var scummvmFolder: URL { systemFolder.appendingPathComponent("ScummVM", isDirectory: true) }

    /// Option values Kestrel Lab starts each engine with.
    static func optionDefaults(for kind: LibretroCore.Kind) -> [String: String] {
        switch kind {
        case .scummvm:
            // A finger on the picture is the mouse: a tap clicks, a long press right-clicks, a drag drags. Two fingers
            // tapping together right-click too (GameSurfaceView). The pad: A left click, B right click, X ScummVM's
            // game menu key (F5), Y Escape (skips cutscenes), Select skips a line of dialogue (period), Start opens
            // ScummVM's own menu (save, load, options).
            return [
                "scummvm_pointer_device": "pointer",
                "scummvm_mapper_a": "RETROKE_LEFT_BUTTON", "scummvm_mapper_b": "RETROKE_RIGHT_BUTTON",
                "scummvm_mapper_x": "RETROK_F5", "scummvm_mapper_y": "RETROK_ESCAPE",
                "scummvm_mapper_select": "RETROK_PERIOD", "scummvm_mapper_start": "RETROKE_SCUMMVM_GUI",
                "scummvm_mapper_l": "RETROK_F1", "scummvm_mapper_r": "RETROK_SPACE",
            ]
        default:
            return [:]
        }
    }

    // MARK: Before a game starts

    /// Puts the engine's support files in place and, for ScummVM, points its saves at this game's folder.
    static func prepare(for kind: LibretroCore.Kind, saveFolder: URL?) {
        switch kind {
        case .scummvm:
            prepareScummVMFiles()
            forgetScummVMSavePath()
        default:
            break
        }
    }

    /// The file handed to the core. TyrQuake opens a game folder only when the .pak sits in a folder named after the game
    /// (id1, or a mission pack's hipnotic or rogue); a Quake folder imported without its id1 level is opened through a
    /// hidden id1 folder of links beside it.
    static func launchURL(for kind: LibretroCore.Kind, file: URL) -> URL {
        if LibretroCore.Kind.extrasEngines.contains(kind) && kind != .boom3 { return Quake2.launchURL(for: kind, file: file) }
        guard kind == .tyrquake else { return file }
        let parent = file.deletingLastPathComponent()
        if quakeGameFolders.contains(parent.lastPathComponent.lowercased()) { return file }
        let fm = FileManager.default
        let base = parent.appendingPathComponent(".kestrel-quake", isDirectory: true)
        let id1 = base.appendingPathComponent("id1", isDirectory: true)
        do {
            try? fm.removeItem(at: base)
            try fm.createDirectory(at: id1, withIntermediateDirectories: true)
            for item in try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
                try fm.createSymbolicLink(at: id1.appendingPathComponent(item.lastPathComponent), withDestinationURL: item)
            }
            return id1.appendingPathComponent(file.lastPathComponent)
        } catch {
            NSLog("texel-emu couldn't lay out the Quake folder: %@", error.localizedDescription)
            return file
        }
    }

    static let quakeGameFolders: Set<String> = ["id1", "hipnotic", "rogue", "quoth"]

    /// Why an engine game couldn't start, when it is something the player can fix.
    static func loadProblem(for kind: LibretroCore.Kind, file: URL) -> String? {
        switch kind {
        case .prboom where EngineGames.wadKind(file) == .pwad && EngineGames.iwads(beside: file).isEmpty
            && EngineGames.iwads(beside: systemFolder.appendingPathComponent("prboom/x")).isEmpty:
            return "This WAD is an add-on: it needs the game it was made for (DOOM.WAD, DOOM2.WAD, or Freedoom's freedoom1.wad or freedoom2.wad). Import the add-on and the game's WAD together in one folder or ZIP.".localized
        case .nxengine where !FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent("data").path):
            return "Cave Story needs its whole folder: Doukutsu.exe and the data folder beside it. Import the folder (or a ZIP of it).".localized
        default:
            return extrasLoadProblem(for: kind, file: file)
        }
    }

    // MARK: ScummVM

    /// The marker beside the unpacked themes and engine data: the app build they came from.
    private static var scummvmAssetsMarker: URL { scummvmFolder.appendingPathComponent("scummvm/.kestrel-build") }

    /// Unpacks ScummVM's themes, engine data and soundfont (Cores/scummvm_assets) into System/ScummVM/scummvm, again
    /// after each app update, so they always match the engine.
    static func prepareScummVMFiles() {
        let fm = FileManager.default
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let current = try? String(contentsOf: scummvmAssetsMarker, encoding: .utf8)
        try? fm.createDirectory(at: scummvmFolder, withIntermediateDirectories: true)
        guard current != build, BundledArchive.contains("scummvm_assets") else { return }
        do {
            try BundledArchive.expand("scummvm_assets", into: scummvmFolder.appendingPathComponent("scummvm", isDirectory: true))
            try build.write(to: scummvmAssetsMarker, atomically: true, encoding: .utf8)
        } catch {
            NSLog("texel-emu couldn't unpack scummvm_assets: %@", error.localizedDescription)
        }
    }

    /// ScummVM writes the save folder it used into scummvm.ini and keeps it from then on. Taking it out before each game
    /// makes ScummVM use the save directory this game is given (its own folder), as it does the first time.
    static func forgetScummVMSavePath() {
        let ini = scummvmFolder.appendingPathComponent("scummvm.ini")
        guard let text = try? String(contentsOf: ini, encoding: .utf8) else { return }
        let lines = text.components(separatedBy: "\n")
        let kept = lines.filter { !$0.lowercased().hasPrefix("savepath=") }
        guard kept.count != lines.count else { return }
        try? kept.joined(separator: "\n").write(to: ini, atomically: true, encoding: .utf8)
    }
}
