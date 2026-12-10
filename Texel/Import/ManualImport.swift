import Foundation

/// A game manual picked in Add games, waiting for the player to add it. It is matched to a game by its file name; when
/// the match isn't clear, the review list asks which game it belongs to.
struct StagedManual: Identifiable {
    /// The game a manual goes with: one already in the library, or one being added in the same batch.
    enum Target: Hashable {
        case library(Game.ID)
        case staged(StagedGame.ID)
    }

    let id = UUID()
    /// The session's own copy, in its scratch folder.
    let file: URL
    /// The name the player's file had.
    let name: String
    let sizeBytes: Int64
    var target: Target?
    /// True when the file name settled the game on its own; false once the player picked it, or when nothing matched.
    var matchedByName = false
    /// The likeliest games, best first, shown at the top of the game list when the player has to pick.
    var suggestions: [Target] = []
    var include = true

    var sizeText: String { ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) }
    var isReady: Bool { include && target != nil }
}

/// Telling manuals apart from games, and matching a manual's file name to a game's title.
enum ManualMatcher {
    /// A game a manual can go with, and the names it is known by.
    struct Candidate {
        let target: StagedManual.Target
        let keys: [String]
    }

    /// Words that say a file is a manual. A picture only counts as a manual when its name has one of them, so cover
    /// scans and screenshots in a picked folder don't become manuals.
    private static let manualWords = ["manual", "manuel", "booklet", "instructions", "handbuch", "manuale"]

