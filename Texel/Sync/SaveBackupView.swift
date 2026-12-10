import SwiftUI
import UniformTypeIdentifiers

/// Settings › Save backup: every save in one file, and restoring from one (SaveBackup).
struct SaveBackupView: View {
    @Environment(LibraryStore.self) private var library
    @AppStorage("saveBackup.includeStates") private var includeStates = false
    @State private var working = false
    @State private var latest: URL?
    @State private var backups: [URL] = []
    @State private var importing = false
    @State private var pendingRestore: URL?
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Toggle("Include save states", isOn: $includeStates)
                Button {
                    backUp()
                } label: {
                    HStack {
                        Label("Back up all saves", systemImage: "archivebox")
                        Spacer()
                        if working { ProgressView() }
                    }
                }
                .disabled(working)
                if let latest {
                    ShareLink(item: latest) { Label("Share " + latest.lastPathComponent, systemImage: "square.and.arrow.up") }
                }
            } footer: {
                Text("One ZIP file with the saves of every game and console, Switch included. Games, BIOS, firmware and keys are never in it. Backups are kept in the Files app under Kestrel Lab › Save Backups. Save states can make the file much larger.")
            }

            Section {
                Button {
                    importing = true
                } label: {
                    Label("Restore from a backup…", systemImage: "arrow.counterclockwise")
                }
                .disabled(working)
            } footer: {
                Text("Restoring replaces the same saves on this device. Your current saves are backed up first, as “Before restore”. Saves of games that aren't in your library are left out: add the game, then restore again.")
            }

            if !backups.isEmpty {
                Section("Backups on this device") {
                    ForEach(backups, id: \.self) { url in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(url.deletingPathExtension().lastPathComponent)
                                if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                                .buttonStyle(.borderless)
                        }
                        .swipeActions {
                            Button("Restore") { pendingRestore = url }.tint(.orange)
                            Button("Delete", role: .destructive) {
                                try? FileManager.default.removeItem(at: url)
                                reload()
                            }
                        }
                    }
                }
            }
        }
        .labelStyle(.tealIcon)
        .navigationTitle("Save backup")
        .onAppear(perform: reload)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
            if case .success(let url) = result { pendingRestore = url }
        }
        .confirmationDialog("Restore saves from this backup?", isPresented: Binding(get: { pendingRestore != nil },
                                                                                  set: { if !$0 { pendingRestore = nil } }),
                            titleVisibility: .visible) {
            Button("Restore", role: .destructive) {
                if let url = pendingRestore { restore(url) }
                pendingRestore = nil
            }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: {
            Text("Saves in the backup replace the same saves on this device. Your current saves are backed up first.")
        }
        .alert("Save backup", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func reload() { backups = SaveBackup.existing() }

    private func backUp() {
        working = true
        let games = library.games
        let states = includeStates
        Task.detached(priority: .userInitiated) {
            let outcome = Result { try SaveBackup.create(games: games, includeStates: states) }
            await MainActor.run {
                working = false
                switch outcome {
                case .success(let url): latest = url
                case .failure(let error): message = error.localizedDescription
                }
                reload()
            }
        }
    }

    private func restore(_ url: URL) {
        working = true
        let games = library.games
        Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let outcome = Result { try SaveBackup.restore(from: url, games: games) }
            await MainActor.run {
                working = false
                switch outcome {
                case .success(let result):
                    var text = result.files == 0
                        ? "Nothing in this backup matches the games in your library.".localized
                        : String(format: "Restored %lld files.".localized, result.files)
                    if !result.skippedGames.isEmpty {
                        text += "\n\n" + "Left out (not in your library): ".localized + result.skippedGames.joined(separator: ", ")
                    }
                    if result.skippedSwitchSaves > 0 {
                        text += "\n\n" + String(format: "Left out %lld Switch saves: start those games once on this device, then restore again.".localized,
                                                result.skippedSwitchSaves)
                    }
                    message = text
                case .failure(let error): message = error.localizedDescription
                }
                reload()
            }
        }
    }
}
