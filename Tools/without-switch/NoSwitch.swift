import SwiftUI

// Stands in for the six Switch files in a build without the Switch engine (Tools/without-switch/apply.py). The rest of
// the app compiles against these names; with no engine installed nothing here is ever asked to do real work.

enum SwitchPlayerName {
    static let key = "switchPlayerName"
    static let fallback = "Player"
    static func limited(_ text: String) -> String { String(text.prefix(10)) }
}

enum SwitchController: String, Codable, CaseIterable, Identifiable {
    case pro, handheld, pair
    var id: Self { self }
    var title: String { rawValue }
    var detail: String { "" }
    static let automaticDetail = ""
}

enum SwitchCore {
    static let isInstalled = false
    static let engineReadsTexelSettings = false
    static let dataDirectory = URL.applicationSupportDirectory.appending(path: "Switch", directoryHint: .isDirectory)
    static var keysURL: URL { dataDirectory.appending(path: "system/prod.keys") }
    static func importKeys(_ url: URL) throws { throw CocoaError(.featureUnsupported) }
}

@MainActor
enum SwitchSession {
    static let engineRunning = false
}

enum SwitchGraphicsCache {
    static func size(titleID: UInt64?) -> Int64 { 0 }
    @MainActor static func clear(titleID: UInt64?) throws {}
}

enum SwitchGraphics {
    static let scaleKey = "switch.resolutionScale"
    static let anisotropyKey = "switch.anisotropy"
    static let dockedKey = "switch.docked"
    static let scales: [String] = []
    static let anisotropies: [String] = []
    static let gfxTests: [(id: String, title: String, detail: String)] = []
    static func scaleTitle(_ value: String) -> String { value }
    static func anisotropyTitle(_ value: String) -> String { value }
    static func modeTitle(docked: Bool) -> String { "" }
    static func scaleDetail(_ value: String) -> String? { nil }
    static func anisotropyDetail(_ value: String) -> String? { nil }
    static func modeDetail(docked: Bool) -> String { "" }
    static func defaultScale() -> String? { nil }
    static func defaultAnisotropy() -> String? { nil }
    static func defaultDocked() -> Bool { false }
}

enum SwitchCompressed {
    static let partExtension = "ncz"
    static func isContainer(_ url: URL) -> Bool { false }
    static func convertedName(for url: URL) -> String { url.lastPathComponent }
    static func convertedSize(of url: URL) throws -> Int64 { throw Failure(kind: .unsupported, detail: "") }
    static func convert(_ url: URL, to destination: URL) throws { throw Failure(kind: .unsupported, detail: "") }

    struct Failure: Error {
        enum Kind { case damaged, unsupported, noSpace, cancelled, other }
        let kind: Kind
        let detail: String
    }
}

enum SwitchPackage {
    enum Kind: Equatable {
        case game
        case update(base: UInt64)
        case addOn(base: UInt64)
    }
    struct InstalledUpdate: Equatable {
        let file: URL
        let name: String?
    }
    struct AddOn: Equatable {
        let path: String
        let contents: [String]
        let titleID: UInt64
    }

    static func kind(of url: URL) -> Kind? { nil }
    static func titleID(of url: URL) -> UInt64? { nil }
    static func isComplete(_ url: URL) -> Bool? { nil }
    static func libraryHasGame(_ base: UInt64, switchGameFiles: [URL]) -> Bool? { nil }
    static func installUpdate(_ file: URL, base: UInt64) throws { throw CocoaError(.featureUnsupported) }
    static func installedUpdate(forGame base: UInt64) -> InstalledUpdate? { nil }
    static func removeUpdate(forGame base: UInt64) {}
    @discardableResult
    static func installAddOn(_ file: URL, titleID: UInt64, base: UInt64) throws -> Int { throw CocoaError(.featureUnsupported) }
    static func installedAddOns(forGame base: UInt64) -> [AddOn] { [] }
    static func removeAddOns(forGame base: UInt64) {}
}

/// No Switch save is read, written or installed. `isKey` still knows one by name, so saves that another device put in
/// the sync folder are passed over as valid, not taken for damage.
enum SwitchSaves {
    static let root = "Switch/bis/user/save"
    static let committed = "0"

    struct Owner: Hashable {
        let program: UInt64
        let type: UInt8
        let index: UInt16
        var key: String { String(format: "%016llx-%d-%d", program, Int(type), Int(index)) }
    }

    static func isKey(_ name: String) -> Bool {
        name.range(of: "^[0-9a-f]{16}-[13]-(0|[1-9][0-9]{0,4})$", options: .regularExpression) != nil
    }
    static func owner(of folder: URL) -> Owner? { nil }
    static func folders(in support: URL) throws -> [String: URL] { [:] }
    static func folder(for key: String, in support: URL) -> URL? { nil }
    static func install(key: String, staged: URL, files: Int, in support: URL) throws { throw CocoaError(.featureUnsupported) }
}

struct SwitchPlayerView: View {
    let game: Game
    var body: some View {
        ContentUnavailableView("This build can't play this game", systemImage: "gamecontroller")
    }
}
