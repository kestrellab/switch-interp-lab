import SwiftUI
import UniformTypeIdentifiers

/// Settings › Menu music: on or off, how loud, and which music: a built-in track or one of the player's own songs.
struct MenuMusicSettingsView: View {
    @Environment(MenuAudio.self) private var audio
    @State private var importing = false
    @State private var problem: String?
    @State private var renaming: UserMusicTrack?
    @State private var newName = ""

    private static let songTypes: [UTType] = {
        var types: [UTType] = [.mp3, .mpeg4Audio, .wav, .aiff]
        for ext in ["m4a", "aac", "caf", "aif"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) }
        }
        return types
    }()

    var body: some View {
        Form {
            Section {
                Toggle("Menu music", isOn: Binding(get: { audio.musicOn }, set: { audio.musicOn = $0 }))
                    .accessibilityIdentifier("menuMusic.on")
                if audio.musicOn {
                    HStack(spacing: 12) {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: Binding(get: { audio.musicLevel }, set: { audio.musicLevel = max($0, 0.02) }), in: 0.02...1)
                            .accessibilityLabel("Music volume")
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Plays in the menus only: it stops when a game starts, stays quiet while music from another app plays, and follows the Ring/Silent switch.")
            }

            Section {
                ForEach(MenuTrack.allCases) { item in
                    Button { audio.track = item.rawValue } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.symbol)
                                .frame(width: 28)
                                .foregroundStyle(Theme.v)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title.localized).foregroundStyle(.primary)
                                Text(item.summary.localized).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if audio.track == item.rawValue {
                                Image(systemName: "checkmark").foregroundStyle(Theme.v)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(audio.track == item.rawValue ? .isSelected : [])
                }
            } header: {
                Text("Built-in")
            } footer: {
                Text("Made by Kestrel Lab as it plays, so they take no space. Glass is the original.")
            }

            Section {
                ForEach(audio.userTracks) { song in
                    songRow(song)
                }
                Button {
                    importing = true
                } label: {
                    Label("Add a song…", systemImage: "plus")
                }
                .disabled(audio.userTracks.count >= UserMusicStore.limit)
            } header: {
                Text("Your music")
            } footer: {
                Text(String(format: "Up to %lld songs from Files: MP3, M4A, AAC, WAV, AIFF or CAF. Each is copied into Kestrel Lab, so it keeps working if the original moves, and repeats with a short crossfade. Press and hold a song to rename or delete it.".localized, UserMusicStore.limit))
            }
        }
        .navigationTitle("Menu music")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.v)
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.songTypes, allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            Task { problem = await audio.importSong(url) }
        }
        .alert("Couldn't add the song", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
        .alert("Rename song", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                if let song = renaming { audio.renameSong(song.id, to: newName) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .onDisappear { audio.stopPreview() }
    }

    private func songRow(_ song: UserMusicTrack) -> some View {
        let selected = audio.track == song.selectionID
        let previewing = audio.previewing == song.id
        return HStack(spacing: 12) {
            Button { audio.togglePreview(song.id) } label: {
                Image(systemName: previewing ? "stop.circle.fill" : "play.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.v)
                    .frame(width: 28)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(previewing ? "Stop preview" : "Preview")
            Button { audio.track = song.selectionID } label: {
                HStack {
                    Text(verbatim: song.name).foregroundStyle(.primary).lineLimit(1)
                    Spacer()
                    if selected { Image(systemName: "checkmark").foregroundStyle(Theme.v) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .contextMenu {
            Button {
                newName = song.name
                renaming = song
            } label: { Label("Rename", systemImage: "pencil") }
            Button(role: .destructive) { audio.deleteSong(song.id) } label: { Label("Delete", systemImage: "trash") }
        }
        .swipeActions {
            Button(role: .destructive) { audio.deleteSong(song.id) } label: { Label("Delete", systemImage: "trash") }
            Button {
                newName = song.name
                renaming = song
            } label: { Label("Rename", systemImage: "pencil") }
        }
    }
}
