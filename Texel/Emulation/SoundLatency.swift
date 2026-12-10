import Foundation

/// How much sound the libretro player keeps queued ahead of the speaker (`GameAudio`). Automatic is the player as it
/// always was: the ring plays whatever the core has pushed, with no target and no speed steering. The other levels
/// hold the queue near a target, the way RetroArch's audio latency and dynamic rate control do: playback waits until
/// the target is queued (after a start, a pause or the queue running dry), and the emulation's frame pacing is nudged
/// by at most half a percent so the queue stays there. Lower is snappier, higher rides out hiccups without crackling.
///
/// Only the libretro player uses it. The Switch has its own queue (Tools/patches/melonx 0009, 0040-0044, a 60 ms
/// cushion aiming at 50 ms) whose TEXEL_SWITCH_AUDIO_CUSHION_MS is read once per app launch, not per game, so the
/// Switch is left out; Wii U (Cemu) and the web PlayStation 2 player also keep their own sound timing.
enum SoundLatency: Int, Codable, CaseIterable, Identifiable {
    case automatic = 0
    case low = 40
    case medium = 60
    case high = 90
    case veryHigh = 130

    var id: Int { rawValue }

    static let preferenceKey = "sound.latency"

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .veryHigh: "Very high"
        }
    }

    var summary: String {
        switch self {
        case .automatic: "As the game sends it"
        case .low: "About 40 ms"
        case .medium: "About 60 ms"
        case .high: "About 90 ms"
        case .veryHigh: "About 130 ms"
        }
    }

    /// The queue to aim for, or nil for Automatic.
    var milliseconds: Int? { self == .automatic ? nil : rawValue }

    /// Settings' default; Automatic until the player picks one.
    static func global(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.integer(forKey: preferenceKey)) ?? .automatic
    }

    /// Games on the libretro player, the only one this setting reaches.
    static func supports(_ game: Game) -> Bool {
        game.system != .nintendoSwitch && game.system != .wiiu && !game.usesWebPS2Core
    }
}

extension GamePreferences {
    func soundLatency(global: SoundLatency = .global()) -> SoundLatency { soundLatency ?? global }
}