    static func isManual(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ManualFolder.pdfExtensions.contains(ext) || ManualFolder.archiveExtensions.contains(ext) { return true }
        guard ManualFolder.imageExtensions.contains(ext) else { return false }
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".p8.png") { return false }
        return manualWords.contains { name.contains($0) }
    }

    /// A manual's comparable name: no extension, region tags, "manual" and similar words, or loose region names.
    static func key(forFile name: String) -> String {
        // Underscores count as spaces, so "metroid_manual" loses its "manual" too.
        var stem = (name as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
        let patterns = [
            #"(?i)\b(?:instruction\s+booklet|instruction\s+manual|manual|manuel|manuale|booklet|instructions?|handbuch)\b"#,
            #"(?i)\b(?:usa|us|europe|eur|eu|japan|jpn|jp|uk|pal|ntsc(?:-[uj])?|world|en|eng|english)\b"#,
            #"(?i)\b(?:rev|v)\s*\d+(?:\.\d+)*\b"#,
        ]
        for pattern in patterns {
            stem = stem.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        let key = CoverArt.key(stem)
        return key.count >= 3 ? key : ManualFolder.key(forFile: name)
    }

    /// The keys a game is known by: its shown title, its own title and the name its file came with.
    static func keys(for game: Game) -> [String] {
        var keys: [String] = []
        let names: [String?] = [game.displayTitle, game.title, game.originalName, (game.fileName as NSString).deletingPathExtension]
        for name in names.compactMap({ $0 }) {
            let key = CoverArt.key(name)
            if key.count >= 3, !keys.contains(key) { keys.append(key) }
        }
        return keys
    }

    static func keys(for game: StagedGame) -> [String] {
        var keys: [String] = []
        let names: [String?] = [game.title, game.originalName, game.databaseName]
        for name in names.compactMap({ $0 }) {
            let key = CoverArt.key(name)
            if key.count >= 3, !keys.contains(key) { keys.append(key) }
        }
        return keys
    }

    /// 1 for the same name; close to 1 when one name holds the other ("zelda" in "legendofzelda"); otherwise how few
    /// letters would have to change.
    static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let short = a.count <= b.count ? a : b
        let long = a.count <= b.count ? b : a
        guard !short.isEmpty else { return 0 }
        let ratio = Double(short.count) / Double(long.count)
        if short.count >= 4, long.contains(short) {
            return 0.7 + 0.25 * ratio
        }
        // Names of very different lengths can't be near each other; skip the slow comparison.
        guard ratio >= 0.6 else { return 0 }
        let distance = editDistance(Array(a), Array(b))
        return 1 - Double(distance) / Double(long.count)
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                let replace = previous[j - 1] + cost
                let insert = current[j - 1] + 1
                let delete = previous[j] + 1
                current[j] = min(replace, min(insert, delete))
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// The best game for a manual's file name, whether the match is clear enough to use without asking, and the
    /// likeliest few for the player to choose from.
    static func match(_ fileName: String, among candidates: [Candidate]) -> (target: StagedManual.Target?, sure: Bool, suggestions: [StagedManual.Target]) {
        let wanted = key(forFile: fileName)
        guard wanted.count >= 3 else { return (nil, false, []) }
        var scored: [(target: StagedManual.Target, score: Double)] = []
        for candidate in candidates {
            var best = 0.0
            for key in candidate.keys {
                best = max(best, similarity(wanted, key))
                if best >= 1 { break }
            }
            if best >= 0.55 { scored.append((candidate.target, best)) }
        }
        scored.sort { $0.score > $1.score }
        guard let first = scored.first else { return (nil, false, []) }
        let second = scored.count > 1 ? scored[1].score : 0
        // Sure: the same name, or a near one with nothing close behind it. Two games with the same name (one game on
        // two consoles) are never sure: the player picks.
        let sure = (first.score >= 0.98 && second < 0.98) || (first.score >= 0.85 && first.score - second >= 0.1)
        return (first.target, sure, scored.prefix(5).map { $0.target })
    }
}

// MARK: - Import session

extension ImportSession {
    var readyManualCount: Int { manuals.filter(\.isReady).count }
    var manualsNeedingGame: Int { manuals.filter { $0.include && $0.target == nil }.count }

    func setManualTarget(_ target: StagedManual.Target?, for id: StagedManual.ID) {
        guard let index = manuals.firstIndex(where: { $0.id == id }) else { return }
        manuals[index].target = target
        manuals[index].matchedByName = false
        if target != nil { manuals[index].include = true }
    }

    func setManualInclude(_ include: Bool, for id: StagedManual.ID) {
        guard let index = manuals.firstIndex(where: { $0.id == id }) else { return }
        manuals[index].include = include
    }

    /// Games a manual can go with: the library's, then the ones being added now.
    func manualCandidates(library: LibraryStore) -> [ManualMatcher.Candidate] {
        let owned = library.games.filter { !$0.isDemo }.map {
            ManualMatcher.Candidate(target: .library($0.id), keys: ManualMatcher.keys(for: $0))
        }
        let incoming = staged.filter(\.takesManual).map {
            ManualMatcher.Candidate(target: .staged($0.id), keys: ManualMatcher.keys(for: $0))
        }
        return owned + incoming
    }

    /// Copies picked manuals into the scratch folder (the picked files may stop being readable once the picker's access
    /// ends) and matches each to a game. Called at the end of a scan, while the picked files can still be read.
    @MainActor
    func stageManuals(_ urls: [URL], library: LibraryStore) async {
        guard !urls.isEmpty else { return }
        let folder = scratch.appendingPathComponent("manuals-" + UUID().uuidString, isDirectory: true)
        let copied = await Task.detached(priority: .userInitiated) { () -> [(URL, String, Int64)?] in
            let fm = FileManager.default
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            return urls.enumerated().map { index, url -> (URL, String, Int64)? in
                // Each in its own folder so two manuals with the same name both survive.
                let own = folder.appendingPathComponent(String(index), isDirectory: true)
                let destination = own.appendingPathComponent(url.lastPathComponent)
                do {
                    try fm.createDirectory(at: own, withIntermediateDirectories: true)
                    try fm.copyItem(at: url, to: destination)
                } catch {
                    return nil
                }
                let size = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                return (destination, url.lastPathComponent, size)
            }
        }.value
        for (index, item) in copied.enumerated() where item == nil {
            problems.append(String(format: "%@: the manual couldn't be read.".localized, urls[index].lastPathComponent))
        }
        let files = copied.compactMap { $0 }
        guard !files.isEmpty else { return }
        let candidates = manualCandidates(library: library)
        let names = files.map { $0.1 }
        let matches = await Task.detached(priority: .userInitiated) {
            names.map { ManualMatcher.match($0, among: candidates) }
        }.value
        for (file, match) in zip(files, matches) {
            var manual = StagedManual(file: file.0, name: file.1, sizeBytes: file.2)
            manual.suggestions = match.suggestions
            if match.sure, let target = match.target {
                manual.target = target
                manual.matchedByName = true
            }
            manuals.append(manual)
        }
    }

    /// Manuals that were waiting for a game are matched again once more games are in the review list (a manual picked
    /// before its game).
    @MainActor
    func rematchManuals(library: LibraryStore) {
        guard manuals.contains(where: { $0.target == nil }) else { return }
        let candidates = manualCandidates(library: library)
        for index in manuals.indices where manuals[index].target == nil {
            let match = ManualMatcher.match(manuals[index].name, among: candidates)
            manuals[index].suggestions = match.suggestions
            if match.sure, let target = match.target {
                manuals[index].target = target
                manuals[index].matchedByName = true
            }
        }
    }

    /// Gives each ready manual to its game through the Manuals folder (ManualLibrary), after the games are added.
    /// `added` maps a review-list game to the library game it became. Returns problems and notes for the player.
    @MainActor
    func attachManuals(added: [StagedGame.ID: Game.ID], library: LibraryStore) async -> (problems: [String], notes: [String], sources: [String]) {
        var problems: [String] = []
        var notes: [String] = []
        var sources: [String] = []
        for manual in manuals where manual.isReady {
            let gameID: Game.ID?
            switch manual.target {
            case .library(let id): gameID = id
            case .staged(let id): gameID = added[id]
            case nil: gameID = nil
            }
            guard let gameID, let game = library.games.first(where: { $0.id == gameID }) else {
                notes.append(String(format: "%@ wasn't added: its game wasn't added.".localized, manual.name))
                continue
            }
            if let problem = await ManualLibrary.shared.choose(manual.file, for: game, library: library) {
                problems.append(manual.name + ": " + problem)
            } else {
                sources.append(manual.name)
            }
        }
        return (problems, notes, sources)
    }

    /// Title and console line for a manual's game, for the review list.
    func manualTargetLabel(_ target: StagedManual.Target, library: LibraryStore) -> (title: String, detail: String)? {
        switch target {
        case .library(let id):
            guard let game = library.games.first(where: { $0.id == id }) else { return nil }
            return (game.displayTitle, game.system.name)
        case .staged(let id):
            guard let game = staged.first(where: { $0.id == id }) else { return nil }
            return (game.title, game.system.name + " · " + "being added".localized)
        }
    }
}

extension StagedGame {
    /// A game (not an update or DLC) the player is adding, which a manual can go with.
    var takesManual: Bool {
        !isDuplicate && switchUpdateFor == nil && switchAddOn == nil && n3dsPackageFor == nil
    }
}
