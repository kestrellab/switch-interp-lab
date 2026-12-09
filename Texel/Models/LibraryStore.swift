import Foundation
import Observation

/// The game library: a JSON index in Application Support plus one folder per game in Documents/.Library (hidden in
/// Files; Documents/Games shows the same files by console, see `GamesFolder`).
@Observable
final class LibraryStore {
    private(set) var games: [Game] = []

    @ObservationIgnored private let fm = FileManager.default
    @ObservationIgnored private let documents: URL
    @ObservationIgnored private let support: URL
    @ObservationIgnored private var requestedGridArt: Set<Game.ID> = []
    @ObservationIgnored private var pendingGridArt: [Game.ID] = []

    var gamesDirectory: URL {
        let url = documents.appendingPathComponent(".Library", isDirectory: true)
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private var indexURL: URL {
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appendingPathComponent("library.json")
    }

    init(documents: URL = LibraryStore.defaultDocuments, support: URL = LibraryStore.defaultSupport) {
        self.documents = documents
        self.support = support
        // Libraries from before the Games folder kept one folder per game in Documents/Games, which Files showed as
        // a list of codes. They move (a rename, no copying) to the hidden .Library; Games is then rebuilt by console.
        let old = documents.appendingPathComponent("Games", isDirectory: true)
        let new = documents.appendingPathComponent(".Library", isDirectory: true)
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) { try? fm.moveItem(at: old, to: new) }
        load()
        #if DEBUG
        if ScreenshotMode.isOn { ScreenshotMode.seed(self) }
        #endif
        if ProcessInfo.processInfo.arguments.contains("-seedDemoLibrary"), games.isEmpty {
            seedDemo()
        }
    }

    /// The player's library, or in screenshot mode (debug builds) a separate one that leaves theirs alone.
    static var defaultDocuments: URL {
        #if DEBUG
        if ScreenshotMode.isOn { return ScreenshotMode.documents }
        #endif
        return .documentsDirectory
    }

    static var defaultSupport: URL {
        #if DEBUG
        if ScreenshotMode.isOn { return ScreenshotMode.support }
        #endif
        return .applicationSupportDirectory
    }

    // MARK: Queries

    var systemsInLibrary: [GameSystem] {
        let present = Set(games.map(\.system))
        return GameSystem.tabOrder.filter(present.contains)
    }

    /// Play history leads the shelf. Unplayed favorites and recent imports fill any open places.
    func quickPlayGames(in system: GameSystem? = nil) -> [Game] {
        let ranked = games.filter { system == nil || $0.system == system }.sorted { left, right in
            if left.lastPlayedAt != right.lastPlayedAt {
                return (left.lastPlayedAt ?? .distantPast) > (right.lastPlayedAt ?? .distantPast)
            }
            if left.lastPlayedAt == nil, left.isFavorite != right.isFavorite { return left.isFavorite }
            if left.addedAt != right.addedAt { return left.addedAt > right.addedAt }
            return left.title.localizedStandardCompare(right.title) == .orderedAscending
        }
        return Array(ranked.prefix(6))
    }

