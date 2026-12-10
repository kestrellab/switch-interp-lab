import SwiftUI

// MARK: The third batch of consoles, and the fantasy consoles
//
// Everything each of these systems needs that other files switch on, in one place: those switches list the new cases
// in one arm and ask here. The cores are built by Tools/build_core_consoles3.sh (cores/consoles-3); the Amiga CD32 runs
// on PUAE and the NAOMI and Atomiswave boards on Flycast, both already in the app.

extension GameSystem {
    /// The consoles, handhelds and arcade boards of the third batch, placed in the tabs by release (`thirdBatchFollows`).
    static let thirdBatch: Set<GameSystem> = [.channelF, .odyssey2, .gameAndWatch, .vectrex, .superCassetteVision, .superGrafx,
                                              .supervision, .megaDuck, .cd32, .naomi, .atomiswave,
                                              .cdi, .creatiVision, .myVision, .vmu, .hyperScan, .playdia]
    /// Machines made for new games rather than sold with a library: they sit together after the computers.
    static let fantasyConsoles: Set<GameSystem> = [.pico8, .tic80, .wasm4, .lowResNX, .arduboy, .uzebox, .vircon32, .lutro, .chip8,
                                                   .microW8, .gameTank, .uxn]
    var isFantasy: Bool { Self.fantasyConsoles.contains(self) }

    /// Systems whose engine keeps no save states (gw-libretro, LowRes NX and Lutro answer with none).
    static let withoutStates: Set<GameSystem> = [.gameAndWatch, .lowResNX, .lutro, .vmu, .uxn]

    /// The fantasy consoles' own family of greens, off the consoles' teal-to-rose arc and the computers' oranges.
    static let fantasyHues: [GameSystem: Double] = [
        .pico8: 0.22, .tic80: 0.245, .wasm4: 0.27, .lowResNX: 0.295, .arduboy: 0.32, .uzebox: 0.345, .vircon32: 0.37,
        .lutro: 0.395, .chip8: 0.42, .microW8: 0.445, .gameTank: 0.47, .uxn: 0.495,
    ]

    /// The console each of the third batch follows in the tabs, by release. Nil puts it first (the Channel F, 1976, came
    /// before the Atari 2600). Applied in order, so one can follow another added here.
    private static let thirdBatchFollows: [(GameSystem, follows: GameSystem?)] = [
        (.channelF, nil),                     // 1976
        (.odyssey2, .atari2600),              // 1978
        (.gameAndWatch, .intellivision),      // 1980
        (.vectrex, .atari5200),               // 1982
        (.superCassetteVision, .sg1000),      // 1984
        (.superGrafx, .pcEngine),             // 1989
        (.supervision, .gameGear),            // 1992
        (.megaDuck, .supervision),            // 1993
        (.cd32, .jaguar),                     // 1993
        (.naomi, .neoGeoCD),                  // 1998, an arcade board: beside the other arcade systems
        (.atomiswave, .naomi),                // 2003
        // The fourth batch.
        (.creatiVision, .gameAndWatch),       // 1981
        (.myVision, .superCassetteVision),    // 1983
        (.cdi, .supervision),                 // 1991
        (.playdia, .cd32),                    // 1994
        (.vmu, .dreamcast),                   // 1998
        (.hyperScan, .wii),                   // 2006
    ]

    static func placeThirdBatch(in order: inout [GameSystem]) {
        for (system, follows) in thirdBatchFollows {
            let index = follows.flatMap { order.firstIndex(of: $0).map { $0 + 1 } } ?? 0
            order.insert(system, at: min(index, order.count))
        }
    }

    /// Each one's place on the colour arc, between the two consoles around it in the tabs, so no other colour moves.
    static func placeThirdBatchHues(_ result: inout [GameSystem: Double]) {
        func between(_ system: GameSystem, _ after: GameSystem, _ before: GameSystem, _ place: Double) {
            if let low = result[after], let high = result[before] { result[system] = low + (high - low) * place }
        }
        // Before the Atari 2600, the first console on the arc.
        if let first = result[.atari2600] { result[.channelF] = first - 0.25 }
        between(.odyssey2, .atari2600, .nes, 0.125)
        between(.gameAndWatch, .atari2600, .nes, 0.375)
        between(.vectrex, .atari2600, .nes, 0.875)
        between(.superCassetteVision, .sg1000, .masterSystem, 0.5)
        between(.superGrafx, .pcEngine, .genesis, 0.5)
        between(.supervision, .gameGear, .virtualBoy, 0.33)
        between(.megaDuck, .gameGear, .virtualBoy, 0.66)
        between(.cd32, .jaguar, .gameGear, 0.5)
        // After the Neo Geo CD, the last on the arc.
        if let last = result[.neoGeoCD] { result[.naomi] = last + 0.15; result[.atomiswave] = last + 0.3 }
        // The fourth batch.
        between(.creatiVision, .atari2600, .nes, 0.5)
        between(.myVision, .sg1000, .masterSystem, 0.75)
        between(.cdi, .gameGear, .virtualBoy, 0.85)
        between(.playdia, .jaguar, .gameGear, 0.75)
        between(.vmu, .dreamcast, .nintendoSwitch, 0.2)
        between(.hyperScan, .wii, .n3ds, 0.5)
    }

