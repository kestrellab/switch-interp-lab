import SwiftUI

/// Add games › Google Drive: connect, browse, tick folders or games, scan, tick the games found, then download them;
/// the downloads go on to Add games' review like picked files.
struct GoogleDriveGamesView: View {
    let onDownloaded: ([URL]) -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var connected = GoogleDriveGames.connected
    @State private var path: [(id: String, name: String)] = [(GoogleDriveGames.myDrive, "My Drive")]
    @State private var items: [GoogleDriveGames.Item] = []
    @State private var ticked: [String: GoogleDriveGames.Item] = [:]
    @State private var found: [GoogleDriveGames.Found]?
    @State private var picked = Set<String>()
    @State private var status: String?
    @State private var busy = false
    @State private var work: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                if let status { Section { Text(status).font(.footnote).foregroundStyle(.secondary) } }
                if !GoogleDriveGames.configured {
                    Text("Google Drive isn't set up in this build yet: it needs Kestrel Lab's Google client ID.").foregroundStyle(.secondary)
                } else if !connected {
                    Section {
                        Text("Connect your Google account to add games straight from Google Drive. Kestrel Lab asks only to read your Drive, and downloads only the games you pick.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Connect Google Drive") { connect() }.disabled(busy)
                    }
                } else if let found {
                    foundList(found)
                } else {
                    browser
                }
            }
            .navigationTitle("Google Drive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { work?.cancel(); dismiss() } }
                if connected && found == nil && GoogleDriveGames.configured {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(ticked.isEmpty ? "Scan" : String(format: "Scan %d".localized, ticked.count)) { scan() }.disabled(busy)
                    }
                }
            }
            .overlay { if busy { ProgressView().controlSize(.large) } }
            .task { if connected && found == nil { load() } }
        }
    }

    // MARK: Browsing

    @ViewBuilder private var browser: some View {
        Section {
            Picker("Place", selection: Binding(get: { path.first?.id ?? GoogleDriveGames.myDrive }, set: { open($0, $0 == GoogleDriveGames.myDrive ? "My Drive" : "Shared with me", root: true) })) {
                Text("My Drive").tag(GoogleDriveGames.myDrive)
                Text("Shared with me").tag(GoogleDriveGames.sharedWithMe)
            }
            .pickerStyle(.segmented)
            if path.count > 1 {
                Button { path.removeLast(); load() } label: { Label("Back to \(path[path.count - 2].name)", systemImage: "chevron.left") }
            }
        } footer: {
            Text("Tick folders or games, then Scan. Tap a folder's name to open it. Nothing ticked scans the folder that's open.")
        }
        Section(path.map(\.name).joined(separator: " › ")) {
            let shown = items.filter { $0.isFolder || GoogleDriveGames.isGame($0.name) }
            if shown.isEmpty && !busy { Text("No folders or games here.").foregroundStyle(.secondary) }
            ForEach(shown) { item in
                HStack {
                    Button { if ticked[item.id] == nil { ticked[item.id] = item } else { ticked[item.id] = nil } } label: {
                        Image(systemName: ticked[item.id] == nil ? "circle" : "checkmark.circle.fill").font(.title3)
                    }
                    .buttonStyle(.plain)
                    Button { if item.isFolder { open(item.id, item.name, root: false) } } label: {
                        HStack {
                            Label(item.name, systemImage: item.isFolder ? "folder" : "gamecontroller").lineLimit(1)
                            Spacer()
                            Text(item.isFolder ? "" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                                .font(.footnote).foregroundStyle(.secondary)
                            if item.isFolder { Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary) }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        Section { Button("Disconnect Google Drive", role: .destructive) { GoogleDriveGames.disconnect(); connected = false; ticked = [:] } }
    }

    private func open(_ id: String, _ name: String, root: Bool) {
        if root { path = [] }
        path.append((id, name))
        load()
    }

    private func load() {
        work?.cancel()
        work = Task {
            busy = true
            defer { busy = false }
            do { items = try await GoogleDriveGames.list(path.last!.id); status = nil }
            catch is CancellationError {}
            catch { status = error.localizedDescription; connected = GoogleDriveGames.connected }
        }
    }

    private func connect() {
        Task {
            busy = true
            defer { busy = false }
            do { try await GoogleDriveGames.connect(); connected = true; status = nil; load() }
            catch is CancellationError {}
            catch { status = error.localizedDescription }
        }
    }

    // MARK: Scanning and downloading

    private func scan() {
        let chosen = ticked.isEmpty ? [GoogleDriveGames.Item(id: path.last!.id, name: path.last!.name, isFolder: true, size: 0)] : Array(ticked.values)
        work?.cancel()
        work = Task {
            busy = true
            defer { busy = false }
            do {
                let games = try await GoogleDriveGames.scan(chosen) { status = $0 }
                let have = Set(library.games.map { ($0.originalName ?? $0.fileName).lowercased() })
                picked = Set(games.filter { !have.contains($0.file.name.lowercased()) }.map(\.id))
                found = games
                status = games.isEmpty ? "No games in what you chose.".localized
                    : String(format: "%d games found. Games already in your library start unticked.".localized, games.count)
            } catch is CancellationError {} catch { status = error.localizedDescription }
        }
    }

    @ViewBuilder private func foundList(_ games: [GoogleDriveGames.Found]) -> some View {
        let chosen = games.filter { picked.contains($0.id) }
        Section {
            Button("Back to Drive") { found = nil; load() }
            if !games.isEmpty {
                Button(chosen.count == games.count ? "Untick all" : "Tick all") {
                    picked = chosen.count == games.count ? [] : Set(games.map(\.id))
                }
            }
            if !chosen.isEmpty {
                Button(String(format: "Download %d (%@)".localized, chosen.count,
                              ByteCountFormatter.string(fromByteCount: chosen.reduce(0) { $0 + $1.size }, countStyle: .file))) { download(chosen) }
                    .disabled(busy).bold()
            }
        }
        Section {
            ForEach(games) { game in
                Button { if picked.contains(game.id) { picked.remove(game.id) } else { picked.insert(game.id) } } label: {
                    HStack {
                        Image(systemName: picked.contains(game.id) ? "checkmark.circle.fill" : "circle").font(.title3)
                        VStack(alignment: .leading) {
                            Text((game.file.name as NSString).deletingPathExtension).lineLimit(1)
                            Text("\(ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file)) · \(game.folder)")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func download(_ games: [GoogleDriveGames.Found]) {
        work?.cancel()
        work = Task {
            busy = true
            defer { busy = false }
            var urls: [URL] = []
            for (index, game) in games.enumerated() {
                if Task.isCancelled { break }
                status = String(format: "Downloading %@ (%d of %d)…".localized, game.file.name, index + 1, games.count)
                do { urls.append(try await GoogleDriveGames.download(game)) }
                catch is CancellationError { break }
                catch { status = error.localizedDescription }
            }
            guard !urls.isEmpty else { return }
            onDownloaded(urls)
            dismiss()
        }
    }
}