    func games(in system: GameSystem?, matching query: String = "") -> [Game] {
        games
            .filter { system == nil || $0.system == system }
            .filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func fileURL(for game: Game) -> URL {
        gamesDirectory.appendingPathComponent(game.folder, isDirectory: true).appendingPathComponent(game.fileName)
    }

    // MARK: Mutations

    func add(_ new: [Game]) {
        games.append(contentsOf: new)
        save()
        NotificationCenter.default.post(name: .texelLibraryContentsChanged, object: self)
    }

    /// Publish the library entry only after the complete ROM folder has arrived.
    @MainActor
    func installSyncedGame(_ entry: SyncedGame, from staging: URL, reusing previousID: UUID?) throws -> Game {
        guard let system = GameSystem(rawValue: entry.system) else { throw SyncProblem("Update Kestrel Lab to open this console's games.") }
        let primary = staging.appendingPathComponent(entry.launch)
        if DiscFiles.isDescriptor(primary) { _ = try DiscFiles.companions(of: primary) }
        let size = entry.files.values.reduce(Int64(0)) { $0 + $1.size }
        var game = Game(title: entry.title, system: system, folder: UUID().uuidString, fileName: entry.launch, sizeBytes: size)
        game.syncCopyID = entry.copyID
        if let previousID, !games.contains(where: { $0.id == previousID }) { game.id = previousID }
        let destination = gamesDirectory.appendingPathComponent(game.folder, isDirectory: true)
        try fm.moveItem(at: staging, to: destination)
        do {
            try writeIndex(games + [game])
            games.append(game)
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
        return game
    }

    @MainActor
    func markSyncCopy(_ copyID: UUID, for id: UUID) throws {
        guard let index = games.firstIndex(where: { $0.id == id }) else { throw CancellationError() }
        var updated = games
        updated[index].syncCopyID = copyID
        try writeIndex(updated)
        games = updated
    }

    func delete(_ game: Game) {
        CoverFiles.removeAll(for: game.id)
        if !game.isDemo {
            try? fm.removeItem(at: gamesDirectory.appendingPathComponent(game.folder, isDirectory: true))
        }
        games.removeAll { $0.id == game.id }
        save()
        NotificationCenter.default.post(name: .texelLibraryContentsChanged, object: self)
    }

    /// Games that earlier builds filed under a console by guesswork although their file is one ROM chip of an arcade
    /// board (an arcade ZIP that was unpacked file by file): no console header, and a chip-style name or the checksum of
    /// a known arcade ROM. Reads at most 4 MB per suspect file. Call off the main thread.
    static func suspectedArcadeChips(in games: [Game], fileURL: (Game) -> URL) -> [Game] {
        games.filter { game in
            guard !game.isDemo, game.system != .arcade, !game.system.isComputer, !game.system.isEngine else { return false }
            let file = fileURL(game)
            guard ["bin", "rom", ""].contains(file.pathExtension.lowercased()) || RomIdentifier.looksLikeROMChip(file),
                  RomIdentifier.identify(file)?.isGuess != false else { return false }
            if RomIdentifier.looksLikeROMChip(file) { return true }
            guard game.sizeBytes <= 4 << 20, let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
            return ArcadeSets.isArcadeROM(data.withUnsafeBytes { CRC32.checksum($0) })
        }
    }

    func toggleFavorite(_ game: Game) {
        update(game) { $0.isFavorite.toggle() }
    }

    /// Points a game at another file in its folder, e.g. the decrypted .cxi a .cia became (`N3DSDecryption`).
    func replaceLaunchFile(of game: Game, with fileName: String) {
        update(game) { entry in
            entry.fileName = fileName
            let url = gamesDirectory.appendingPathComponent(entry.folder, isDirectory: true).appendingPathComponent(fileName)
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize { entry.sizeBytes = Int64(size) }
        }
        NotificationCenter.default.post(name: .texelLibraryContentsChanged, object: self)
    }

    func markPlayed(_ game: Game) {
        update(game) { $0.lastPlayedAt = Date() }
    }

    /// Stores JPEG data as one kind of artwork for a game. `custom` marks it as the player's own choice.
    @discardableResult
    func setArt(_ data: Data, kind: ArtKind, for id: Game.ID, custom: Bool = false) -> Bool {
        guard let index = games.firstIndex(where: { $0.id == id }) else { return false }
        do {
            try data.write(to: CoverFiles.url(for: id, kind: kind), options: .atomic)
            games[index].coverUpdatedAt = Date()
            var chosen = games[index].customArt ?? []
            if custom { chosen.insert(kind.rawValue) } else { chosen.remove(kind.rawValue) }
            games[index].customArt = chosen.isEmpty ? nil : chosen
            save()
            return true
        } catch { return false }
    }

    func removeArt(for game: Game) {
        CoverFiles.removeAll(for: game.id)
        update(game) {
            $0.coverUpdatedAt = nil
            $0.customArt = nil
        }
    }

    /// Fetches every kind of artwork for one game. Returns how many kinds were found.
    @MainActor
    @discardableResult
    func fetchArt(for game: Game) async -> Int {
        let art = await CoverArt.shared.fetchAll(
            originalName: game.originalName ?? game.title, title: game.title, system: game.system)
        for (kind, data) in art { setArt(data, kind: kind, for: game.id) }
        let own = packageArt(for: game).filter { art[$0.key] == nil && !CoverFiles.has($0.key, for: game.id) }
        for (kind, data) in own { setArt(data, kind: kind, for: game.id) }
        return art.count + own.count
    }

    enum ResetOutcome { case found(Int), noneFound, unreachable(String) }

    /// Forgets the player's own artwork choices and replaces every kind with what the catalogs offer automatically
    /// (box scan, wide, portrait and banner). Kinds the catalogs don't have are left empty and fall back as usual.
    /// When the sources can't be reached nothing is removed.
    @MainActor
    func resetArt(for entry: Game) async -> ResetOutcome {
        guard let game = games.first(where: { $0.id == entry.id }) else { return .noneFound }
        let probe = ArtProbe()
        let art = await CoverArt.$probe.withValue(probe) {
            await CoverArt.shared.fetchAll(originalName: game.originalName ?? game.title, title: game.title, system: game.system)
        }
        let problems = probe.problems
        if art.isEmpty, !problems.isEmpty {
            return .unreachable(problems.map(\.rawValue).sorted().joined(separator: " and "))
        }
        guard let current = games.first(where: { $0.id == game.id }) else { return .noneFound }
        CoverFiles.removeAll(for: game.id)
        update(current) {
            $0.coverUpdatedAt = nil
            $0.customArt = nil
        }
        var found = art
        for (kind, data) in packageArt(for: game) where found[kind] == nil { found[kind] = data }
        for (kind, data) in found { setArt(data, kind: kind, for: game.id) }
        return found.isEmpty ? .noneFound : .found(found.count)
    }

    /// Artwork inside the game's own files, used for the kinds no catalog has: a Vita game's icon and LiveArea
    /// background. Box scans for most Vita games aren't in any database.
    func packageArt(for game: Game) -> [ArtKind: Data] {
        guard game.system == .vita, !game.isDemo, !ScreenshotMode.isOn else { return [:] }
        return VitaContent.packageArt(for: fileURL(for: game))
    }

    /// Visible mixed-library tiles share one serial queue. A missing catalog match is tried once per session.
    @MainActor
    func prepareGridArt(for game: Game, preferring kind: ArtKind) {
        guard kind == .wide || kind == .portrait, !game.isDemo, game.coverUpdatedAt != nil,
              !requestedGridArt.contains(game.id), !CoverFiles.has(kind, for: game.id),
              SteamGridDB.key != nil else { return }
        requestedGridArt.insert(game.id)
        pendingGridArt.append(game.id)
        guard pendingGridArt.count == 1 else { return }
        Task {
            while let id = pendingGridArt.first {
                if let current = games.first(where: { $0.id == id }), current.coverUpdatedAt != nil {
                    _ = await fetchMissingArt(for: current, kinds: [.wide, .portrait])
                }
                pendingGridArt.removeFirst()
            }
        }
    }

    @MainActor
    @discardableResult
    func fetchMissingArt(for entry: Game, kinds: Set<ArtKind> = Set(ArtKind.allCases)) async -> Int {
        guard let game = games.first(where: { $0.id == entry.id }) else { return 0 }
        let missing = kinds.filter { !CoverFiles.has($0, for: game.id) }
        guard !missing.isEmpty else { return 0 }
        let art = await CoverArt.shared.fetchAll(originalName: game.originalName ?? game.title,
                                                title: game.title, system: game.system, kinds: missing)
        return applyFetched(art, to: game, kinds: missing, replacing: false)
    }

    /// Saves fetched artwork for a game if it is still the same game (a picker edit, removal or reclassification can
    /// happen while requests are in flight). With `replacing`, existing automatic art is overwritten; the player's own
    /// choices never are. Returns how many kinds were added.
    @MainActor
    private func applyFetched(_ art: [ArtKind: Data], to game: Game, kinds: Set<ArtKind>, replacing: Bool) -> Int {
        guard let current = games.first(where: { $0.id == game.id }),
              current.title == game.title, current.system == game.system,
              game.coverUpdatedAt == nil || current.coverUpdatedAt != nil else { return 0 }
        let custom = current.customArt ?? []
        func open(_ kind: ArtKind) -> Bool {
            !custom.contains(kind.rawValue) && (replacing || !CoverFiles.has(kind, for: game.id))
        }
        var additions = art.filter { kinds.contains($0.key) && open($0.key) }
        for (kind, data) in packageArt(for: game) where kinds.contains(kind) && additions[kind] == nil
            && !CoverFiles.has(kind, for: game.id) && open(kind) {
            additions[kind] = data
        }
        for (kind, data) in additions { setArt(data, kind: kind, for: game.id) }
        return additions.count
    }

    // MARK: Artwork for the whole library

    enum ArtBatchMode {
        /// Games missing a box scan, wide or portrait art. Banners only come with "Fetch all", since most older
        /// games have none and would be searched again every time.
        case missing
        /// Every game, every kind the player didn't choose themselves.
        case all
    }

    struct ArtProgress: Equatable {
        var done: Int
        var total: Int
    }

    /// The running library-wide artwork search, shown in Settings with a Stop button.
    private(set) var artProgress: ArtProgress?
    /// The last search's result line, such as "Found art for 9 games; 3 not found".
    private(set) var artReport: String?
    @ObservationIgnored private var artTask: Task<Void, Never>?

    /// Each game gets this long before its lookup is abandoned and counted as not checked.
    static let artTimeLimit: Double = 15
    /// Games looked up at the same time.
    static let artConcurrency = 4

    /// Fetches artwork again for every game (the `-refreshArt` launch argument). Returns the result line.
    @MainActor
    @discardableResult
    func refreshAllArt() async -> String {
        await runArtBatch(.all)
    }

    @MainActor
    func startArtBatch(_ mode: ArtBatchMode) {
        guard artTask == nil else { return }
        artReport = nil
        artProgress = ArtProgress(done: 0, total: 0)
        artTask = Task { @MainActor in
            defer {
                artProgress = nil
                artTask = nil
            }
            artReport = await runArtBatch(mode)
        }
    }

    @MainActor
    func cancelArtBatch() {
        artTask?.cancel()
    }

    private struct ArtJob: Sendable {
        let game: Game
        let kinds: Set<ArtKind>
    }

    private struct ArtOutcome: Sendable {
        let job: ArtJob
        let art: [ArtKind: Data]
        let timedOut: Bool
        let problems: Set<ArtProbe.Source>
    }

    /// Looks games up four at a time, each with a time limit, and returns a line describing the result.
    @MainActor
    private func runArtBatch(_ mode: ArtBatchMode) async -> String {
        let jobs: [ArtJob] = games.filter { !$0.isDemo }.compactMap { game in
            let custom = game.customArt ?? []
            switch mode {
            case .missing:
                let kinds = Set<ArtKind>([.box, .wide, .portrait]).filter { !CoverFiles.has($0, for: game.id) }
                return kinds.isEmpty ? nil : ArtJob(game: game, kinds: kinds)
            case .all:
                let kinds = Set(ArtKind.allCases).filter { !custom.contains($0.rawValue) }
                return kinds.isEmpty ? nil : ArtJob(game: game, kinds: kinds)
            }
        }
        guard !jobs.isEmpty else {
            return mode == .missing ? "Every game already has its artwork." : "No games to look up."
        }
        artProgress = ArtProgress(done: 0, total: jobs.count)

        var found = 0, notFound = 0, unchecked = 0
        var problems: Set<ArtProbe.Source> = []
        await withTaskGroup(of: ArtOutcome.self) { group in
            var next = 0
            func lookUp(_ job: ArtJob) -> @Sendable () async -> ArtOutcome {
                {
                    let probe = ArtProbe()
                    let art = await CoverArt.$probe.withValue(probe) {
                        await CoverArt.withTimeout(LibraryStore.artTimeLimit) {
                            await CoverArt.shared.fetchAll(originalName: job.game.originalName ?? job.game.title,
                                                           title: job.game.title, system: job.game.system, kinds: job.kinds)
                        }
                    }
                    return ArtOutcome(job: job, art: art ?? [:], timedOut: art == nil, problems: probe.problems)
                }
            }
            while next < min(jobs.count, Self.artConcurrency) {
                group.addTask(operation: lookUp(jobs[next]))
                next += 1
            }
            while let outcome = await group.next() {
                // After Stop the remaining lookups end early; they aren't counted.
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                let added = applyFetched(outcome.art, to: outcome.job.game, kinds: outcome.job.kinds, replacing: mode == .all)
                if added > 0 {
                    found += 1
                } else if outcome.timedOut || !outcome.problems.isEmpty {
                    unchecked += 1
                } else {
                    notFound += 1
                }
                problems.formUnion(outcome.problems)
                artProgress?.done += 1
                if next < jobs.count {
                    group.addTask(operation: lookUp(jobs[next]))
                    next += 1
                }
            }
        }

        func gameCount(_ count: Int) -> String { count == 1 ? "1 game" : "\(count) games" }
        let sources = problems.map(\.rawValue).sorted().joined(separator: " and ")
        if Task.isCancelled {
            let done = found + notFound + unchecked
            return "Stopped after \(done) of \(jobs.count). Found art for \(gameCount(found))."
        }
        if found == 0, notFound == 0 {
            return sources.isEmpty
                ? "The artwork sources didn’t answer in time. Check your connection and try again."
                : "Couldn’t reach \(sources). Check your connection and try again."
        }
        var line = "Found art for \(gameCount(found)); \(notFound) not found"
        if unchecked > 0 {
            line += sources.isEmpty
                ? "; \(gameCount(unchecked)) timed out"
                : "; \(gameCount(unchecked)) not checked (\(sources) not answering)"
        }
        return line + "."
    }

    func setSystem(_ system: GameSystem, for game: Game) {
        update(game) { $0.system = system }
    }

    private func update(_ game: Game, _ change: (inout Game) -> Void) {
        guard let index = games.firstIndex(where: { $0.id == game.id }) else { return }
        change(&games[index])
        save()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        games = (try? decoder.decode([Game].self, from: data)) ?? []
    }

    private func save() {
        try? writeIndex(games)
    }

    private func writeIndex(_ games: [Game]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(games).write(to: indexURL, options: .atomic)
    }

    /// Placeholder entries with invented titles, for screenshots and layout work. No game files are created.
    private func seedDemo() {
        let demo: [(String, GameSystem, Int64, Int?)] = [
            ("Skyline Drifters", .ps2, 3_420_000_000, 1),
            ("Moss and Ember", .gamecube, 1_360_000_000, 2),
            ("Orbit Courier", .wii, 4_100_000_000, 5),
            ("Paper Kingdoms", .gba, 16_000_000, 9),
            ("Glacier Run", .n64, 32_000_000, nil),
            ("Tiny Foundry", .nds, 128_000_000, nil),
            ("Lanternfall", .ps1, 610_000_000, 20),
            ("Comet Rally", .psp, 890_000_000, nil),
            ("Hollow Reef", .snes, 4_000_000, nil),
            ("Clockwork Derby", .wiiu, 9_800_000_000, nil),
            ("Signal Peak", .genesis, 2_000_000, nil),
            ("Brass Lagoon", .ps2, 2_750_000_000, nil),
            ("Pocket Cartographer", .gbc, 2_000_000, nil),
            ("Thistle Knights", .nes, 512_000, nil),
        ]
        games = demo.map { title, system, size, daysAgo in
            var game = Game(title: title, system: system, folder: "demo", fileName: "demo", sizeBytes: size)
            game.isDemo = true
            if let daysAgo {
                game.lastPlayedAt = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())
            }
            return game
        }
        games[0].isFavorite = true
        games[3].isFavorite = true
    }
}
