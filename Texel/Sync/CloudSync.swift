import AuthenticationServices
import Observation
import UIKit

extension Notification.Name {
    static let texelLibraryContentsChanged = Notification.Name("TexelLibraryContentsChanged")
}

@MainActor @Observable
final class CloudSync {
    private(set) var connection: SyncConnection?
    private(set) var lastSync: Date?
    private(set) var automatic = true
    private(set) var isWorking = false
    private(set) var signingIn = false
    private(set) var status = ""
    private(set) var problem: String?
    private(set) var conflicts: [SyncConflict] = []
    /// iCloud (automatic) on this device: nil until checked.
    private(set) var icloud: ICloudContainer.Status?
    private(set) var checkingICloud = false
    /// Once, for a player who syncs through a chosen folder: offer to move to iCloud (automatic). Never switched silently.
    var offerICloud = false
    @ObservationIgnored private weak var library: LibraryStore?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var players = Set<UUID>()
    @ObservationIgnored private var active = false
    @ObservationIgnored private var retry = false
    @ObservationIgnored private let signIn = CloudSignIn()
    /// A first launch: no sync settings and nothing recorded by the onboarding or What's New.
    @ObservationIgnored private var freshInstall = false
    private static let defaultKey = "kestrel.icloudDefault.v1"
    private static let offerKey = "kestrel.icloudOffer.v1"

    private struct Settings: Codable {
        var connection: SyncConnection?
        var automatic: Bool
        var lastSync: Date?
    }

