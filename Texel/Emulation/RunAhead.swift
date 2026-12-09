import Foundation

/// Run-ahead hides the lag a game builds in between a button press and the picture: each frame the game moves on one
/// real frame, then a copy runs one or two frames further out of sight and that picture is shown (RetroArch's
/// single-instance run-ahead). Settings holds the default; each game can choose its own.
enum RunAhead: Int, Codable, CaseIterable, Identifiable {
    case off = 0, one = 1, two = 2

    var id: Int { rawValue }

    static let preferenceKey = "runAhead.frames"

    var title: String {
        switch self {
        case .off: "Off"
        case .one: "1 frame"
        case .two: "2 frames"
        }
    }

    /// Settings' default; Off until the player picks one.
    static func global(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.integer(forKey: preferenceKey)) ?? .off
    }
}

extension GameSystem {
    /// Consoles light enough to run up to three frames in the time of one, with small, quick save states: the ones
    /// rewind keeps history for. Not the Sega CD, the 3D consoles or Arcade (MAME's states are large and slow).
    var supportsRunAhead: Bool {
        switch self {
        case .nes, .snes, .genesis, .gb, .gbc, .gba, .ps1, .nds: true
        case .sg1000, .masterSystem, .gameGear, .pcEngine: true
        case .atari2600, .lynx, .ngp, .wonderSwan, .virtualBoy: true
        // The second batch whose states the boot tests show load back exactly (Tools/boot-tests: state_same).
        case .atari7800, .atari5200, .pokemonMini: true
        // blueMSX: an 8-bit machine with states of a few hundred KB.
        case .msx: true
        default: false
        }
    }
}

extension LibretroCore.Kind {
    /// Cores whose save states load back to exactly the same machine, so a frame run again from one matches the
    /// first run. All draw in software. PCSX ReARMed and melonDS are known to work with RetroArch's run-ahead; none of
    /// these is on its list of cores that don't.
    var supportsRunAhead: Bool {
        switch self {
        case .mesen, .mesens, .clownmdemu, .mgba, .pcsx, .melonds, .gearsystem, .pceFast, .stella, .handy, .ngp, .wswan, .vb: true
        case .prosystem, .a5200, .pokemini: true
        case .blueMSX: true
        default: false
        }
    }
}

extension GamePreferences {
    /// The run-ahead this game starts with: its own choice, else Settings' default. Off on other consoles.
    func runAhead(for system: GameSystem, global: RunAhead = .global()) -> RunAhead {
        system.supportsRunAhead ? (runAhead ?? global) : .off
    }
}
