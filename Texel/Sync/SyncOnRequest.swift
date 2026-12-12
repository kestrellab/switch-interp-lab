import Foundation

// Sending only what was chosen. Three small files beside a device's catalog.json say what it has and hasn't sent
// (offers.json), what it asks the others for (wants.json), and its saves for games it only offers (saves.json). The
// catalog goes on meaning that the files are in the folder. The Windows and Android apps follow the same rules.

/// Which generation of each small file goes with a catalog. A catalog with this is from a version that knows them, and a
/// file older than its number is still on its way.
struct SyncRequestNumbers: Codable, Equatable {
    var wants: UInt64?
    var offers: UInt64?
    var saves: UInt64?
}

protocol SyncSideFile: Codable, Equatable {
    static var kind: SyncLayout.SideKind { get }
    var format: Int { get }
    var writer: UUID { get }
    var generation: UInt64 { get set }
    var valid: Bool { get }
}

/// What a device asks the others for: games by key, system files by path and hash.
struct SyncWants: SyncSideFile {
    static let kind = SyncLayout.SideKind.wants
    var format: Int = 1
    var writer: UUID
    var generation: UInt64 = 0
    var games: [String] = []
    var bios: [String: String] = [:]

    var valid: Bool { true }
}

extension SyncWants {
    /// A part another app leaves out reads as empty.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(format: try values.decode(Int.self, forKey: .format), writer: try values.decode(UUID.self, forKey: .writer),
                  generation: try values.decode(UInt64.self, forKey: .generation),
                  games: try values.decodeIfPresent([String].self, forKey: .games) ?? [],
                  bios: try values.decodeIfPresent([String: String].self, forKey: .bios) ?? [:])
    }
}

/// What the player sent on purpose, games by key and system files by path and hash: it is uploaded without being asked
/// for, and the other devices add it by themselves, once.
struct SyncSends: Codable, Equatable {
    var games: [String] = []
    var bios: [String: String] = [:]
}

extension SyncSends {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(games: try values.decodeIfPresent([String].self, forKey: .games) ?? [],
                  bios: try values.decodeIfPresent([String: String].self, forKey: .bios) ?? [:])
    }
}

/// What a device has and hasn't sent.
struct SyncOffers: SyncSideFile {
    static let kind = SyncLayout.SideKind.offers
    var format: Int = 1
    var writer: UUID
    var generation: UInt64 = 0
    var games: [String: SyncedGame] = [:]
    var extras: SyncExtras = SyncExtras()
    var sends: SyncSends = SyncSends()

    var valid: Bool {
        extras.valid && games.allSatisfy { key, game in (try? game.validate(key: key)) != nil }
    }
}

extension SyncOffers {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(format: try values.decode(Int.self, forKey: .format), writer: try values.decode(UUID.self, forKey: .writer),
                  generation: try values.decode(UInt64.self, forKey: .generation),
                  games: try values.decodeIfPresent([String: SyncedGame].self, forKey: .games) ?? [:],
                  extras: try values.decodeIfPresent(SyncExtras.self, forKey: .extras) ?? SyncExtras(),
                  sends: try values.decodeIfPresent(SyncSends.self, forKey: .sends) ?? SyncSends())
    }
}

/// A device's saves for games it only offers. They can't be in its catalog: older versions refuse a save whose game isn't.
struct SyncHeldSaves: SyncSideFile {
    static let kind = SyncLayout.SideKind.saves
    var format: Int = 1
    var writer: UUID
    var generation: UInt64 = 0
    var saves: [String: [String: SaveRevision]] = [:]

    var valid: Bool {
        for (key, slots) in saves {
            guard key != SyncSlot.consoleKey else { return false }
            for (slot, revision) in slots {
                guard revision.writer == writer, revision.clock[writer, default: 0] > 0,
                      revision.clock.values.allSatisfy({ $0 > 0 && $0 < UInt64.max }),
                      SyncBlob.validTotal(revision.files.values), revision.files.values.allSatisfy(\.valid),
                      SyncSlot.valid(slot, files: revision.files, game: key) else { return false }
            }
        }
        return true
    }

    var hashes: Set<String> {
        var result = Set<String>()
        for slots in saves.values {
            for revision in slots.values { result.formUnion(revision.files.values.map(\.hash)) }
        }
        return result
    }

    /// Two sets of one device's saves as one. Where both have a slot, the version that device made last counts.
    static func join(_ first: [String: [String: SaveRevision]], _ second: [String: [String: SaveRevision]],
                     writer: UUID) -> [String: [String: SaveRevision]] {
        var result = first
        for (key, slots) in second {
            for (slot, revision) in slots {
                if let other = result[key]?[slot], other.clock[writer, default: 0] >= revision.clock[writer, default: 0] { continue }
                result[key, default: [:]][slot] = revision
            }
        }
        return result
    }
}
