import Foundation
import Observation
import PDFKit
import UIKit

/// Files › Kestrel Lab › Manuals: game manuals the player adds (PDF, CBZ comic archives or single images). A file is
/// matched to a game by name, the same way cover art is (CoverArt.key: no region tags, punctuation or case), so
/// "Super Mario 64 (USA).pdf" goes with "Super Mario 64". A game page's "Choose manual…" can pick any file instead.
enum ManualFolder {
    static var url: URL { URL.documentsDirectory.appending(path: "Manuals", directoryHint: .isDirectory) }

    /// Manuals fetched from ScreenScraper go in this folder inside Manuals, so they can be told from the player's own:
    /// Settings › Manuals counts their space and can remove them (each device fetches its own; they are left out of
    /// the iPhone's iCloud backup). Manuals the player added stay wherever they are.
    static let downloadedFolderName = "Downloaded"
    static var downloadedURL: URL { url.appending(path: downloadedFolderName, directoryHint: .isDirectory) }

    /// True for a path (relative to the Manuals folder) inside the Downloaded folder.
    static func isDownloaded(_ relativePath: String) -> Bool {
        relativePath.hasPrefix(downloadedFolderName + "/")
    }

    static let pdfExtensions: Set<String> = ["pdf"]
    static let archiveExtensions: Set<String> = ["cbz"]
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "webp"]
    static var extensions: Set<String> { pdfExtensions.union(archiveExtensions).union(imageExtensions) }

    /// The comparable name of a manual file: its name without extension, reduced like cover art names, with a
    /// trailing "manual" (or "manuel", "booklet") dropped, so "Metroid (USA) - Manual.pdf" still matches "Metroid".
    static func key(forFile name: String) -> String {
        var key = CoverArt.key((name as NSString).deletingPathExtension)
        for word in ["manual", "manuel", "booklet", "instructions"] where key.hasSuffix(word) && key.count > word.count + 2 {
            key.removeLast(word.count)
            break
        }
        return key
    }

    static func prepare() {
        let fm = FileManager.default
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        let file = url.appending(path: "Read me.txt")
        guard !fm.fileExists(atPath: file.path) else { return }
        let text = """
        Kestrel Lab Manuals folder

        Put game manuals here: PDF files, CBZ comic archives of scanned pages, or single images. Folders inside \
        (one per console, for example) are fine.

        A manual goes with a game when its name matches the game's, the way artwork is matched: region tags, \
        punctuation and capitals don't count, and a word "Manual" at the end is ignored. \
        "Super Mario 64 (USA).pdf" and "super mario 64 manual.pdf" both go with Super Mario 64.

        On a game's page, Manual › Choose manual… picks any file instead, and copies it here.
        Open a manual from the game's page or from the game menu while playing.
        """
        try? Data(text.utf8).write(to: file, options: .atomic)
    }
}

/// The manuals in the Manuals folder and which game each belongs to. The folder is listed when the app becomes active
/// and after a manual is added, on a background queue, and never while a game is running.
@Observable
final class ManualLibrary {
    static let shared = ManualLibrary()

    /// Every manual file, as a path relative to the Manuals folder.
    private(set) var files: Set<String> = []
    /// Matching key → relative path. A PDF wins over other kinds with the same key.
    private(set) var byKey: [String: String] = [:]
    private(set) var hasScanned = false
    /// Games whose manual is being looked up online right now.
    private(set) var searching: Set<Game.ID> = []
    /// The last online search's result line for the automatic downloads, shown in Settings › Manuals.
    private(set) var report: String?
    /// Both ScreenScraper logins are there (kept here so views don't read the keychain on every update).
    private(set) var onlineReady = ScreenScraper.isReady

    /// Called after a login is saved or removed in Settings › Manuals.
    func loginsChanged() { onlineReady = ScreenScraper.isReady }

    /// Set while a game is on screen: no folder listing, hashing or automatic downloads start then.
    @ObservationIgnored var gameRunning = false
    @ObservationIgnored private let queue = DispatchQueue(label: "kestrel.manuals", qos: .utility)
    @ObservationIgnored private var autoQueue: [Game.ID] = []
    @ObservationIgnored private var autoTask: Task<Void, Never>?

