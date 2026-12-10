import SwiftUI

/// "Collections" in a game's long-press menu and on its page: a tick for each list the game is in, and a new list.
struct CollectionMenu: View {
    let game: Game
    /// Asks for a name for a new collection that will hold this game.
    let onNew: () -> Void
    @Environment(LibraryStore.self) private var library

    var body: some View {
        Menu {
            ForEach(library.collections) { collection in
                Button { library.toggle(game.id, in: collection.id) } label: {
                    if collection.gameIDs.contains(game.id) {
                        Label(collection.name, systemImage: "checkmark")
                    } else {
                        Text(collection.name)
                    }
                }
            }
            if !library.collections.isEmpty { Divider() }
            Button(action: onNew) { Label("New collection…", systemImage: "plus") }
        } label: {
            Label("Collections", systemImage: "rectangle.stack")
        }
    }
}

/// A name being asked for: a new collection (optionally with a game in it) or a new name for one.
enum CollectionNameRequest: Identifiable {
    case create(adding: Game.ID?)
    case rename(GameCollection.ID)

    var id: String {
        switch self {
        case .create(let game): "create-" + (game?.uuidString ?? "")
        case .rename(let id): "rename-" + id.uuidString
        }
    }
}

extension View {
    /// The alert that names a new collection or renames one.
    func collectionNamePrompt(_ request: Binding<CollectionNameRequest?>, created: @escaping (GameCollection.ID) -> Void = { _ in }) -> some View {
        modifier(CollectionNamePrompt(request: request, created: created))
    }
}

private struct CollectionNamePrompt: ViewModifier {
    @Binding var request: CollectionNameRequest?
    let created: (GameCollection.ID) -> Void
    @Environment(LibraryStore.self) private var library
    @State private var name = ""

    private var isRename: Bool { if case .rename = request { true } else { false } }

    func body(content: Content) -> some View {
        content
            .alert(isRename ? "Rename collection" : "New collection", isPresented: Binding(
                get: { request != nil }, set: { if !$0 { request = nil } })) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) { request = nil }
                Button(isRename ? "Rename" : "Create") {
                    switch request {
                    case .create(let game):
                        if let id = library.createCollection(named: name, with: game) { created(id) }
                    case .rename(let id):
                        library.renameCollection(id, to: name)
                    case nil:
                        break
                    }
                    request = nil
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .onChange(of: request?.id) {
                if case .rename(let id) = request { name = library.collections.first { $0.id == id }?.name ?? "" } else { name = "" }
            }
    }
}

extension View {
    /// The alert that gives a game the player's own name (`Game.customTitle`). Set `game` to show it.
    func gameRenamePrompt(_ game: Binding<Game?>) -> some View {
        modifier(GameRenamePrompt(game: game))
    }
}

private struct GameRenamePrompt: ViewModifier {
    @Binding var game: Game?
    @Environment(LibraryStore.self) private var library
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert("Rename game", isPresented: Binding(get: { game != nil }, set: { if !$0 { game = nil } })) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) { game = nil }
                if game?.customTitle != nil {
                    Button("Use the original name") {
                        if let game { library.rename(game, to: "") }
                        game = nil
                    }
                }
                Button("Rename") {
                    if let game { library.rename(game, to: name) }
                    game = nil
                }
            } message: {
                Text("Your name shows in the library, search and the game menu. Cover art, manuals and saves still go by the game's file, \(game?.title ?? "").")
            }
            .onChange(of: game?.id) { name = game?.displayTitle ?? "" }
    }
}

/// Edits a game's release year, genre and number of players. Empty fields are cleared.
struct GameFactsEditor: View {
    let game: Game
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var year = ""
    @State private var genre = ""
    @State private var players = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Release year", text: $year)
                        .keyboardType(.numberPad)
                    TextField("Genre", text: $genre)
                        .textInputAutocapitalization(.words)
                    Stepper(value: $players, in: 0...16) {
                        LabeledContent("Players", value: players == 0 ? "Not set".localized : "\(players)")
                    }
                    .padStepper("players", value: $players, in: 0...16)
                } footer: {
                    Text("Filled in from the libretro database when the game is recognised. Your changes are kept.")
                }
                let genres = library.genresInLibrary.filter { $0 != genre }
                if !genres.isEmpty {
                    Section("Genres in your library") {
                        ForEach(genres, id: \.self) { item in
                            Button(item) { genre = item }
                                .padRow("genre-\(item)") { genre = item }
                        }
                    }
                }
            }
            .labelStyle(.tealIcon)
            .navigationTitle(game.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .padFocusable("save", cornerRadius: 10) { save() }
                }
            }
            // Players and the genre list work with a controller (left / right, A); the text fields need a keyboard.
            // B cancels.
            .padFocusScope("game-facts", initial: "players", back: { dismiss() })
            .onAppear {
                year = game.releaseYear.map(String.init) ?? ""
                genre = game.genre ?? ""
                players = game.players ?? 0
            }
        }
    }

    private func save() {
        let value = Int(year.trimmingCharacters(in: .whitespaces)).flatMap { (1950...2100).contains($0) ? $0 : nil }
        library.setFacts(year: value, genre: genre, players: players == 0 ? nil : players, for: game)
        dismiss()
    }
}