    var thirdBatchName: String {
        switch self {
        case .channelF: "Channel F"
        case .odyssey2: "Odyssey²"
        case .gameAndWatch: "Game & Watch"
        case .vectrex: "Vectrex"
        case .superCassetteVision: "Super Cassette Vision"
        case .superGrafx: "SuperGrafx"
        case .supervision: "Supervision"
        case .megaDuck: "Mega Duck"
        case .cd32: "Amiga CD32"
        case .naomi: "NAOMI"
        case .atomiswave: "Atomiswave"
        case .pico8: "PICO-8"
        case .tic80: "TIC-80"
        case .wasm4: "WASM-4"
        case .lowResNX: "LowRes NX"
        case .arduboy: "Arduboy"
        case .uzebox: "Uzebox"
        case .vircon32: "Vircon32"
        case .lutro: "Lutro"
        case .chip8: "CHIP-8"
        case .cdi: "CD-i"
        case .creatiVision: "CreatiVision"
        case .myVision: "My Vision"
        case .vmu: "VMU"
        case .hyperScan: "HyperScan"
        case .playdia: "Playdia"
        case .microW8: "MicroW8"
        case .gameTank: "GameTank"
        case .uxn: "Uxn"
        default: ""
        }
    }

    var thirdBatchTag: String {
        switch self {
        case .channelF: "CHF"
        case .odyssey2: "O²"
        case .gameAndWatch: "G&W"
        case .vectrex: "VEC"
        case .superCassetteVision: "SCV"
        case .superGrafx: "SGX"
        case .supervision: "SV"
        case .megaDuck: "DUCK"
        case .cd32: "CD32"
        case .naomi: "NAOMI"
        case .atomiswave: "AW"
        case .pico8: "PICO-8"
        case .tic80: "TIC-80"
        case .wasm4: "WASM-4"
        case .lowResNX: "NX"
        case .arduboy: "ARDU"
        case .uzebox: "UZE"
        case .vircon32: "V32"
        case .lutro: "LUTRO"
        case .chip8: "CHIP-8"
        case .cdi: "CD-i"
        case .creatiVision: "CRV"
        case .myVision: "MYV"
        case .vmu: "VMU"
        case .hyperScan: "HS"
        case .playdia: "PLAYDIA"
        case .microW8: "UW8"
        case .gameTank: "GT"
        case .uxn: "UXN"
        default: ""
        }
    }

    /// Upright boxes for the cartridge consoles and flyers for the arcade boards, smaller boxes for the handhelds, CD
    /// cases for the CD32, and square art for the fantasy consoles (their covers are the cart's label or a screen).
    var thirdBatchBoxAspect: CGFloat {
        switch self {
        case .gameAndWatch, .supervision, .megaDuck, .arduboy: 0.78
        case .cd32, .cdi, .playdia, .hyperScan: 1.0
        case .vmu: 0.78
        case .microW8, .gameTank, .uxn: 1.0
        case .pico8, .tic80, .wasm4, .lowResNX, .vircon32, .lutro, .chip8: 1.0
        default: 0.71
        }
    }

