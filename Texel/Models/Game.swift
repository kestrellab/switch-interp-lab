import Foundation

/// How the library shows games.
enum LibraryDisplay {
    /// The library grid shows covers only: no name and size under or over them.
    static let hideNamesKey = "library.hideGameNames"
}

struct Game: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var system: GameSystem
    /// Folder name inside the Games directory. Each game owns one folder so multi-file discs stay together.
    var folder: String
    /// The file a core should open (a .cue for disc images with tracks, otherwise the ROM itself).
    var fileName: String
    var sizeBytes: Int64
    var addedAt = Date()
    var lastPlayedAt: Date?
    var isFavorite = false
    /// The imported file's name without extension, used to match cover art.
    var originalName: String?
    /// Distinguishes an intentional second library entry with identical ROM bytes and separate saves.
    var syncCopyID: UUID?
    /// Set when a cover image exists on disk for this game.
    var coverUpdatedAt: Date?
    /// Artwork kinds (ArtKind raw values) the player picked themselves. "Fetch all artwork again" leaves these alone;
    /// "Reset to automatic artwork" clears them. Nil when every kind is automatic.
    var customArt: Set<String>?
    /// The manual the player chose or downloaded for this game: a file name inside Files › Kestrel Lab › Manuals
    /// (ManualFolder). Nil when the manual is matched by name instead, or there is none.
    var manualFile: String?
    /// True for placeholder entries created by the `-seedDemoLibrary` launch argument.
    var isDemo = false
    /// Seconds played on this device, counted only while the game runs in front and isn't paused (PlaytimeRecorder).
    var playSeconds: Double?
    /// Seconds played on the player's other devices, from Cloud Sync (SyncPlayCatalog). Replaced on every sync.
    var otherDevicesPlaySeconds: Double?
    /// Release year, genre and number of players: filled in once from the libretro database (GameFactsDatabase), and
    /// the player can change them on the game page. All optional, so libraries from earlier builds still load.
    var releaseYear: Int?
    var genre: String?
    var players: Int?
    /// Set once the database was asked about this game (found or not), so it isn't asked again and a value the player
    /// cleared stays cleared.
    var factsChecked: Bool?
    /// The player's own name for the game (Rename on its page or long-press menu). Nil: the name from the file. Shown,
    /// searched and sorted by; cover art, manuals, cheats and the game's file are still matched by `title` and
    /// `originalName`.
    var customTitle: String?

    /// The name shown everywhere in the app: the player's own, else the game's.
    var displayTitle: String {
        guard let customTitle, !customTitle.isEmpty else { return title }
        return customTitle
    }

    /// Time played on every device.
    var totalPlaySeconds: Double { (playSeconds ?? 0) + (otherDevicesPlaySeconds ?? 0) }

    /// "3 h 5 min", "12 min" or "Under a minute".
    static func playtimeText(_ seconds: Double) -> String {
        guard seconds >= 60 else { return "Under a minute".localized }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: seconds) ?? "\(Int(seconds / 60)) min"
    }

    /// The WebAssembly build of Play! for PS2 disc images without a BIOS. Off: on iOS 27 WebKit rejects its module
    /// ("WebAssembly.Module doesn't validate", 28 Nov 2026, iPhone 18 Pro), leaving a black screen. Without a BIOS,
    /// discs run on the native Play! core instead. `-ps2WebCore YES` turns it back on for testing a fixed build.
    var usesWebPS2Core: Bool {
        guard system == .ps2, ["iso", "bin"].contains((fileName as NSString).pathExtension.lowercased()) else { return false }
        guard UserDefaults.standard.bool(forKey: "ps2WebCore") else { return false }
        // Release builds don't carry the web core (playjs).
        guard Bundle.main.url(forResource: "playjs", withExtension: nil) != nil else { return false }
        return LibretroCore.Kind.playStation2 == .play
    }

    /// The game can rewind, keep save states and run fast. The Switch, Wii U and web PS2 players can't, so only the
    /// Touch controls and Game menu shortcuts work in them.
    var supportsStateShortcuts: Bool {
        system != .nintendoSwitch && system != .wiiu && !usesWebPS2Core
    }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}