    private static var settingsURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("CloudSync/settings.json")
    }

    init() {
        guard FileManager.default.fileExists(atPath: Self.settingsURL.path) else {
            let defaults = UserDefaults.standard
            freshInstall = !defaults.bool(forKey: Self.defaultKey) && !defaults.bool(forKey: "onboarding.done")
                && defaults.string(forKey: "whatsNew.lastShownVersion") == nil
            return
        }
        do {
            let saved = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: Self.settingsURL))
            connection = saved.connection
            automatic = saved.automatic
            lastSync = saved.lastSync
        } catch { problem = error.localizedDescription }
    }

    private func persist() throws {
        var directory = Self.settingsURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let settings = Settings(connection: connection, automatic: automatic, lastSync: lastSync)
        try JSONEncoder().encode(settings).write(to: Self.settingsURL, options: .atomic)
    }

    func attach(_ library: LibraryStore) {
        self.library = library
        let fresh = freshInstall && library.games.isEmpty
        freshInstall = false
        schedule()
        Task {
            await refreshICloud()
            if fresh {
                // New installs sync through iCloud (automatic) when it's available. Otherwise the player chooses later.
                UserDefaults.standard.set(true, forKey: Self.defaultKey)
                if icloud == .available, connection == nil {
                    do { try connect(SyncConnection(service: .icloud)) } catch { problem = error.localizedDescription }
                }
            } else if connection?.service == .folder, icloud == .available, players.isEmpty,
                      !UserDefaults.standard.bool(forKey: Self.offerKey) {
                offerICloud = true
            }
        }
    }
    func foreground(_ value: Bool) {
        active = value
        if value { schedule(); Task { await refreshICloud() } } else { scheduled?.cancel(); work?.cancel() }
    }

    /// Whether iCloud (automatic) can be used on this device right now.
    func refreshICloud() async {
        icloud = await ICloudContainer.check()
    }

    func beginPlaying(_ id: UUID) {
        players.insert(id)
        scheduled?.cancel()
        work?.cancel()
    }
    func endPlaying(_ id: UUID) { players.remove(id); schedule() }
    /// Whether a game is open, so nothing else takes over the screen.
    var isPlaying: Bool { !players.isEmpty }
    func libraryChanged() { work?.cancel(); schedule() }

    func setAutomatic(_ value: Bool) {
        automatic = value
        do { try persist() } catch { problem = error.localizedDescription }
        if value { schedule() } else { scheduled?.cancel() }
    }

    private func schedule() {
        scheduled?.cancel()
        guard active, automatic, connection != nil, players.isEmpty else { return }
        scheduled = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            if work != nil { retry = true } else { syncNow() }
        }
    }

    func chooseFolder(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { problem = "Files did not grant access to that folder."; return }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            let path = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
            guard !path.starts(with: URL.documentsDirectory.resolvingSymlinksInPath().pathComponents) else {
                throw SyncProblem("Choose a cloud folder outside Kestrel Lab’s local game library.")
            }
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            try connect(SyncConnection(service: .folder, bookmark: bookmark, folderName: url.lastPathComponent))
        } catch { problem = error.localizedDescription }
    }

    /// iCloud Sync: the same folder sync, in Kestrel Lab's own iCloud container, so there is no folder to choose.
    func connectICloud() {
        guard !checkingICloud else { return }
        checkingICloud = true
        Task {
            await refreshICloud()
            checkingICloud = false
            guard usableICloud() else { return }
            do { try connect(SyncConnection(service: .icloud)) } catch { problem = error.localizedDescription }
        }
    }

    /// Moves a folder-sync player to iCloud (automatic). Games and saves stay on this device and in the old folder,
    /// which the player can delete once every device has switched.
    func switchToICloud() {
        guard connection?.service == .folder, !checkingICloud else { return }
        offerICloud = false
        UserDefaults.standard.set(true, forKey: Self.offerKey)
        checkingICloud = true
        Task {
            await refreshICloud()
            checkingICloud = false
            guard usableICloud() else { return }
            guard work == nil else { problem = "Wait for the current sync to finish, then switch to iCloud."; return }
            disconnect()
            guard connection == nil else { return }
            do { try connect(SyncConnection(service: .icloud)) } catch { problem = error.localizedDescription }
        }
    }

    func declineICloudOffer() {
        offerICloud = false
        UserDefaults.standard.set(true, forKey: Self.offerKey)
    }

    private func usableICloud() -> Bool {
        switch icloud {
        case .available: return true
        case .notSetUp: problem = ICloudContainer.notSetUpMessage
        case .unavailable, nil: problem = ICloudContainer.unavailableMessage
        }
        return false
    }

    func connectAccount(_ service: SyncService) async {
        guard !signingIn, !isWorking else { return }
        signingIn = true
        defer { signingIn = false }
        do {
            let new = try await signIn.connect(service)
            do { try connect(new) } catch { SyncCredentials.forget(new.id); throw error }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
        } catch { problem = error.localizedDescription }
    }

    /// Wi-Fi sync: pairs with a PC found on the network (or typed in by address) using the code it shows.
    func connectPC(_ found: WifiSync.Found?, address: String?, code: String) async {
        guard !signingIn, !isWorking, connection == nil else { return }
        signingIn = true
        defer { signingIn = false }
        let id = UUID()
        do {
            let host: String
            if let found { host = try await WifiSync.resolve(found.endpoint) }
            else if let address = address?.trimmingCharacters(in: .whitespaces), !address.isEmpty { host = address }
            else { throw SyncProblem("Choose your PC or type its address.") }
            let result = try await WifiSync.pair(host: host, code: code, phone: id, name: UIDevice.current.name)
            try SyncCredentials.save(result.key.base64EncodedString(), id: id)
            do { try connect(SyncConnection(id: id, service: .wifi, folderName: found?.name ?? result.pc, host: host)) }
            catch { SyncCredentials.forget(id); throw error }
        } catch { problem = error.localizedDescription }
    }

    private func connect(_ new: SyncConnection) throws {
        guard connection == nil, work == nil else { throw SyncProblem("Disconnect the current service before choosing another.") }
        connection = new
        lastSync = nil
        do { try persist() } catch { connection = nil; throw error }
        problem = nil
        syncNow()
    }

    func disconnect() {
        guard let old = connection, work == nil else { return }
        scheduled?.cancel()
        let date = lastSync
        connection = nil
        lastSync = nil
        do { try persist() } catch { connection = old; lastSync = date; problem = error.localizedDescription; return }
        SyncCredentials.forget(old.id)
        try? FileManager.default.removeItem(at: Self.settingsURL.deletingLastPathComponent().appendingPathComponent(old.id.uuidString + ".json"))
        try? FileManager.default.removeItem(at: Self.settingsURL.deletingLastPathComponent().appendingPathComponent("Transfers-" + old.id.uuidString))
        conflicts = []
        problem = nil
        status = ""
    }

    func stop() { scheduled?.cancel(); retry = false; work?.cancel() }

    func syncNow(restoreRemoved: Bool = false, choice: SyncChoice? = nil) {
        guard let connection, let library, work == nil, players.isEmpty else { return }
        scheduled?.cancel()
        isWorking = true
        problem = nil
        status = "Checking cloud library"
        let games = library.games, root = library.gamesDirectory, device = UIDevice.current.name
        work = Task {
            defer {
                isWorking = false
                work = nil
                status = ""
                if retry { retry = false; schedule() }
            }
            do {
                let result = try await Self.synchronize(connection, store: library, games: games, root: root, device: device,
                                                        restore: restoreRemoved, choice: choice) { self.status = $0 }
                conflicts = result.conflicts
                lastSync = Date()
                try persist()
                if let warning = result.warning { problem = warning }
            } catch {
                if !Task.isCancelled { problem = ICloudContainer.explain(error).localizedDescription }
            }
        }
    }

    private nonisolated static func synchronize(_ connection: SyncConnection, store: LibraryStore, games: [Game], root: URL, device: String,
                                                restore: Bool, choice: SyncChoice?,
                                                status: @MainActor (String) -> Void) async throws -> (conflicts: [SyncConflict], warning: String?) {
        try SaveStateStore.finishWritesForSync()
        WiiUSession.finishWritesForSync()
        try Task.checkCancellation()
        let storage: SyncStorage
        if connection.service == .folder {
            guard let bookmark = connection.bookmark else { throw SyncProblem("Reconnect your sync folder in Settings.") }
            storage = try FolderSyncStorage(bookmark: bookmark)
        } else if connection.service == .icloud {
            // Looked up off the main thread: the first call can wait for iCloud to set the container up. The same
            // container and Documents/Kestrel Lab Sync folder as the first iCloud Sync builds, so nothing moves.
            guard ICloudContainer.signedIn else { throw SyncProblem(ICloudContainer.unavailableMessage) }
            guard let documents = ICloudContainer.documents() else { throw SyncProblem(ICloudContainer.notSetUpMessage) }
            storage = ICloudSyncStorage(documents: documents)
        } else if connection.service == .wifi {
            storage = try await WifiSyncStorage(connection)
        } else { storage = AccountSyncStorage(connection) }
        let disk = try SyncDisk(support: .applicationSupportDirectory, games: root, writer: connection.id)
        let engine = SyncEngine(storage: storage, disk: disk, writer: connection.id, deviceName: device)
        let conflicts = try await engine.run(store: store, games: games, restoreRemoved: restore, choice: choice, status: status)
        return (conflicts, (storage as? ICloudSyncStorage)?.warning)
    }
}