    /// The picture's size and shape for the skins and screenshot mode: width, height, aspect, colour levels, game size in MB.
    var thirdBatchPicture: (width: Int, height: Int, aspect: Double, colorLevels: Int, sizeMB: Double) {
        switch self {
        case .channelF: (102, 58, 4.0 / 3, 8, 0.002)
        case .odyssey2: (340, 250, 4.0 / 3, 16, 0.004)
        case .gameAndWatch: (320, 240, 4.0 / 3, 0, 1)
        case .vectrex: (330, 410, 330.0 / 410, 0, 0.008)
        case .superCassetteVision: (256, 222, 4.0 / 3, 16, 0.03)
        case .superGrafx: (256, 232, 4.0 / 3, 16, 1)
        case .supervision: (160, 160, 1, 4, 0.06)
        case .megaDuck: (160, 144, 10.0 / 9, 4, 0.06)
        case .cd32: (720, 568, 4.0 / 3, 0, 500)
        case .naomi, .atomiswave: (640, 480, 4.0 / 3, 0, 120)
        case .pico8: (128, 128, 1, 16, 0.03)
        case .tic80: (240, 136, 240.0 / 136, 16, 0.06)
        case .wasm4: (160, 160, 1, 4, 0.06)
        case .lowResNX: (160, 128, 5.0 / 4, 16, 0.03)
        case .arduboy: (128, 64, 2, 2, 0.03)
        case .uzebox: (360, 224, 4.0 / 3, 0, 0.1)
        case .vircon32: (640, 360, 16.0 / 9, 0, 10)
        case .lutro: (320, 240, 4.0 / 3, 0, 1)
        case .chip8: (128, 64, 2, 2, 0.004)
        case .cdi: (384, 280, 4.0 / 3, 0, 600)
        case .creatiVision: (256, 192, 4.0 / 3, 16, 0.02)
        case .myVision: (256, 192, 4.0 / 3, 16, 0.02)
        case .vmu: (48, 32, 1.5, 2, 0.06)
        case .hyperScan: (320, 240, 4.0 / 3, 0, 300)
        case .playdia: (256, 240, 4.0 / 3, 0, 300)
        case .microW8: (320, 240, 4.0 / 3, 0, 0.01)
        case .gameTank: (128, 128, 1, 0, 0.5)
        case .uxn: (512, 320, 1.6, 4, 0.03)
        default: (256, 224, 4.0 / 3, 0, 1)
        }
    }

    /// The screen's own shape, for the skins of the handhelds and the systems whose picture isn't 4:3.
    var thirdBatchScreenAspect: CGFloat? {
        switch self {
        case .supervision, .pico8, .wasm4: 1
        case .megaDuck: 10.0 / 9
        case .vectrex: 330.0 / 410
        case .tic80: 240.0 / 136
        case .lowResNX: 5.0 / 4
        case .arduboy, .chip8: 2
        case .vircon32: 16.0 / 9
        case .vmu: 1.5
        case .gameTank: 1
        case .uxn: 1.6
        default: nil
        }
    }

    /// The libretro-thumbnails repository with this system's box art, or nil.
    var thirdBatchCoverRepository: String? {
        switch self {
        case .channelF: "Fairchild_-_Channel_F"
        case .odyssey2: "Magnavox_-_Odyssey2"
        case .gameAndWatch: "Handheld_Electronic_Game"
        case .vectrex: "GCE_-_Vectrex"
        case .superCassetteVision: "Epoch_-_Super_Cassette_Vision"
        case .superGrafx: "NEC_-_PC_Engine_SuperGrafx"
        case .supervision: "Watara_-_Supervision"
        case .cd32: "Commodore_-_CD32"
        case .naomi: "Sega_-_Naomi"
        case .atomiswave: "Atomiswave"
        case .tic80: "TIC-80"
        case .wasm4: "WASM-4"
        case .lowResNX: "LowRes_NX"
        case .arduboy: "Arduboy_Inc_-_Arduboy"
        case .vircon32: "Vircon32"
        case .lutro: "Lutro"
        case .cdi: "Philips_-_CD-i"
        case .creatiVision: "VTech_-_CreatiVision"
        default: nil
        }
    }

    /// The cartridge list (No-Intro, by checksum) that names this system's games, in libretro-database.
    var thirdBatchChecksumList: String? {
        switch self {
        case .channelF: "metadat/no-intro/Fairchild - Channel F.dat"
        case .odyssey2: "metadat/no-intro/Magnavox - Odyssey2.dat"
        case .vectrex: "metadat/no-intro/GCE - Vectrex.dat"
        case .superCassetteVision: "metadat/no-intro/Epoch - Super Cassette Vision.dat"
        case .superGrafx: "metadat/no-intro/NEC - PC Engine SuperGrafx.dat"
        case .supervision: "metadat/no-intro/Watara - Supervision.dat"
        case .arduboy: "metadat/no-intro/Arduboy Inc - Arduboy.dat"
        case .creatiVision: "metadat/no-intro/VTech - CreatiVision.dat"
        default: nil
        }
    }

