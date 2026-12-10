import Foundation

// Everything Kestrel Lab adds on top of Texel 1.0.5, as players see it. WhatsNewSheet shows this once after each new
// build and again from Settings > What's New.
//
// For a new build: add its lines at the top of their group with `isNew: true`, and set the previous build's lines back
// to `isNew: false`. A group whose lines are new moves to the top on its own. Every line comes from the git history;
// keep it that way (one plain sentence each, no engine or patch names unless players know them).

extension WhatsNew {
    struct Item {
        let text: String
        let isNew: Bool

        init(_ text: String, isNew: Bool = false) {
            self.text = text
            self.isNew = isNew
        }
    }

    struct Topic: Identifiable {
        let title: String
        let symbol: String
        let items: [Item]
        var id: String { title }
        var hasNew: Bool { items.contains { $0.isNew } }
    }

    /// Groups with something new in this build first, each in the order written below.
    static var orderedTopics: [Topic] {
        let fresh: [Topic] = topics.filter { $0.hasNew }
        let rest: [Topic] = topics.filter { !$0.hasNew }
        return fresh + rest
    }

    static let topics: [Topic] = [
        Topic(title: "Nintendo Switch", symbol: "gamecontroller.fill", items: switchItems),
        Topic(title: "Controller grid and library", symbol: "square.grid.2x2.fill", items: libraryItems),
        Topic(title: "Look and feel", symbol: "paintpalette.fill", items: lookItems),
        Topic(title: "Saves, sync and manuals", symbol: "icloud.fill", items: saveItems),
        Topic(title: "Online", symbol: "globe", items: onlineItems),
        Topic(title: "Consoles and cores", symbol: "square.stack.3d.up.fill", items: consoleItems),
        Topic(title: "Playing", symbol: "slider.horizontal.3", items: playItems),
        Topic(title: "Fixes", symbol: "wrench.and.screwdriver.fill", items: fixItems),
    ]

    private static let switchItems: [Item] = [
        Item("Graphics options for each game: resolution scale, texture filtering, and docked or handheld mode.", isNew: true),
        Item("Mario Kart 8 Deluxe keeps the shaders it has built, so races hitch less after the first time.", isNew: true),
        Item("Each Switch game keeps its own graphics cache, with a button to clear it.", isNew: true),
        Item("Steadier Switch sound: no more muffled or choppy audio when a game runs just under full speed.", isNew: true),
        Item("With a controller, the Switch picture fills the screen, centred."),
        Item("Graphics fixes aimed at the black sky in Hogwarts Legacy."),
        Item("A faster Switch CPU: Hogwarts Legacy went from about 3 to about 12 frames a second in testing."),
        Item("Show the frame rate also shows how hard the Switch CPU is working."),
    ]

    private static let libraryItems: [Item] = [
        Item("A Recent tab in the controller grid with every game you've played, newest first.", isNew: true),
        Item("In landscape, the controller grid lays your games out on one wide shelf.", isNew: true),
        Item("The grid's bottom bar shows the game, its console and the buttons to press.", isNew: true),
        Item("Hold A on a game in the grid for Open, Favorite, Collections, Game settings and Delete.", isNew: true),
        Item("Move around a game's page with a controller.", isNew: true),
        Item("A controller press on the touch layout switches to the controller grid.", isNew: true),
        Item("Add games also takes BIOS files and game manuals.", isNew: true),
        Item("Collections, play time, and filters by year, genre and number of players."),
        Item("A searchable A to Z console picker."),
        Item("Every file type each emulator opens can be added; Kestrel Lab asks for the console when it can't tell."),
        Item("Files app folders: Games and BIOS, sorted by console."),
    ]

    private static let lookItems: [Item] = [
        Item("Kestrel colors: twelve new controller finishes for every console.", isNew: true),
        Item("Menu music: seven built-in tracks, or up to three songs of your own.", isNew: true),
        Item("Screen effects show a live preview before you choose one.", isNew: true),
        Item("Adjust picture: move and zoom the game picture from the pause menu.", isNew: true),
        Item("TV mode: the game on the TV and your phone as the controller."),
        Item("Picture in Picture: games keep playing in a floating window when you leave the app."),
        Item("A Fill screen choice that stretches the game over all the space it has."),
        Item("Kestrel Lab's own name, icon and loading screen."),
    ]

