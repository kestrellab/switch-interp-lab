import Foundation

/// A list of games the player made ("Couch co-op", "Finish this year"). Stored on this device in collections.json,
/// beside the library index; a game can be in any number of them.
struct GameCollection: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var gameIDs: [UUID]
    var createdAt = Date()
}

/// How the library grid is ordered.
enum LibrarySort: String, CaseIterable, Identifiable {
    case title, recentlyPlayed, playtime, releaseYear, recentlyAdded

    var id: String { rawValue }

    var label: String {
        switch self {
        case .title: "Title"
        case .recentlyPlayed: "Recently played"
        case .playtime: "Most played"
        case .releaseYear: "Release year"
        case .recentlyAdded: "Recently added"
        }
    }

    var symbol: String {
        switch self {
        case .title: "textformat"
        case .recentlyPlayed: "clock"
        case .playtime: "hourglass"
        case .releaseYear: "calendar"
        case .recentlyAdded: "tray.and.arrow.down"
        }
    }

    /// Games without the value (never played, no year) go last; ties fall back to the title.
    func orders(_ left: Game, before right: Game) -> Bool {
        func byTitle() -> Bool { left.displayTitle.localizedCaseInsensitiveCompare(right.displayTitle) == .orderedAscending }
        switch self {
        case .title:
            return byTitle()
        case .recentlyPlayed:
            let l = left.lastPlayedAt ?? .distantPast, r = right.lastPlayedAt ?? .distantPast
            return l != r ? l > r : byTitle()
        case .playtime:
            let l = left.totalPlaySeconds, r = right.totalPlaySeconds
            return l != r ? l > r : byTitle()
        case .releaseYear:
            // Newest first.
            let l = left.releaseYear ?? Int.min, r = right.releaseYear ?? Int.min
            return l != r ? l > r : byTitle()
        case .recentlyAdded:
            return left.addedAt != right.addedAt ? left.addedAt > right.addedAt : byTitle()
        }
    }
}

/// The library grid's filters besides console and search. Nil means any.
struct LibraryFilter: Equatable {
    var collection: GameCollection.ID?
    var genre: String?
    /// At least this many players.
    var minPlayers: Int?
    /// 1990 means 1990–1999.
    var decade: Int?
    var favoritesOnly = false

    /// Whether anything besides the collection narrows the grid (the filter button shows it).
    var isNarrowing: Bool { genre != nil || minPlayers != nil || decade != nil || favoritesOnly }

    func matches(_ game: Game) -> Bool {
        if favoritesOnly, !game.isFavorite { return false }
        if let genre, game.genre != genre { return false }
        if let minPlayers, (game.players ?? 0) < minPlayers { return false }
        if let decade, (game.releaseYear.map { $0 / 10 * 10 }) != decade { return false }
        return true
    }
}
