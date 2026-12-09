import Foundation

/// Kestrel Lab › Games in the Files app: every game in the library, one folder per console, under its title.
/// The library itself lives in a hidden folder (Documents/.Library, one folder per game); the files here are hard links
/// to those, so they take no extra space. Games with several files (a disc's .cue and tracks, a Wii U folder) get a
/// folder of their own. Files the player copies into Games are offered in the import flow, like Import.
/// Deleting a file here doesn't remove the game (it comes back); deleting the game in the library does.
enum GamesFolder {
    static var url: URL { URL.documentsDirectory.appending(path: "Games", directoryHint: .isDirectory) }

    private static let queue = DispatchQueue(label: "kestrel.gamesFolder", qos: .utility)
    /// Game id → the paths (relative to Games) linked for it.
    private static let mirroredKey = "kestrel.gamesFolder.mirrored"
    private static let readMe = "Read me.txt"

    private struct Entry {
        let id: String
        let system: GameSystem
        let title: String
        let folder: URL
    }

    /// Brings the folder up to date in the background. Files the player copied in are moved to Import and handed to
    /// `found` on the main thread, to open the import flow.
    @MainActor
    static func changed(_ library: LibraryStore, found: @escaping @MainActor ([URL]) -> Void) {
        let root = library.gamesDirectory
        let entries = library.games.filter { !$0.isDemo }
            .sorted { ($0.addedAt, $0.title) < ($1.addedAt, $1.title) }
            .map { Entry(id: $0.id.uuidString, system: $0.system, title: $0.title, folder: root.appending(path: $0.folder, directoryHint: .isDirectory)) }
        queue.async {
            let incoming = sync(entries)
            guard !incoming.isEmpty else { return }
            Task { @MainActor in found(incoming) }
        }
    }

    private static func sync(_ entries: [Entry]) -> [URL] {
        let fm = FileManager.default
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        writeReadMe()
        let defaults = UserDefaults.standard
        var mirrored = (defaults.dictionary(forKey: mirroredKey) as? [String: [String]]) ?? [:]

        // 1. Games no longer in the library: their links go.
        let ids = Set(entries.map(\.id))
        for (id, paths) in mirrored where !ids.contains(id) {
            for path in paths { try? fm.removeItem(at: url.appending(path: path)) }
            mirrored[id] = nil
        }

        // 2. Every game linked under Games/<Console>/<Title>.
        var taken = Set<String>()
        for entry in entries {
            let files = regularFiles(in: entry.folder)
            guard !files.isEmpty else { continue }
            let console = clean(entry.system.name)
            let title = clean(entry.title).isEmpty ? "Game" : clean(entry.title)
            var paths: [(source: URL, relative: String)] = []
            var number = 1
            repeat {
                let name = number == 1 ? title : "\(title) (\(number))"
                if files.count == 1, files[0].relative.contains("/") == false {
                    let ext = files[0].url.pathExtension
                    paths = [(source: files[0].url, relative: "\(console)/\(name)\(ext.isEmpty ? "" : "." + ext)")]
                } else {
                    paths = files.map { (source: $0.url, relative: "\(console)/\(name)/\($0.relative)") }
                }
                number += 1
            } while taken.contains(top(paths[0].relative)) && number < 100
            taken.insert(top(paths[0].relative))

            let previous = Set(mirrored[entry.id] ?? [])
            let wanted = Set(paths.map(\.relative))
            for old in previous.subtracting(wanted) { try? fm.removeItem(at: url.appending(path: old)) }
            var linked: [String] = []
            for (source, relative) in paths {
                let destination = url.appending(path: relative)
                if fm.fileExists(atPath: destination.path) {
                    if sameFile(source, destination) { linked.append(relative); continue }
                    // Someone else's file with this name: leave it unless it was ours.
                    guard previous.contains(relative) else { continue }
                    try? fm.removeItem(at: destination)
                }
                try? fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? fm.linkItem(at: source, to: destination)) != nil { linked.append(relative) }
            }
            mirrored[entry.id] = linked
        }
        defaults.set(mirrored, forKey: mirroredKey)
        removeEmptyFolders(in: url, keepRoot: true)

        // 3. Files the player copied in: moved to Import for the import flow.
        let known = Set(mirrored.values.flatMap { $0 })
        var incoming: [URL] = []
        for file in regularFiles(in: url) where file.relative != readMe && !known.contains(file.relative) {
            guard !isStillCopying(file.url) else { continue }
            ImportFolder.prepare()
            var target = ImportFolder.url.appending(path: file.url.lastPathComponent)
            var copy = 2
            while fm.fileExists(atPath: target.path) {
                target = ImportFolder.url.appending(path: "\(file.url.deletingPathExtension().lastPathComponent) \(copy).\(file.url.pathExtension)")
                copy += 1
            }
            if (try? fm.moveItem(at: file.url, to: target)) != nil { incoming.append(target) }
        }
        if !incoming.isEmpty { removeEmptyFolders(in: url, keepRoot: true) }
        return incoming
    }

    private static func regularFiles(in folder: URL) -> [(url: URL, relative: String)] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                          options: [.skipsHiddenFiles]) else { return [] }
        let base = folder.standardizedFileURL.path + "/"
        var list: [(url: URL, relative: String)] = []
        for case let file as URL in walker where (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            let path = file.standardizedFileURL.path
            guard path.hasPrefix(base) else { continue }
            list.append((url: file, relative: String(path.dropFirst(base.count))))
        }
        return list.sorted { $0.relative < $1.relative }
    }

    private static func removeEmptyFolders(in folder: URL, keepRoot: Bool) {
        let fm = FileManager.default
        for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        where (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            removeEmptyFolders(in: item, keepRoot: false)
        }
        if !keepRoot, ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? ["x"]).filter({ $0 != ".DS_Store" }).isEmpty {
            try? fm.removeItem(at: folder)
        }
    }

    private static func top(_ relative: String) -> String {
        relative.split(separator: "/").prefix(2).joined(separator: "/").lowercased()
    }

    static func clean(_ name: String) -> String {
        var text = name
        for bad in ["/", ":", "\\", "?", "*", "\"", "<", ">", "|"] { text = text.replacingOccurrences(of: bad, with: "-") }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix(".") { text.removeFirst() }
        return String(text.prefix(120))
    }

    private static func sameFile(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        guard let x = try? fm.attributesOfItem(atPath: a.path)[.systemFileNumber] as? Int,
              let y = try? fm.attributesOfItem(atPath: b.path)[.systemFileNumber] as? Int else { return false }
        return x == y
    }

    private static func isStillCopying(_ item: URL) -> Bool {
        guard let modified = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return false }
        return Date().timeIntervalSince(modified) < 3
    }

    private static func writeReadMe() {
        let file = url.appending(path: readMe)
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let text = """
        Kestrel Lab games folder

        Every game in your library shows here, in a folder per console, under its title. They take no extra space: \
        each is the same file the emulator plays. Games made of several files (a disc's .cue and its tracks, \
        a Wii U folder) have a folder of their own.

        To add a game, copy it in here (any folder) and open Kestrel Lab: it opens in Add games, where you can check \
        the console before adding it.

        Deleting a file here doesn't remove the game; delete it in the library instead.
        """
        try? Data(text.utf8).write(to: file, options: .atomic)
    }
}