    private static let saveItems: [Item] = [
        Item("Cloud Sync through iCloud is automatic for new installs; folder users can switch in one tap.", isNew: true),
        Item("Get all missing manuals at once from ScreenScraper.", isNew: true),
        Item("Manuals: a Manuals folder, a row on each game's page and a reader in the pause menu."),
        Item("Back up every save in one ZIP file, Switch included, and restore it later."),
        Item("Switch saves sync with Cloud Sync like the other consoles."),
        Item("Play time and play history sync between your devices."),
    ]

    private static let onlineItems: [Item] = [
        Item("Nintendo Wi-Fi Connection for DS and Wii games through community servers.", isNew: true),
        Item("Play online with a friend through Game Center, with rollback netplay."),
        Item("Community servers for Dreamcast online, PSP ad hoc, the GameCube broadband adapter and Switch local wireless."),
    ]

    private static let consoleItems: [Item] = [
        Item("Choose the emulator core for each console, or for one game.", isNew: true),
        Item("Ten extra cores to choose from, including bsnes, Nestopia UE, Gambatte, SwanStation and DeSmuME.", isNew: true),
        Item("Arcade games with MAME, plus Neo Geo, Neo Geo CD, NAOMI and Atomiswave."),
        Item("Sega Saturn, Sega CD, Master System, Game Gear and SG-1000."),
        Item("PC Engine and its CD games, Virtual Boy, Neo Geo Pocket, WonderSwan, Lynx, Atari 2600 and Jaguar."),
        Item("Intellivision, ColecoVision, Atari 5200 and 7800, PC-FX and Pokemon Mini."),
        Item("More classic consoles, such as Vectrex, Channel F, Odyssey2, Game & Watch, SuperGrafx and CD-i."),
        Item("Fantasy consoles: PICO-8, TIC-80, WASM-4, Arduboy, CHIP-8 and more."),
        Item("Home computers: MSX, Commodore 64, Amiga, DOS, ZX Spectrum, Amstrad CPC, Atari ST, Apple II and many more."),
        Item("Game engines: ScummVM, Doom, Quake, Wolfenstein 3D, Cave Story and RPG Maker."),
        Item("Dreamcast and the Play! PlayStation 2 engine are included."),
        Item("HD texture packs for the N64, and higher resolutions for GameCube, Wii and N64."),
    ]

    private static let playItems: [Item] = [
        Item("Cheats can be set up in Game settings before the game starts.", isNew: true),
        Item("A fast-forward button next to rewind when you play with a controller.", isNew: true),
        Item("Controller rumble, with a strength slider and an off switch for each game.", isNew: true),
        Item("Sound latency for each game, with a default in Settings.", isNew: true),
        Item("Wii: import your own Wii's system backup and open the Mii Channel.", isNew: true),
        Item("Quick rewind keeps up to 3 minutes on NES, SNES, Game Boy, GBA and Genesis.", isNew: true),
        Item("RetroAchievements: unlock pop-ups, achievement lists, progress and leaderboards."),
        Item("Run-ahead for less input lag on the lighter consoles."),
        Item("Rewind on arcade games, and in Kestrel Labs on N64, PSP, Dreamcast, Saturn, Sega CD and GameCube."),
        Item("Kestrel Labs: experimental switches such as PS2 speed-ups and a screenshots album."),
        Item("Every feature is free: no paid plan and nothing locked."),
        Item("From newer Texel: hold buttons, rename games, Fit or Fill with touch controls, and sound in Silent Mode."),
    ]

    private static let fixItems: [Item] = [
        Item("Super NES: a freeze with run-ahead is fixed, and pressing opposite directions together no longer crashes games.", isNew: true),
        Item("Reports and feedback go to Kestrel Lab, not to Texel's developer.", isNew: true),
        Item("Arcade games keep their saved data and high scores when the app is closed in the background."),
        Item("Super Game Boy games such as Donkey Kong '94 start again."),
        Item("3DS and Wii U games say in plain words why they can't start."),
    ]
}
