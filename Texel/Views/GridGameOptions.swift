import Foundation

/// A game page that should open with its settings showing (the controller grid's Hold A › Game settings).
enum GameSettingsRequest {
    private static var pending: Game.ID?

    static func request(_ id: Game.ID) { pending = id }

    /// True once for the requested game.
    static func take(_ id: Game.ID) -> Bool {
        guard pending == id else { return false }
        pending = nil
        return true
    }
}

/// Play straight from the library (the home screen's Play button): the game's page opens and starts the game at once,
/// so everything the page checks before playing (core, BIOS, system files) still applies.
enum PlayRequest {
    private static var pending: Game.ID?

    static func request(_ id: Game.ID) { pending = id }

    /// True once for the requested game.
    static func take(_ id: Game.ID) -> Bool {
        guard pending == id else { return false }
        pending = nil
        return true
    }
}

/// The controller grid's options for a game, opened by holding A: the choices a touch long-press offers, as a menu a
/// controller can drive (PadMenu).
enum GridGameOptions {
    /// `open` shows the game's page; `show` replaces the menu on screen (for the Collections and Delete steps).
    static func menu(for game: Game, library: LibraryStore, open: @escaping () -> Void,
                     show: @escaping (PadMenu?) -> Void) -> PadMenu {
        var items: [PadMenuItem] = []
        items.append(PadMenuItem(title: "Open".localized, systemImage: "play.fill", action: open))
        let favoriteTitle = game.isFavorite ? "Remove favorite" : "Favorite"
        items.append(PadMenuItem(title: favoriteTitle.localized, systemImage: game.isFavorite ? "star.slash" : "star") {
            library.toggleFavorite(game)
        })
        items.append(PadMenuItem(title: "Collections".localized, systemImage: "rectangle.stack") {
            show(collections(for: game, library: library))
        })
        items.append(PadMenuItem(title: "Game settings".localized, systemImage: "slider.horizontal.3") {
            GameSettingsRequest.request(game.id)
            open()
        })
        if CoreChoice.supports(game.system) && !game.usesWebPS2Core {
            items.append(PadMenuItem(title: "Core".localized, systemImage: "cpu") {
                show(cores(for: game))
            })
        }
        items.append(PadMenuItem(title: "Delete".localized, systemImage: "trash", destructive: true) {
            show(confirmDelete(game, library: library))
        })
        let detail = game.system.name + " · " + game.sizeText
        return PadMenu(title: game.displayTitle, message: detail, items: items)
    }

    private static func collections(for game: Game, library: LibraryStore) -> PadMenu {
        let items = library.collections.map { collection in
            PadMenuItem(title: collection.name, systemImage: "rectangle.stack",
                        checked: collection.gameIDs.contains(game.id)) {
                library.toggle(game.id, in: collection.id)
            }
        }
        let message = items.isEmpty
            ? "No collections yet. Make one from a game's long-press menu in the touch layout.".localized
            : "Choose a collection to add the game to it, or to take it out.".localized
        return PadMenu(title: "Collections".localized, message: message, items: items)
    }

    /// The game's core (Game settings › Core): Settings' default or one of the console's cores.
    private static func cores(for game: Game) -> PadMenu {
        let system = game.system
        let preferences = GamePreferences.read(game.id)
        let own = preferences.core ?? (preferences.gameBoySameBoy == true ? LibretroCore.Kind.sameboy.rawValue : nil)
        let defaultTitle = String(format: "Use default (%@)".localized, CoreChoice.defaultTitle(for: system))
        var items = [PadMenuItem(title: defaultTitle, systemImage: "gearshape", checked: own == nil) {
            setCore(nil, for: game)
        }]
        for option in CoreChoice.options(for: system) {
            items.append(PadMenuItem(title: option.name, systemImage: "cpu", checked: own == option.id) {
                setCore(option.id, for: game)
            })
        }
        return PadMenu(title: "Core".localized, message: CoreChoice.switchNote(for: system).localized, items: items)
    }

    private static func setCore(_ id: String?, for game: Game) {
        var preferences = GamePreferences.read(game.id)
        preferences.core = id
        preferences.gameBoySameBoy = nil
        preferences.save(game.id)
    }

    private static func confirmDelete(_ game: Game, library: LibraryStore) -> PadMenu {
        let items = [
            PadMenuItem(title: "Delete".localized, systemImage: "trash", destructive: true) { library.delete(game) },
            PadMenuItem(title: "Keep".localized, systemImage: "xmark") {},
        ]
        return PadMenu(title: String(format: "Delete %@?".localized, game.displayTitle),
                       message: "The game's files are removed from this device.".localized, items: items)
    }
}
