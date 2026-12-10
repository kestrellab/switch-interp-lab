import AVFoundation
import Observation

/// Menu music and interface sounds, each with its own level.
/// The built-in tracks are synthesised (MenuMusicSynth): Glass, the original slow chord, live; the others as loops
/// written when chosen. The player can also import up to three songs of their own (UserMusicStore). Music is silent
/// while a game is on screen and while another app's music plays, and like every app sound it follows the Ring/Silent
/// switch (the session is `.ambient`).
@Observable
final class MenuAudio {
    var musicLevel: Double {
        didSet {
            UserDefaults.standard.set(musicLevel, forKey: "musicLevel")
            if musicLevel > 0 { UserDefaults.standard.set(musicLevel, forKey: Self.lastLevelKey) }
            updateMusic()
        }
    }

    var soundLevel: Double {
        didSet {
            UserDefaults.standard.set(soundLevel, forKey: "soundLevel")
            state.sound = Float(soundLevel)
        }
    }

    /// The chosen music: a `MenuTrack` raw value, or an imported song's `selectionID`.
    var track: String {
        didSet {
            UserDefaults.standard.set(track, forKey: Self.trackKey)
            loadTrack()
            updateMusic()
        }
    }

    /// Songs the player imported, in the order they were added.
    private(set) var userTracks: [UserMusicTrack]
    /// The imported song being previewed, if any.
    private(set) var previewing: UserMusicTrack.ID?
    /// True while another app's audio is playing (iOS's hint to keep background music quiet).
    private(set) var othersPlaying = false

    /// Music is on: the level is above zero. Turning it on again brings back the last level.
    var musicOn: Bool {
        get { musicLevel > 0 }
        set {
            if newValue {
                let last = UserDefaults.standard.object(forKey: Self.lastLevelKey) as? Double ?? 0.5
                musicLevel = max(last, 0.05)
            } else {
                musicLevel = 0
            }
        }
    }

    var builtInTrack: MenuTrack? { MenuTrack(rawValue: track) }

    var selectedUserTrack: UserMusicTrack? {
        userTracks.first { $0.selectionID == track }
    }

    enum Cue { case move, confirm, back }

    private static let trackKey = "menuMusic.track"
    private static let lastLevelKey = "menuMusic.lastLevel"

    /// Values the render callback reads. Plain values, written from the main thread.
    private final class RenderState {
        var music: Float = 0
        var sound: Float = 0
        var blipFrequency: Float = 0
        var blipRemaining = 0
        var blipLength = 1
        var time: Double = 0
        var blipPhase: Float = 0
        /// Glass: the live chord. Otherwise the loop below.
        var useChord = true
        /// A loop buffer `MenuMusicSynth.maxFrames` long, of which `loopCount` frames are the loop.
        var loop: UnsafeMutablePointer<Float>?
        var loopCount = 0
        var loopIndex = 0
    }

    @ObservationIgnored private let state = RenderState()
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var configured = false
    /// True while a game's player is on screen: menu music is silent and the engine stops when idle,
    /// so it doesn't synthesise a chord beside the game's audio for the whole session.
    @ObservationIgnored private var gamePlaying = false
    /// Bumped by every sound; an idle stop only runs if no newer sound followed it.
    @ObservationIgnored private var idleGeneration = 0
    /// Bumped each time a track is chosen, so a slow render for an earlier choice is dropped.
    @ObservationIgnored private var loadGeneration = 0
    /// The loop buffer replaced last time; freed at the next replacement, long after any render cycle used it.
    @ObservationIgnored private var retiredLoop: UnsafeMutablePointer<Float>?
    @ObservationIgnored private var userPlayer: UserMusicPlayer?
    @ObservationIgnored private var previewPlayer: AVAudioPlayer?
    @ObservationIgnored private var previewGeneration = 0
    @ObservationIgnored private var hintObserver: NSObjectProtocol?