    /// The name of the colours of the skin modelled on the system's own controller.
    var thirdBatchOriginalName: String {
        switch self {
        case .channelF: "Wood Grain"
        case .odyssey2: "Classic Black"
        case .gameAndWatch: "Silver"
        case .vectrex: "Vectrex Black"
        case .superCassetteVision: "Classic Red"
        case .superGrafx: "Classic Black"
        case .supervision: "Classic Gray"
        case .megaDuck: "Classic Gray"
        case .cd32: "Carbon Black"
        case .naomi, .atomiswave: "Control Panel"
        case .pico8: "PICO-8"
        case .tic80: "TIC-80"
        case .wasm4: "WASM-4"
        case .lowResNX: "LowRes NX"
        case .arduboy: "Arduboy"
        case .uzebox: "Uzebox"
        case .vircon32: "Vircon32"
        case .lutro: "Lutro"
        case .chip8: "COSMAC"
        case .cdi: "Philips Black"
        case .creatiVision: "Classic"
        case .myVision: "Classic"
        case .vmu: "VMU White"
        case .hyperScan: "Classic"
        case .playdia: "Classic"
        case .microW8: "MicroW8"
        case .gameTank: "GameTank"
        case .uxn: "Varvara"
        default: ""
        }
    }

    /// What each button does in the game, for the controller mapping screen: the core's buttons as its own source reads
    /// them (each core's libretro input code).
    var thirdBatchPadButtons: [(button: RetroPad, name: String)] {
        switch self {
        // FreeChaF (libretro.c): the hand controller's knob pushed, pulled and twisted; Select swaps the controllers and
        // Start turns the d-pad and buttons over to the console's own four buttons.
        case .channelF:
            return [(.b, "Push down"), (.x, "Pull up"), (.y, "Twist left"), (.a, "Twist right"), (.select, "Swap controllers"),
                    (.start, "Console buttons")]
        // O2EM (libretro.c): the joystick's action button on B; Select shows the console's keyboard on the picture and Y
        // moves along it; X, L, R, L2, R2, L3 and R3 are the number keys 0 to 6.
        case .odyssey2:
            return [(.b, "Action"), (.select, "Show keyboard"), (.y, "Move on keyboard"), (.x, "Key 0"), (.l, "Key 1"), (.r, "Key 2"),
                    (.l2, "Key 3"), (.r2, "Key 4"), (.l3, "Key 5"), (.r3, "Key 6")]
        // gw-libretro: the games' own buttons on A, B, X, Y; Game A, Game B and Time on L, R and L2.
        case .gameAndWatch:
            return [(.a, "Action"), (.b, "Action 2"), (.x, "Action 3"), (.y, "Action 4"), (.l, "Game A"), (.r, "Game B"), (.l2, "Time")]
        // vecx (libretro.c): the four buttons along the controller, 1 to 4 on A, B, X and Y.
        case .vectrex:
            return [(.a, "1"), (.b, "2"), (.x, "3"), (.y, "4")]
        // EmuSCV (emuscv.cpp): button 1 (right) on A, button 2 (left) on B; Select opens the console's controls, Start pauses.
        case .superCassetteVision:
            return [(.a, "Button 1"), (.b, "Button 2"), (.select, "Console controls"), (.start, "Pause")]
        // Beetle SuperGrafx (input.cpp): as the PC Engine, I on A and II on B, the six-button pad's III to VI on Y, X, L, R.
        case .superGrafx:
            return [(.a, "I"), (.b, "II"), (.y, "III"), (.x, "IV"), (.l, "V"), (.r, "VI"), (.select, "Select"), (.start, "Run")]
        case .supervision, .megaDuck:
            return [(.a, "A"), (.b, "B"), (.select, "Select"), (.start, "Start")]
        // PUAE's CD32 pad (libretro-mapper.c): red on B, blue on A, green on Y, yellow on X, the shoulders, Play on Start.
        case .cd32:
            return [(.b, "Red"), (.a, "Blue"), (.y, "Green"), (.x, "Yellow"), (.l, "Reverse"), (.r, "Forward"), (.start, "Play")]
        // Flycast (libretro.cpp, nao_joymap and aw_joymap): buttons 1 to 4 on B, A, Y, X, 5 on R and 6 on L; Select drops a
        // coin; L3 and R3 are the cabinet's test and service buttons.
        case .naomi:
            return [(.b, "Button 1"), (.a, "Button 2"), (.y, "Button 3"), (.x, "Button 4"), (.r, "Button 5"), (.l, "Button 6"),
                    (.select, "Coin"), (.start, "Start"), (.l3, "Test"), (.r3, "Service")]
        case .atomiswave:
            return [(.b, "Button 1"), (.a, "Button 2"), (.y, "Button 3"), (.x, "Button 4"), (.r, "Button 5"),
                    (.select, "Coin"), (.start, "Start"), (.l3, "Test"), (.r3, "Service")]
        // fake-08 (libretro.cpp): O on B, X on A, Pause on Start.
        case .pico8:
            return [(.b, "O"), (.a, "X"), (.start, "Pause")]
        // TIC-80 (tic80_libretro.c): its A on B, B on A, X on Y and Y on X.
        case .tic80:
            return [(.b, "A"), (.a, "B"), (.y, "X"), (.x, "Y")]
        // WASM-4 (main_libretro.c): button 1 ("X") on A, button 2 ("Z") on B.
        case .wasm4:
            return [(.a, "X (button 1)"), (.b, "Z (button 2)")]
        case .lowResNX:
            return [(.a, "A"), (.b, "B"), (.start, "Pause")]
        case .arduboy:
            return [(.a, "A"), (.b, "B")]
        // Uzem (input_driver_libretro.cpp) and Lutro: a whole SNES pad.
        case .uzebox, .lutro:
            return [(.b, "B"), (.a, "A"), (.y, "Y"), (.x, "X"), (.l, "L"), (.r, "R"), (.select, "Select"), (.start, "Start")]
        // Vircon32 (libretro.cpp): A, B, X, Y, L, R and Start.
        case .vircon32:
            return [(.a, "A"), (.b, "B"), (.x, "X"), (.y, "Y"), (.l, "L"), (.r, "R"), (.start, "Start")]
        // JAXE (libretro.c): the hex keypad spread over the pad. The d-pad is 5, 7, 8 and 9 (up, left, down, right).
        case .chip8:
            return [(.a, "Key 6"), (.b, "Key 0"), (.x, "Key C"), (.y, "Key 2"), (.start, "Key 1"), (.select, "Key 3"), (.l, "Key 4"),
                    (.r, "Key A"), (.l2, "Key B"), (.r2, "Key D"), (.l3, "Key E"), (.r3, "Key F")]
        // zcdi (input_mapping.cpp): the d-pad moves the pointer; button 1 on B (and X), button 2 on A, both on Y.
        case .cdi:
            return [(.b, "Button 1"), (.a, "Button 2"), (.y, "Both buttons")]
        // JollyCV (libretro.c).
        case .creatiVision:
            return [(.b, "Fire (left)"), (.a, "Fire (right)"), (.l2, "Shift"), (.select, "Start 1 / Reset"), (.start, "Start 2 / Reset")]
        case .myVision:
            return [(.b, "1 / 5 / 9"), (.a, "2 / 6 / 10"), (.y, "3 / 7 / 11"), (.x, "4 / 8 / 12"), (.r, "13"), (.l2, "Shift 1"),
                    (.r2, "Shift 2"), (.select, "E"), (.start, "14")]
        // VeMUlator (main.cpp): the VMU's A and B.
        case .vmu:
            return [(.a, "A"), (.b, "B")]
        // HyperScanEmu (lib.rs): the controller's coloured buttons, shoulders and triggers.
        case .hyperScan:
            return [(.b, "Red"), (.a, "Green"), (.y, "Yellow"), (.x, "Blue"), (.l, "L"), (.r, "R"), (.l2, "L2"), (.r2, "R2"),
                    (.select, "Select"), (.start, "Start")]
        // PlaydiaEmu (api.rs).
        case .playdia:
            return [(.a, "A"), (.b, "B"), (.select, "Select"), (.start, "Start")]
        // MicroW8 (uw8.c): its A, B, X and Y.
        case .microW8:
            return [(.b, "A"), (.a, "B"), (.y, "X"), (.x, "Y")]
        // GameTank (libretro.cpp): A, B, C (on X or Y) and Start.
        case .gameTank:
            return [(.a, "A"), (.b, "B"), (.x, "C"), (.start, "Start")]
        // Uxn (libretro.zig): Varvara's controller: A is Ctrl, B is Alt, Select is Shift, Start is Home.
        case .uxn:
            return [(.a, "A (Ctrl)"), (.b, "B (Alt)"), (.select, "Select (Shift)"), (.start, "Start (Home)")]
        default:
            return []
        }
    }
}

