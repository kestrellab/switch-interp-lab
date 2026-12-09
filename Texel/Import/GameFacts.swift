import Foundation

/// A game's release year, genre and number of players, as the libretro database lists them.
struct GameFacts: Codable, Equatable, Sendable {
    var year: Int?
    var genre: String?
    var players: Int?

    /// Fills the fields this one lacks from another record of the same game.
    mutating func fill(from other: GameFacts) {
        if year == nil { year = other.year }
        if genre == nil { genre = other.genre }
        if players == nil { players = other.players }
    }
}

/// Looks up release year, genre and players in the libretro database: the same project GameIdentifier names games
/// from, matched the same way (CRC-32 for cartridges, the disc's serial for PlayStation, GameCube and Wii discs).
/// No-Intro systems have these in metadat/releaseyear, metadat/genre and metadat/maxusers; the disc systems have one
/// combined file. Each system's table is downloaded once and cached for 30 days.
actor GameFactsDatabase {
    static let shared = GameFactsDatabase()

    enum Lookup: Sendable { case found(GameFacts), notFound, unavailable }

    private var indexes: [GameSystem: [String: GameFacts]] = [:]

    private static func sources(for system: GameSystem) -> [String] {
        switch system {
        case .ps1: return ["metadat/Sony - PlayStation.dat"]
        case .ps2: return ["metadat/Sony - PlayStation 2.dat"]
        case .psp: return ["metadat/Sony - PlayStation Portable.dat", "metadat/releaseyear/Sony - PlayStation Portable.dat",
                           "metadat/genre/Sony - PlayStation Portable.dat"]
        case .gamecube: return ["dat/Nintendo - GameCube.dat"]
        case .wii: return ["dat/Nintendo - Wii.dat"]
        default:
            guard let source = GameIdentifier.databaseSource(for: system), source.byChecksum,
                  source.path.hasPrefix("metadat/no-intro/") else { return [] }
            let name = (source.path as NSString).lastPathComponent
            return ["releaseyear", "genre", "maxusers"].map { "metadat/\($0)/\(name)" }
        }
    }

    /// Whether this console has any of the three facts in the database.
    static func covers(_ system: GameSystem) -> Bool { !sources(for: system).isEmpty }

    /// The facts for one game file. `unavailable` means the database couldn't be downloaded (try again later).
    func facts(for file: URL, extras: [URL], system: GameSystem) async -> Lookup {
        let paths = Self.sources(for: system)
        guard !paths.isEmpty, let source = GameIdentifier.databaseSource(for: system) else { return .notFound }
        let keys: [String]
        if source.byChecksum {
            keys = GameIdentifier.checksums(of: file, system: system)
        } else {
            keys = GameIdentifier.serial(primary: file, extras: extras, system: system).map { [$0] } ?? []
        }
        guard !keys.isEmpty else { return .notFound }
        guard let index = await index(for: system, paths: paths) else { return .unavailable }
        for key in keys { if let facts = index[key] { return .found(facts) } }
        return .notFound
    }

    private func index(for system: GameSystem, paths: [String]) async -> [String: GameFacts]? {
        if let cached = indexes[system] { return cached }
        let fm = FileManager.default
        let folder = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("GameFacts", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(system.rawValue + ".json")
        if let modified = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) < 30 * 86_400,
           let data = try? Data(contentsOf: file), let index = try? JSONDecoder().decode([String: GameFacts].self, from: data) {
            indexes[system] = index
            return index
        }
        var index: [String: GameFacts] = [:]
        for path in paths {
            guard let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "https://raw.githubusercontent.com/libretro/libretro-database/master/\(encoded)"),
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
            // A file the database doesn't have (yet) for this console is no reason to give up on the others.
            if status == 404 { continue }
            guard status == 200 else { return nil }
            for (key, facts) in Self.parse(String(decoding: data, as: UTF8.self)) { index[key, default: GameFacts()].fill(from: facts) }
        }
        indexes[system] = index
        if let encoded = try? JSONEncoder().encode(index) { try? encoded.write(to: file) }
        return index
    }

    /// Reads a clrmamepro DAT: each `game (` block has some of releaseyear, genre and users, and one or more crc or
    /// serial values. Values may be quoted or bare (`users 2`, `releaseyear "2006"`).
    static func parse(_ text: String) -> [String: GameFacts] {
        var index: [String: GameFacts] = [:]
        var facts = GameFacts()
        var keys: [String] = []

        func flush() {
            if facts.year != nil || facts.genre != nil || facts.players != nil {
                for key in keys { index[key, default: GameFacts()].fill(from: facts) }
            }
            facts = GameFacts()
            keys = []
        }

        func value(_ line: Substring, after field: String) -> String? {
            guard line.hasPrefix(field + " ") else { return nil }
            var rest = line.dropFirst(field.count + 1).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("\"") {
                rest.removeFirst()
                guard let end = rest.firstIndex(of: "\"") else { return nil }
                rest = String(rest[..<end])
            }
            let trimmed = rest.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.drop { $0 == "\t" || $0 == " " || $0 == "\r" }
            if line.hasPrefix("game (") {
                flush()
                continue
            }
            if let year = value(line, after: "releaseyear").flatMap({ Int($0.prefix(4)) }), (1970...2100).contains(year) {
                facts.year = year
            } else if let genre = value(line, after: "genre") {
                facts.genre = genre
            } else if let users = value(line, after: "users").flatMap({ Int($0) }), (1...64).contains(users) {
                facts.players = users
            }
            if let range = line.range(of: " crc ") ?? (line.hasPrefix("crc ") ? line.range(of: "crc ") : nil) {
                let crc = line[range.upperBound...].prefix(8).uppercased()
                if crc.count == 8, crc.allSatisfy(\.isHexDigit) { keys.append(crc) }
            }
            if let start = line.range(of: "serial \"")?.upperBound, let end = line[start...].firstIndex(of: "\"") {
                let key = GameIdentifier.normalizedSerial(String(line[start..<end]))
                if !key.isEmpty { keys.append(key) }
            }
        }
        flush()
        return index
    }
}