    init() {
        let defaults = UserDefaults.standard
        musicLevel = defaults.object(forKey: "musicLevel") as? Double ?? 0
        soundLevel = defaults.object(forKey: "soundLevel") as? Double ?? 0.4
        track = defaults.string(forKey: Self.trackKey) ?? MenuTrack.glass.rawValue
        userTracks = UserMusicStore.load()
        state.sound = Float(soundLevel)
        // A song that was deleted outside the app: back to the default.
        if builtInTrack == nil && selectedUserTrack == nil { track = MenuTrack.glass.rawValue }
        othersPlaying = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
        hintObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.silenceSecondaryAudioHintNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.othersPlaying = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
            self.updateMusic()
        }
        loadTrack()
        state.music = synthAudible ? Float(musicLevel) : 0
    }

    func resumeIfWanted() {
        othersPlaying = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
        updateMusic()
    }

    func setGamePlaying(_ playing: Bool) {
        guard playing != gamePlaying else { return }
        gamePlaying = playing
        if playing {
            stopPreview()
            state.music = 0
            userPlayer?.pause()
            idleGeneration += 1
            if engine.isRunning { engine.pause() }
        } else {
            resumeIfWanted()
        }
    }

    func play(_ cue: Cue) {
        guard soundLevel > 0 else { return }
        startIfNeeded()
        let (frequency, milliseconds): (Float, Int) = switch cue {
        case .move: (880, 35)
        case .confirm: (1320, 90)
        case .back: (520, 70)
        }
        state.blipFrequency = frequency
        state.blipLength = max(1, 44_100 * milliseconds / 1000)
        state.blipPhase = 0
        state.blipRemaining = state.blipLength
        scheduleIdleStop()
    }

    // MARK: Music

    /// Music may sound now: it is on, no game is on screen, no other app is playing and no song is being previewed.
    private var musicAllowed: Bool {
        musicLevel > 0 && !gamePlaying && !othersPlaying && previewing == nil
    }

    /// The synthesised music sounds (a built-in track is chosen and music is allowed).
    private var synthAudible: Bool { musicAllowed && selectedUserTrack == nil }

    private func updateMusic() {
        state.music = synthAudible ? Float(musicLevel) : 0
        if musicAllowed, let song = selectedUserTrack {
            let url = UserMusicStore.url(for: song)
            if userPlayer?.url != url {
                userPlayer?.stop()
                userPlayer = UserMusicPlayer(url: url)
            }
            userPlayer?.volume = Float(musicLevel)
            userPlayer?.play()
        } else {
            userPlayer?.pause()
            if selectedUserTrack == nil, userPlayer != nil {
                userPlayer?.stop()
                userPlayer = nil
            }
        }
        if synthAudible { startIfNeeded() } else { scheduleIdleStop() }
    }

    /// Prepares the chosen built-in track: Glass at once, the others once their loop is written (a fraction of a second).
    private func loadTrack() {
        loadGeneration += 1
        guard let builtIn = builtInTrack else { return }
        guard builtIn != .glass else {
            state.useChord = true
            return
        }
        let generation = loadGeneration
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let samples = MenuMusicSynth.render(builtIn) else { return }
            let capacity = MenuMusicSynth.maxFrames
            let buffer = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
            buffer.initialize(repeating: 0, count: capacity)
            let count = min(samples.count, capacity)
            samples.withUnsafeBufferPointer { source in
                if let base = source.baseAddress { buffer.update(from: base, count: count) }
            }
            DispatchQueue.main.async {
                guard let self, generation == self.loadGeneration else {
                    buffer.deinitialize(count: capacity)
                    buffer.deallocate()
                    return
                }
                self.install(buffer, count: count)
            }
        }
    }

    /// Swaps in a new loop with the engine paused, so no render cycle is reading while it changes.
    private func install(_ buffer: UnsafeMutablePointer<Float>, count: Int) {
        let wasRunning = engine.isRunning
        if wasRunning { engine.pause() }
        if let retired = retiredLoop {
            retired.deinitialize(count: MenuMusicSynth.maxFrames)
            retired.deallocate()
        }
        retiredLoop = state.loop
        state.loopCount = 0
        state.loopIndex = 0
        state.loop = buffer
        state.loopCount = count
        state.useChord = false
        if wasRunning { try? engine.start() }
    }

    // MARK: Your music

    /// Copies a picked song in and chooses it. Returns a problem to show, or nil.
    @MainActor
    func importSong(_ url: URL) async -> String? {
        guard userTracks.count < UserMusicStore.limit else { return UserMusicStore.ImportError.full.localizedDescription }
        let result: Result<UserMusicTrack, Error> = await Task.detached(priority: .userInitiated) { () -> Result<UserMusicTrack, Error> in
            do { return .success(try UserMusicStore.importFile(url)) } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let song):
            userTracks.append(song)
            UserMusicStore.save(userTracks)
            track = song.selectionID
            return nil
        case .failure(let error):
            return error.localizedDescription
        }
    }

    func renameSong(_ id: UserMusicTrack.ID, to name: String) {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !trimmed.isEmpty, let index = userTracks.firstIndex(where: { $0.id == id }) else { return }
        userTracks[index].name = trimmed
        UserMusicStore.save(userTracks)
    }

    func deleteSong(_ id: UserMusicTrack.ID) {
        guard let index = userTracks.firstIndex(where: { $0.id == id }) else { return }
        if previewing == id { stopPreview() }
        let song = userTracks.remove(at: index)
        UserMusicStore.save(userTracks)
        if track == song.selectionID {
            userPlayer?.stop()
            userPlayer = nil
            track = MenuTrack.glass.rawValue
        }
        UserMusicStore.delete(song)
    }

    /// Plays the first 20 seconds of an imported song, with the menu music quiet meanwhile. Again stops it.
    func togglePreview(_ id: UserMusicTrack.ID) {
        if previewing == id {
            stopPreview()
            return
        }
        stopPreview()
        guard !gamePlaying, let song = userTracks.first(where: { $0.id == id }),
              let player = try? AVAudioPlayer(contentsOf: UserMusicStore.url(for: song)) else { return }
        previewing = id
        updateMusic()
        player.volume = Float(max(musicLevel, 0.5))
        player.play()
        previewPlayer = player
        previewGeneration += 1
        let generation = previewGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, generation == self.previewGeneration else { return }
            self.stopPreview()
        }
    }

    func stopPreview() {
        guard previewing != nil || previewPlayer != nil else { return }
        previewGeneration += 1
        previewPlayer?.stop()
        previewPlayer = nil
        previewing = nil
        updateMusic()
    }

    // MARK: Engine

    /// Without music the engine only renders silence between interface sounds. It used to keep running for
    /// the rest of the launch, beside a game's own audio, costing an audio thread on every render cycle.
    /// Stop it two seconds after the last sound; the next sound starts it again.
    private func scheduleIdleStop() {
        idleGeneration += 1
        let generation = idleGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, generation == self.idleGeneration, !self.synthAudible,
                  self.engine.isRunning else { return }
            self.engine.pause()
        }
    }

    private func startIfNeeded() {
        if configured {
            if !engine.isRunning { try? engine.start() }
            return
        }
        let sampleRate = 44_100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return }
        let state = state
        let capacity = MenuMusicSynth.maxFrames
        // Glass: an open A major ninth, each voice breathing at its own slow rate.
        let voices: [(frequency: Double, rate: Double)] = [
            (110.0, 0.050), (164.81, 0.071), (220.0, 0.043), (277.18, 0.093), (329.63, 0.061), (493.88, 0.117),
        ]

        let source = AVAudioSourceNode { _, _, frameCount, bufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            for frame in 0..<Int(frameCount) {
                var sample: Float = 0
                if state.music > 0 {
                    if state.useChord {
                        let t = state.time
                        var chord = 0.0
                        for voice in voices {
                            let swell = 0.5 + 0.5 * sin(2 * .pi * voice.rate * t)
                            chord += sin(2 * .pi * voice.frequency * t) * swell
                        }
                        sample += Float(chord) * 0.035 * state.music
                    } else if let loop = state.loop, state.loopCount > 0 {
                        // Every loop buffer is `capacity` long, so this index is in bounds whichever buffer it is.
                        if state.loopIndex >= state.loopCount || state.loopIndex >= capacity { state.loopIndex = 0 }
                        sample += loop[state.loopIndex] * state.music
                        state.loopIndex += 1
                    }
                }
                if state.blipRemaining > 0 {
                    let envelope = Float(state.blipRemaining) / Float(state.blipLength)
                    sample += sin(state.blipPhase) * envelope * envelope * 0.22 * state.sound
                    state.blipPhase += 2 * .pi * state.blipFrequency / Float(sampleRate)
                    state.blipRemaining -= 1
                }
                state.time += 1 / sampleRate
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = sample
                }
            }
            return noErr
        }

        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        configured = true
        try? engine.start()
    }
}