extension LibretroCore.Kind {
    /// The third batch's engines, by system. Game Boy games can choose SameBoy instead of mGBA in their settings.
    static func thirdBatch(_ system: GameSystem) -> Self? {
        switch system {
        case .channelF: .freechaf
        case .odyssey2: .o2em
        case .gameAndWatch: .gw
        case .vectrex: .vecx
        case .superCassetteVision: .emuscv
        case .superGrafx: .supergrafx
        case .supervision: .potator
        case .megaDuck: .sameduck
        case .cd32: .puae
        case .naomi, .atomiswave: .flycast
        case .pico8: .fake08
        case .tic80: .tic80
        case .wasm4: .wasm4
        case .lowResNX: .lowresnx
        case .arduboy: .arduous
        case .uzebox: .uzem
        case .vircon32: .vircon32
        case .lutro: .lutro
        case .chip8: .jaxe
        case .cdi: .zcdi
        case .creatiVision, .myVision: .jollycv
        case .vmu: .vemulator
        case .hyperScan: .hyperscanemu
        case .playdia: .playdiaemu
        case .microW8: .uw8
        case .gameTank: .gametank
        case .uxn: .uxn
        default: nil
        }
    }

    /// The third batch's cores that open the game file themselves (they ask for the path, `need_fullpath`).
    static let thirdBatchFullPath: Set<Self> = [.supergrafx, .emuscv, .vircon32, .lutro, .sameduck, .zcdi, .vemulator, .hyperscanemu, .playdiaemu]

