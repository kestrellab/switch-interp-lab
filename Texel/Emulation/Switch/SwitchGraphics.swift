import Foundation

/// Kestrel Lab: a Switch game's graphics options, chosen per game in Game settings › Switch graphics, with defaults in
/// Settings › Nintendo Switch graphics. The engine reads them once, when the game starts (MeloNX patches 0015, 0047):
/// TEXEL_SWITCH_RES_SCALE, KESTREL_SWITCH_ANISOTROPY and KESTREL_SWITCH_DOCKED. The values in effect are written to
/// kestrel-log.txt ("Kestrel graphics: ...").
enum SwitchGraphics {
    /// Settings' defaults. An empty scale follows the performance profile (`PerformanceProfile.switchRenderScale`); an
    /// empty filtering is Auto, the game's own.
    static let scaleKey = "switch.resolutionScale"
    static let anisotropyKey = "switch.anisotropy"
    static let dockedKey = "switch.docked"

    /// Render scales of the game's own resolution (720p handheld, up to 1080p docked). The engine takes 0.5 to 2.
    static let scales = ["0.5", "0.75", "1", "1.5", "2"]
    static let anisotropies = ["2", "4", "8", "16"]

    static func scaleTitle(_ value: String) -> String { value + "×" }

    static func anisotropyTitle(_ value: String) -> String { value.isEmpty ? "Auto" : value + "×" }

    static func modeTitle(docked: Bool) -> String { docked ? "Docked" : "Handheld" }

