import Foundation

/// Besides games and saves, the files a new device needs to play straight away: the player's own BIOS, firmware and
/// keys (only files they added in Settings › System files), HD texture packs and manuals. Each device lists what it
/// has in its catalog's `extras`; a device gets each file it doesn't have, and nothing is ever overwritten or removed
/// on a device by sync. Settings › Cloud Sync has a switch per kind (texture packs off at first: they can be large).
enum SyncExtraKind: String, Codable, CaseIterable {
    case bios, textures, manuals

    /// The folder in the sync folder (SyncLayout).
    var syncFolder: String {
        switch self {
        case .bios: "BIOS"
        case .textures: "Texture packs"
        case .manuals: "Manuals"
        }
    }

    var settingKey: String { "cloudSync.extras." + rawValue }
    var defaultOn: Bool { self != .textures }

    var isOn: Bool {
        UserDefaults.standard.object(forKey: settingKey) == nil ? defaultOn : UserDefaults.standard.bool(forKey: settingKey)
    }

    var title: String {
        switch self {
        case .bios: "BIOS and system files"
        case .textures: "HD texture packs"
        case .manuals: "Manuals"
        }
    }

    /// Where the files are on this device; entries are paths relative to it.
    var localRoot: URL {
        switch self {
        case .bios: SystemFile.system
        case .textures: TexturePacks.filesFolder
        case .manuals: ManualFolder.url
        }
    }

    /// Switch files travel with the BIOS under "Switch/", in the layout Ryujinx and MeloNX share, so the PC can put them
    /// straight into its Ryujinx folder: system/prod.keys, system/title.keys, and the installed firmware's
    /// bis/system/Contents/registered/<id>.nca/00. Only the player's own installed files; no caches, saves or shaders.
    static let switchPrefix = "Switch/"
    static let firmwarePrefix = "Switch/bis/system/Contents/registered/"
    static let switchKeys = ["Switch/system/prod.keys", "Switch/system/title.keys"]

    static func isSwitchFirmware(_ path: String) -> Bool {
        guard path.hasPrefix(firmwarePrefix) else { return false }
        let parts = path.dropFirst(firmwarePrefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard let name = parts.first, name.hasSuffix(".nca"), name.count > 4 else { return false }
        return parts.count == 1 || (parts.count == 2 && parts[1] == "00")
    }

    /// Where a path of this kind is on this device.
    func localURL(_ path: String) -> URL {
        if self == .bios, path.hasPrefix(Self.switchPrefix) {
            return SwitchCore.dataDirectory.resolvingSymlinksInPath().appendingPathComponent(String(path.dropFirst(Self.switchPrefix.count)))
        }
        return localRoot.resolvingSymlinksInPath().appendingPathComponent(path)
    }

    /// Whether a path under `localRoot` belongs to this kind. BIOS: only the files Settings › System files recognises
    /// at the top of the System folder, and the few folders that hold only the player's own files; never what the
    /// cores write there themselves.
    ///
    /// `installed`: for BIOS, the names Settings › System files shows as installed (`installedBIOSNames`), when this
    /// device lists its own files; nil when a file from another device is checked before it is put in place, where
    /// any plain name at the top of the System folder is taken (it is never written over an existing file).
    func includes(_ path: String, installed: Set<String>? = nil) -> Bool {
        guard SyncedGame.safePath(path) else { return false }
        switch self {
        case .bios:
            if !path.contains("/") { return installed?.contains(path) ?? true }
            if Self.switchKeys.contains(path) || Self.isSwitchFirmware(path) { return true }
            return path.hasPrefix("pcsx2/bios/") && !path.dropFirst("pcsx2/bios/".count).contains("/")
                || ["Azahar/sysdata/aes_keys.txt", "Azahar/sysdata/seeddb.bin", "vita/vita_keys.txt"].contains(path)
        case .textures:
            return path.contains("/") // packs live in console folders; the folder's own read-me stays local
        case .manuals:
            return true
        }
    }

    /// Names Settings › System files shows as installed, at the top of the System folder.
    static func installedBIOSNames() -> Set<String> {
        Set(SystemFile.allCases.flatMap(\.installed)).filter { !$0.contains("/") }
    }
}

/// What one device has of each kind: path (relative to the kind's local folder, "/" separated) -> blob.
struct SyncExtras: Codable, Equatable {
    var bios: [String: SyncBlob] = [:]
    var textures: [String: SyncBlob] = [:]
    var manuals: [String: SyncBlob] = [:]

    init() {}

    /// A kind another device leaves out (Kestrel Lab on Windows lists only BIOS) reads as empty, never as an unreadable catalog.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bios = try container.decodeIfPresent([String: SyncBlob].self, forKey: .bios) ?? [:]
        textures = try container.decodeIfPresent([String: SyncBlob].self, forKey: .textures) ?? [:]
        manuals = try container.decodeIfPresent([String: SyncBlob].self, forKey: .manuals) ?? [:]
    }

    subscript(kind: SyncExtraKind) -> [String: SyncBlob] {
        get {
            switch kind {
            case .bios: bios
            case .textures: textures
            case .manuals: manuals
            }
        }
        set {
            switch kind {
            case .bios: bios = newValue
            case .textures: textures = newValue
            case .manuals: manuals = newValue
            }
        }
    }

    var isEmpty: Bool { bios.isEmpty && textures.isEmpty && manuals.isEmpty }
    var hashes: Set<String> { Set(SyncExtraKind.allCases.flatMap { self[$0].values.map(\.hash) }) }

    var valid: Bool {
        SyncExtraKind.allCases.allSatisfy { kind in
            self[kind].allSatisfy { SyncedGame.safePath($0.key) && $0.value.valid } && SyncBlob.validTotal(self[kind].values)
        }
    }
}
