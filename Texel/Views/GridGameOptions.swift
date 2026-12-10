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

    private static func confirmDelete(_ game: Game, library: LibraryStore) -> PadMenu {
        let items = [
            PadMenuItem(title: "Delete".localized, systemImage: "trash", destructive: true) { library.delete(game) },
            PadMenuItem(title: "Keep".localized, systemImage: "xmark") {},
        ]
        return PadMenu(title: String(format: "Delete %@?".localized, game.displayTitle),
                       message: "The game's files are removed from this device.".localized, items: items)
    }
}
