import Foundation
import Observation

/// Screen-level state shared by the touch home and the controller grid.
@Observable
final class AppModel {
    /// The home screen's two layouts. Both work with touch and with a controller.
    enum LayoutMode: String, CaseIterable, Identifiable {
        /// The library home (Jump back in, consoles, games).
        case touch
        /// The console grid.
        case grid
        var id: String { rawValue }
        var label: String {
            switch self {
            case .touch: "Library"
            case .grid: "Console grid"
            }
        }
    }

    /// The layout used without a controller.
    var touchLayout: LayoutMode {
        didSet { UserDefaults.standard.set(touchLayout.rawValue, forKey: "layout.touch") }
    }
    /// The layout used while a controller is connected.
    var controllerLayout: LayoutMode {
        didSet { UserDefaults.standard.set(controllerLayout.rawValue, forKey: "layout.controller") }
    }
    /// Mirrors `ControllerManager.isConnected` (RootView keeps it current).
    var controllerConnected = false

    /// The layout on screen now. Setting it (the layout buttons, the quick menu) changes the one for how the player is
    /// playing now: with a controller, or by touch.
    var layoutMode: LayoutMode {
        get { controllerConnected ? controllerLayout : touchLayout }
        set { if controllerConnected { controllerLayout = newValue } else { touchLayout = newValue } }
    }

    /// The full-screen batch import flow.
    var showAddGames = false
    /// Files handed to the app from outside, waiting for the import flow to scan them.
    var pendingImports: [URL] = []
    var showPanel = false
    var showSettings = false
    var showAddApp = false
    var showSkins = false
    var showMapping = false
    var selectedGame: Game?
    /// A game started straight from the home screen (its Play button), shown over everything without its page.
    var playingGame: Game?
    var artworkSelection: ArtworkSelection?

    init() {
        let defaults = UserDefaults.standard
        // Earlier builds had one setting (Automatic, Touch or Grid). Automatic becomes the library by touch and the grid
        // with a controller, which is what it showed; Grid stays the grid for both.
        let old = defaults.string(forKey: "layoutMode")
        touchLayout = LayoutMode(rawValue: defaults.string(forKey: "layout.touch") ?? "") ?? (old == "grid" ? .grid : .touch)
        controllerLayout = LayoutMode(rawValue: defaults.string(forKey: "layout.controller") ?? "") ?? .grid
        if ProcessInfo.processInfo.arguments.contains("-forceGrid") { touchLayout = .grid; controllerLayout = .grid }
        if ProcessInfo.processInfo.arguments.contains("-forceTouch") { touchLayout = .touch; controllerLayout = .touch }
        if ProcessInfo.processInfo.arguments.contains("-showPanel") { showPanel = true }
        if ProcessInfo.processInfo.arguments.contains("-showSkins") { showSkins = true }
        if ProcessInfo.processInfo.arguments.contains("-showMapping") { showMapping = true }
        if ProcessInfo.processInfo.arguments.contains("-showAddGames") { showAddGames = true }
        if ProcessInfo.processInfo.arguments.contains("-showSettings") { showSettings = true }
    }

    /// Opens the import flow and queues files for it.
    func importGames(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pendingImports.append(contentsOf: urls)
        showAddGames = true
    }
}