    static let autoDownloadKey = "manuals.autoDownload"

    // MARK: Folder

    /// Lists the folder again in the background.
    func refresh() {
        guard !gameRunning, !ScreenshotMode.isOn else { return }
        queue.async {
            ManualFolder.prepare()
            let listed = Self.scan()
            DispatchQueue.main.async { self.apply(listed) }
        }
    }

    private func apply(_ listed: [String]) {
        var keyed: [String: String] = [:]
        for path in listed.sorted() {
            let key = ManualFolder.key(forFile: (path as NSString).lastPathComponent)
            guard key.count >= 3 else { continue }
            if let existing = keyed[key], Self.isPDF(existing) || !Self.isPDF(path) { continue }
            keyed[key] = path
        }
        let set = Set(listed)
        if set != files { files = set }
        if keyed != byKey { byKey = keyed }
        hasScanned = true
    }

    private static func isPDF(_ path: String) -> Bool {
        ManualFolder.pdfExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    private static func scan() -> [String] {
        let root = ManualFolder.url.standardizedFileURL
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [String] = []
        for case let file as URL in walker {
            guard ManualFolder.extensions.contains(file.pathExtension.lowercased()),
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let path = file.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            found.append(String(path.dropFirst(prefix.count)))
        }
        return found
    }

    // MARK: Matching

    /// The manual a game uses: the one the player chose (or downloaded), else the file matching its name.
    func url(for game: Game) -> URL? {
        if let chosen = game.manualFile {
            // Before the first listing, trust the stored choice if the file is there (one check, no listing).
            if files.contains(chosen) || (!hasScanned && FileManager.default.fileExists(atPath: ManualFolder.url.appending(path: chosen).path)) {
                return ManualFolder.url.appending(path: chosen)
            }
        }
        for key in Self.keys(for: game) {
            if let path = byKey[key] { return ManualFolder.url.appending(path: path) }
        }
        return nil
    }

    /// True when the game's manual was picked by the player (or downloaded) rather than matched by name.
    func isChosen(for game: Game) -> Bool {
        guard let chosen = game.manualFile else { return false }
        return files.contains(chosen)
    }

    private static func keys(for game: Game) -> [String] {
        var keys: [String] = []
        for name in [game.originalName, game.title].compactMap({ $0 }) {
            let key = CoverArt.key(name)
            if key.count >= 3, !keys.contains(key) { keys.append(key) }
        }
        return keys
    }

    func matchedCount(in games: [Game]) -> Int {
        games.filter { !$0.isDemo && url(for: $0) != nil }.count
    }

    // MARK: Choosing a file

    /// Uses a file the player picked. One already in the Manuals folder is used where it is; any other is copied in
    /// (under a free name) so it shows in Files and keeps working. Returns a problem to show, or nil.
    @MainActor
    func choose(_ picked: URL, for game: Game, library: LibraryStore) async -> String? {
        let result: Result<String, Error> = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
            let access = picked.startAccessingSecurityScopedResource()
            defer { if access { picked.stopAccessingSecurityScopedResource() } }
            do { return .success(try Self.place(picked, named: picked.lastPathComponent)) } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let relative):
            files.insert(relative)
            library.setManual(relative, for: game.id)
            refresh()
            return nil
        case .failure(let error):
            return error.localizedDescription
        }
    }

    /// Puts a file into the Manuals folder and returns its relative path there.
    private static func place(_ source: URL, named name: String) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: ManualFolder.url, withIntermediateDirectories: true)
        let root = ManualFolder.url.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let path = source.standardizedFileURL.resolvingSymlinksInPath().path
        if path.hasPrefix(root) { return String(path.dropFirst(root.count)) }
        let destination = freeURL(for: name)
        try fm.copyItem(at: source, to: destination)
        return destination.lastPathComponent
    }

    /// Saves a manual fetched from ScreenScraper into the Downloaded folder; returns its path relative to Manuals.
    private static func writeDownloaded(_ data: Data, named name: String) throws -> String {
        let fm = FileManager.default
        var folder = ManualFolder.downloadedURL
        if !fm.fileExists(atPath: folder.path) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            // Each device can fetch these again, so they don't take room in the iPhone's iCloud backup.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        }
        let destination = freeURL(for: name, in: folder)
        try data.write(to: destination, options: .atomic)
        return ManualFolder.downloadedFolderName + "/" + destination.lastPathComponent
    }

    /// "Name.pdf", or "Name 2.pdf" and so on when that is taken.
    private static func freeURL(for name: String, in folder: URL = ManualFolder.url) -> URL {
        let cleaned = String(name.map { "/:\\".contains($0) ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
        let base = (cleaned as NSString).deletingPathExtension
        let ext = (cleaned as NSString).pathExtension
        var candidate = folder.appending(path: cleaned)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appending(path: ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            number += 1
        }
        return candidate
    }

    /// Back to matching by name. The file itself stays in the Manuals folder.
    func forgetChoice(for game: Game, library: LibraryStore) {
        library.setManual(nil, for: game.id)
    }

    // MARK: Online

    /// Looks the game up on ScreenScraper and saves the manual it has into the Manuals folder, named after the game.
    /// Returns a problem to show, or nil when a manual was saved.
    @MainActor
    func findOnline(for game: Game, library: LibraryStore) async -> String? {
        guard !searching.contains(game.id) else { return nil }
        guard !game.isDemo else { return ScreenScraper.Failure.notFound.message }
        searching.insert(game.id)
        defer { searching.remove(game.id) }
        let file = library.fileURL(for: game)
        switch await ScreenScraper.manual(for: game.system, file: file) {
        case .failure(let failure):
            switch failure {
            case .noManual, .notFound: Self.markNoManual(game.id)
            default: break
            }
            return failure.message
        case .success(let data):
            return await saveDownloaded(data, for: game, library: library) ? nil : "Couldn't save the manual.".localized
        }
    }

    /// Saves a manual fetched from ScreenScraper for a game and makes it the game's manual. False if it couldn't be saved.
    @MainActor
    func saveDownloaded(_ data: Data, for game: Game, library: LibraryStore) async -> Bool {
        let name = game.title + ".pdf"
        let saved = await Task.detached(priority: .utility) { try? Self.writeDownloaded(data, named: name) }.value
        guard let saved else { return false }
        Self.clearNoManual(game.id)
        // The game may have been removed meanwhile.
        guard library.games.contains(where: { $0.id == game.id }) else { return true }
        files.insert(saved)
        library.setManual(saved, for: game.id)
        refresh()
        return true
    }

    // MARK: "No manual on ScreenScraper"

    /// Games ScreenScraper had no manual for, with when it said so. "Get all missing manuals" skips them for 30 days so
    /// the same question isn't asked again; a game's own "Find manual online" always asks.
    private static let noManualKey = "manuals.noManualChecked"
    static let noManualDays = 30.0

    static func markNoManual(_ id: Game.ID) {
        var checked = UserDefaults.standard.dictionary(forKey: noManualKey) as? [String: Double] ?? [:]
        checked[id.uuidString] = Date().timeIntervalSince1970
        // Old answers are dropped while here.
        let cutoff = Date().timeIntervalSince1970 - noManualDays * 86_400
        checked = checked.filter { $0.value >= cutoff }
        UserDefaults.standard.set(checked, forKey: noManualKey)
    }

    static func clearNoManual(_ id: Game.ID) {
        var checked = UserDefaults.standard.dictionary(forKey: noManualKey) as? [String: Double] ?? [:]
        guard checked.removeValue(forKey: id.uuidString) != nil else { return }
        UserDefaults.standard.set(checked, forKey: noManualKey)
    }

    /// The games ScreenScraper said have no manual within the last 30 days.
    static func recentlyWithoutManual() -> Set<Game.ID> {
        let checked = UserDefaults.standard.dictionary(forKey: noManualKey) as? [String: Double] ?? [:]
        let cutoff = Date().timeIntervalSince1970 - noManualDays * 86_400
        return Set(checked.compactMap { key, value in value >= cutoff ? UUID(uuidString: key) : nil })
    }

    // MARK: Downloaded manuals

    /// Bytes the Downloaded folder holds. Runs off the main thread.
    static func downloadedBytes() async -> Int64 {
        await Task.detached(priority: .utility) { () -> Int64 in
            let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
            guard let walker = FileManager.default.enumerator(at: ManualFolder.downloadedURL, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles]) else { return 0 }
            var total: Int64 = 0
            for case let file as URL in walker {
                guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                total += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
            }
            return total
        }.value
    }

    /// Removes every manual fetched from ScreenScraper (the Downloaded folder), never the player's own. The games go
    /// back to matching by name and can fetch their manual again.
    @MainActor
    func removeDownloaded(library: LibraryStore) async {
        for game in library.games {
            if let chosen = game.manualFile, ManualFolder.isDownloaded(chosen) { library.setManual(nil, for: game.id) }
        }
        await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: ManualFolder.downloadedURL)
        }.value
        files = files.filter { !ManualFolder.isDownloaded($0) }
        refresh()
    }

    /// Called when games are added: with "Download manuals automatically" on and ScreenScraper set up, each new game
    /// without a manual is looked up, one at a time, waiting while a game is being played.
    func gamesAdded(_ games: [Game], library: LibraryStore) {
        guard UserDefaults.standard.bool(forKey: Self.autoDownloadKey), onlineReady, !ScreenshotMode.isOn else { return }
        let wanted = games.filter { !$0.isDemo && url(for: $0) == nil }.map(\.id)
        guard !wanted.isEmpty else { return }
        autoQueue.append(contentsOf: wanted)
        guard autoTask == nil else { return }
        autoTask = Task { @MainActor [weak library] in
            var found = 0, missing = 0
            while let id = self.autoQueue.first {
                while self.gameRunning { try? await Task.sleep(nanoseconds: 5_000_000_000) }
                self.autoQueue.removeFirst()
                guard let library, let game = library.games.first(where: { $0.id == id }), self.url(for: game) == nil else { continue }
                if await self.findOnline(for: game, library: library) == nil { found += 1 } else { missing += 1 }
            }
            self.report = String(format: "Last automatic search: %lld found, %lld not found.".localized, found, missing)
            self.autoTask = nil
        }
    }

    // MARK: Reading

    /// The last page read in each game's manual.
    static func lastPage(for id: Game.ID) -> Int {
        UserDefaults.standard.integer(forKey: "manual.page.\(id.uuidString)")
    }

    static func setLastPage(_ page: Int, for id: Game.ID) {
        UserDefaults.standard.set(page, forKey: "manual.page.\(id.uuidString)")
    }

    /// A PDF to show for a manual file: the file itself, or for a CBZ or an image, a PDF made from its pictures once
    /// and kept in Caches. Runs off the main thread.
    static func readablePDF(for url: URL) async -> URL? {
        await Task.detached(priority: .userInitiated) { () -> URL? in
            let ext = url.pathExtension.lowercased()
            if ManualFolder.pdfExtensions.contains(ext) { return url }
            let fm = FileManager.default
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "ManualPages", directoryHint: .isDirectory)
            try? fm.createDirectory(at: caches, withIntermediateDirectories: true)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
            let stamp = "\(url.lastPathComponent)-\(size)-\(Int(modified))"
            let safe = String(stamp.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
            let output = caches.appending(path: safe + ".pdf")
            if fm.fileExists(atPath: output.path) { return output }

            var pictures: [URL] = []
            var unpacked: URL?
            if ManualFolder.archiveExtensions.contains(ext) {
                let folder = caches.appending(path: safe, directoryHint: .isDirectory)
                try? fm.removeItem(at: folder)
                guard (try? ArchiveExtractor.extract(url, kind: .zip, to: folder)) != nil else { return nil }
                unpacked = folder
                let walker = fm.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                while let item = walker?.nextObject() as? URL {
                    if ManualFolder.imageExtensions.contains(item.pathExtension.lowercased()) { pictures.append(item) }
                }
                pictures.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            } else {
                pictures = [url]
            }
            defer { if let unpacked { try? fm.removeItem(at: unpacked) } }
            let document = PDFDocument()
            for picture in pictures {
                autoreleasepool {
                    if let image = UIImage(contentsOfFile: picture.path), let page = PDFPage(image: image) {
                        document.insert(page, at: document.pageCount)
                    }
                }
            }
            guard document.pageCount > 0, document.write(to: output) else { return nil }
            return output
        }.value
    }
}