    /// Cores whose picture isn't square-pixelled and that say so.
    static let thirdBatchReportedAspect: Set<Self> = [.supergrafx, .vecx, .o2em, .freechaf, .emuscv, .uzem, .gw, .zcdi, .jollycv, .playdiaemu, .hyperscanemu]

    /// Each game keeps the files its core writes beside it (Vircon32's memory card, fake-08's cart data, Lutro's saves,
    /// Uzebox EEPROM) in a folder of its own.
    static let thirdBatchSaveFolder: Set<Self> = Set<Self>([.vircon32, .fake08, .lutro, .uzem, .tic80, .wasm4, .emuscv, .sameduck, .o2em, .freechaf,
                                                  .zcdi, .vemulator, .uw8, .gametank, .uxn, .hyperscanemu, .playdiaemu])
        .union(extrasSaveFolder).union(alternatesSaveFolder)
}

/// What the engines of the third batch need from System files: the console's BIOS from the player's own machine, where
/// the engine has no free one. None of these is shipped with Kestrel Lab.
enum ThirdBatchBIOS {
    static var system: URL { URL.applicationSupportDirectory.appending(path: "System", directoryHint: .isDirectory) }

    /// The Odyssey²'s 1 KB BIOS (o2rom.bin; c52.bin for the European Videopac+, g7400.bin and jopac.bin for the G7400).
    static let odyssey2: [(file: String, size: Int)] = [("o2rom.bin", 1024), ("c52.bin", 1024), ("g7400.bin", 1024), ("jopac.bin", 1024)]
    /// The Channel F's two 1 KB ROMs, and the Channel F II's replacement for the first.
    static let channelF: [(file: String, size: Int)] = [("sl31253.bin", 1024), ("sl31254.bin", 1024), ("sl90025.bin", 1024)]
    /// The Super Cassette Vision's 4 KB internal ROM.
    static let superCassetteVision = "upd7801g.s01"
    /// The CD32's 512 KB Kickstart 3.1 and its 512 KB extended ROM (CD file system and the CD32's start-up).
    static let cd32: [(file: String, size: Int)] = [("kick40060.CD32", 524_288), ("kick40060.CD32.ext", 524_288)]
    /// The CD-i's 512 KB system ROM: cdi200.rom (Mono-I, NTSC) or cdi220b.rom (PAL); vmpega.rom for the Digital Video
    /// Cartridge's films.
    static let cdi: [String] = ["cdi200.rom", "cdi220b.rom", "vmpega.rom"]
    /// The CreatiVision's 2 KB BIOS.
    static let creatiVision = "bioscv.rom"

    static func installed(_ names: [String]) -> [String] {
        names.filter { FileManager.default.fileExists(atPath: system.appending(path: $0).path) }
    }
}
