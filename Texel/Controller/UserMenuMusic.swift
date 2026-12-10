import AVFoundation
import Foundation

/// A song the player imported for the menus. The file is copied into the app's own storage, so it keeps working when
/// the original is moved or deleted.
struct UserMusicTrack: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// The copy's file name inside `UserMusicStore.folder`.
    var file: String

    /// The value `MenuAudio.track` holds when this track is chosen.
    var selectionID: String { UserMusicStore.prefix + id.uuidString }
}

/// The imported menu music: at most `limit` tracks, kept in Application Support › MenuMusic with a small index.
enum UserMusicStore {
    static let limit = 3
    static let prefix = "user:"
    static let extensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aiff", "aif", "caf"]

    static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "MenuMusic", directoryHint: .isDirectory)
    }

    private static var indexURL: URL { folder.appending(path: "tracks.json") }

    static func load() -> [UserMusicTrack] {
        guard let data = try? Data(contentsOf: indexURL),
              let tracks = try? JSONDecoder().decode([UserMusicTrack].self, from: data) else { return [] }
        return tracks.filter { FileManager.default.fileExists(atPath: url(for: $0).path) }
    }

    static func save(_ tracks: [UserMusicTrack]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(tracks) { try? data.write(to: indexURL, options: .atomic) }
    }

    static func url(for track: UserMusicTrack) -> URL { folder.appending(path: track.file) }

    enum ImportError: LocalizedError {
        case full, unsupported(String), unreadable(String)
        var errorDescription: String? {
            switch self {
            case .full:
                return String(format: "You can keep up to %lld songs. Delete one first.".localized, UserMusicStore.limit)
            case .unsupported(let name):
                return String(format: "%@ isn't a song Kestrel Lab can play. Use MP3, M4A, AAC, WAV, AIFF or CAF.".localized, name)
            case .unreadable(let name):
                return String(format: "%@ couldn't be read. Songs with copy protection can't be used.".localized, name)
            }
        }
    }

    /// Copies a picked file in and checks it plays. Call off the main thread.
    static func importFile(_ picked: URL) throws -> UserMusicTrack {
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }
        let ext = picked.pathExtension.lowercased()
        guard extensions.contains(ext) else { throw ImportError.unsupported(picked.lastPathComponent) }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID()
        let destination = folder.appending(path: id.uuidString + "." + ext)
        try fm.copyItem(at: picked, to: destination)
        guard let player = try? AVAudioPlayer(contentsOf: destination), player.duration > 0.5 else {
            try? fm.removeItem(at: destination)
            throw ImportError.unreadable(picked.lastPathComponent)
        }
        let name = picked.deletingPathExtension().lastPathComponent
        return UserMusicTrack(id: id, name: name, file: destination.lastPathComponent)
    }

    static func delete(_ track: UserMusicTrack) {
        try? FileManager.default.removeItem(at: url(for: track))
    }
}

/// Plays one imported song on repeat. Near the end it starts the song again underneath and crossfades, so the loop
/// has no gap or click, whatever the file's own padding. Used from the main thread only.
final class UserMusicPlayer {
    let url: URL
    private var players: [AVAudioPlayer] = []
    private var active = 0
    private var crossing = false
    private var timer: Timer?
    private(set) var isPlaying = false
    var volume: Float = 0.5 {
        didSet { if !crossing, players.indices.contains(active) { players[active].volume = volume } }
    }

    init?(url: URL) {
        self.url = url
        guard let first = try? AVAudioPlayer(contentsOf: url), let second = try? AVAudioPlayer(contentsOf: url) else { return nil }
        first.prepareToPlay()
        second.prepareToPlay()
        players = [first, second]
    }

    /// The crossfade: two seconds, or a quarter of a short song.
    private var fade: TimeInterval { min(2, players[active].duration / 4) }

    func play() {
        guard !isPlaying else { return }
        isPlaying = true
        let player = players[active]
        player.volume = volume
        player.play()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        timer?.invalidate()
        timer = nil
        // A crossfade in progress ends on the new copy.
        if crossing {
            players[1 - active].stop()
            players[1 - active].currentTime = 0
            crossing = false
        }
        players[active].pause()
    }

    func stop() {
        pause()
        for player in players { player.stop() }
    }

    private func tick() {
        guard isPlaying, !crossing else { return }
        let current = players[active]
        let remaining = current.duration - current.currentTime
        guard remaining <= fade || !current.isPlaying else { return }
        let next = players[1 - active]
        let length = max(0.05, min(fade, remaining))
        next.currentTime = 0
        next.volume = 0
        next.play()
        next.setVolume(volume, fadeDuration: length)
        current.setVolume(0, fadeDuration: length)
        crossing = true
        let finished = active
        active = 1 - active
        DispatchQueue.main.asyncAfter(deadline: .now() + length + 0.05) { [weak self] in
            guard let self, self.crossing else { return }
            self.players[finished].stop()
            self.players[finished].currentTime = 0
            self.crossing = false
            self.players[self.active].volume = self.volume
        }
    }
}