    /// One line under a scale: what the lower ones are for, and a warning on the heavy ones, as
    /// `GamePreferences.resolutionWarning` gives for the other consoles (stronger on iPhones with less than 8 GB).
    static func scaleDetail(_ value: String, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String? {
        switch value {
        case "0.5": return "Fastest, softest picture. For games that slow down in busy scenes."
        case "0.75": return "Faster, a little softer. Helps games limited by the GPU, such as Hogwarts Legacy in its caves."
        case "1": return "The game's own resolution."
        case "1.5", "2":
            return memory < 7_500_000_000
                ? "Likely too heavy for this iPhone: the game may slow down and the phone run warm."
                : "Heavy: needs a recent iPhone, more so in docked mode. If the game slows down, pick a lower one."
        default: return nil
        }
    }

    static func anisotropyDetail(_ value: String) -> String? {
        switch value {
        case "": return "The game's own texture filtering."
        case "8", "16": return "Sharper textures on floors and walls seen at an angle. Costs a little GPU time."
        default: return "Sharper textures on floors and walls seen at an angle."
        }
    }

    /// Kestrel Lab test switches for Hogwarts Legacy's black blocks (MeloNX patches 0051, 0053, 0055 and 0056,
    /// KESTREL_SWITCH_GFX_TEST): A-H and K are candidate fixes; I, J, L-P switch one kind of GPU work off (or fake its
    /// result) so the owner can see which one makes the blocks; Q-S give textures the engine can't find a fixed colour
    /// instead of black; T-X (test 12) look at black meshes: compressed textures, their small mip levels, shadow
    /// compares and the last unresolved textures. Per game only, no Settings default. Empty is none, today's behaviour.
    static let gfxTests: [(id: String, title: String, detail: String)] = [
        ("A", "A: 3D fog clamp", "Stores into 16-bit 3D images: infinity becomes the largest value."),
        ("B", "B: 3D fog NaN to 0", "Stores into 16-bit 3D images: NaN becomes 0."),
        ("C", "C: NaN to 0, all", "Stores into every 16-bit and 11/10-bit image: NaN becomes 0."),
        ("D", "D: integer images", "Integer images are read and written as integers, not floats."),
        ("E", "E: compute barriers", "Waits for all GPU work around each compute pass. Slower."),
        ("F", "F: exact math", "Metal fast math off. May be a little slower."),
        ("G", "G: missing textures", "Textures the engine can't find are read from the whole pool. Much slower."),
        ("H", "H: integer textures unfiltered", "Fix to try first. Integer textures (the streaming page tables) are read without blending. Look for: blocks gone."),
        ("K", "K: integer textures at 1x", "Fix to try. Integer textures are never resized with the resolution scale. Only matters away from 1x. Look for: blocks gone."),
        ("H,K", "H+K", "Both page table fixes."),
        ("I", "I: skip integer drawing", "Skips drawing into integer images (page table updates). Look for: blocks change or spread; other surfaces may go blurry."),
        ("J", "J: skip GPU counters", "Skips work that uses GPU atomic counters (texture requests, light lists). Look for: blocks gone or changed; lights may break."),
        ("L", "L: skip 3D image writes", "Skips work that writes 3D images (fog volumes). Look for: blocks gone or changed; fog may freeze or vanish."),
        ("M", "M: skip SAM/RAM shaders", "Skips work whose shaders use two instructions the engine ignores. Look for: blocks gone or changed; parts of the scene may vanish."),
        ("N", "N: skip missing-texture shaders", "Skips work whose shaders read a texture the engine can't find. Look for: blocks gone or changed; parts of the scene may vanish."),
        ("O", "O: no 3D fog", "Every 3D texture reads as empty (no fog). Look for: blocks gone. Colours may go wrong or black."),
        ("P", "P: white 3D textures", "Every 3D texture reads as white. Look for: blocks turn white or vanish. The picture may wash out."),
        ("Q", "Q: missing textures white", "Textures the engine can't find read as white, not black. Look for: blocks gone or turned light; lighting may look flat or too bright."),
        ("R", "R: missing 3D textures white", "Only 3D textures the engine can't find (fog, light volumes) read as white. Look for: blocks gone or turned light."),
        ("S", "S: missing textures clear", "Textures the engine can't find read as empty but opaque (black, alpha 1). Look for: blocks gone or changed."),
        ("T", "T: BC textures decoded", "Compressed BC textures (lightmaps, rocks, terrain) are decoded on the CPU instead of the GPU. Look for: black rocks textured. Loading may be slower."),
        ("U", "U: top mip only", "Compressed textures are read at full size only, never their small versions. Look for: distant black rocks textured. Distant surfaces may shimmer."),
        ("V", "V: no shadows", "Every shadow test reads as lit. Look for: black blocks gone or lit. Shadows vanish everywhere."),
        ("W", "W: shadow depth clamp", "Shadow tests clamp the depth they compare, as the Switch does. Look for: black blocks gone, with shadows still there."),
        ("X", "X: shuffled textures", "Textures the engine picks per group of pixels (cube maps, light volumes) are found instead of reading black. Look for: blocks gone or reflections changed."),
        ("A,B", "A+B", "Both 3D fog fixes."),
        ("A,B,D,E,F", "A+B+D+E+F", "Every test except C and G."),
    ]

    static func modeDetail(docked: Bool) -> String {
        docked
            ? "As a Switch in its dock: many games draw more pixels (up to 1080p) and look sharper, but run heavier. Games ignore the touch screen. Not with the Handheld controller."
            : "As a Switch held in the hands: most games draw at 720p or less. The touch screen works."
    }

    /// What a game starts with: its own choice, else Settings' default, else (scale only) the performance profile's.
    struct Launch: Equatable {
        var scale: String
        /// Nil is Auto.
        var anisotropy: String?
        var docked: Bool
    }

    static func defaultScale(_ defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: scaleKey).flatMap { scales.contains($0) ? $0 : nil }
    }

    static func defaultAnisotropy(_ defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: anisotropyKey).flatMap { anisotropies.contains($0) ? $0 : nil }
    }

    static func defaultDocked(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: dockedKey) }

    static func launch(for preferences: GamePreferences, defaults: UserDefaults = .standard,
                       global: PerformanceProfile = .global()) -> Launch {
        let scale = preferences.switchResolutionScale.flatMap { scales.contains($0) ? $0 : nil }
            ?? defaultScale(defaults) ?? preferences.profile(global: global).switchRenderScale
        // The game's "auto" means Auto even when Settings' default is a fixed filtering.
        let anisotropy: String? = switch preferences.switchAnisotropy {
        case "auto"?: nil
        case let value? where anisotropies.contains(value): value
        default: defaultAnisotropy(defaults)
        }
        return Launch(scale: scale, anisotropy: anisotropy, docked: preferences.switchDocked ?? defaultDocked(defaults))
    }
}
