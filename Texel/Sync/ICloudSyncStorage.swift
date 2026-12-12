import Foundation

/// Kestrel Lab's own iCloud container. Its Documents folder shows in iCloud Drive as "Kestrel" (NSUbiquitousContainers
/// in project.yml), on iPhone, iPad, Mac and in iCloud for Windows, so the Windows version reads the same
/// Kestrel Lab Sync folder and catalog format as the folder sync.
enum ICloudContainer {
    static let identifier = "iCloud.com.samgoldsteinm.kestrellab"

    enum Status: Equatable {
        case available
        /// No iCloud account on this device, iCloud Drive off, or Kestrel Lab turned off under iCloud Drive.
        case unavailable
        /// iCloud is on, but this build was signed without Kestrel Lab's iCloud container.
        case notSetUp
    }

    static let unavailableMessage = "iCloud isn't available. Sign in to iCloud in the Settings app and turn on iCloud Drive (Settings › your name › iCloud › iCloud Drive), with Kestrel Lab allowed to use it."
    static let notSetUpMessage = "iCloud isn't set up for this build. Choose a folder in Files below instead."
    static let quotaMessage = "Your iCloud storage is full, so some files haven't uploaded. Free up space or add storage in Settings › your name › iCloud, then sync again."
    static let serverMessage = "iCloud can't be reached right now. Check your internet connection and sync again."
    static let notDownloadedMessage = "Some files haven't downloaded from iCloud yet. Keep Kestrel Lab open with an internet connection and sync again."
    static let deviceFullMessage = "This device is out of storage. Free up space in the Settings app, then sync again."

    /// Cheap and safe on any thread: nil when signed out of iCloud or when iCloud Drive is off for this app.
    static var signedIn: Bool { FileManager.default.ubiquityIdentityToken != nil }

    /// The container's Documents folder, or nil when this build has no iCloud entitlement for it.
    /// Blocks while iCloud sets the container up: never call it on the main thread.
    static func documents() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: identifier)?.appendingPathComponent("Documents", isDirectory: true)
    }

    static func check() async -> Status {
        guard signedIn else { return .unavailable }
        let found = await Task.detached(priority: .utility) { ICloudContainer.documents() != nil }.value
        return found ? .available : .notSetUp
    }

    /// Turns iCloud and disk errors into messages a player can act on; other errors pass through.
    static func explain(_ error: Error) -> Error {
        guard !(error is CancellationError), !(error is SyncProblem) else { return error }
        var current: NSError? = error as NSError
        while let ns = current {
            if ns.domain == NSCocoaErrorDomain {
                switch ns.code {
                case 640: return SyncProblem(deviceFullMessage)                  // NSFileWriteOutOfSpaceError
                case 4354: return SyncProblem(quotaMessage)                      // NSUbiquitousFileNotUploadedDueToQuotaError
                case 4355: return SyncProblem(serverMessage)                     // NSUbiquitousFileUbiquityServerNotAvailable
                case 4353: return SyncProblem(notDownloadedMessage)              // NSUbiquitousFileUnavailableError
                default: break
                }
            }
            if ns.domain == NSPOSIXErrorDomain && ns.code == 28 { return SyncProblem(deviceFullMessage) } // ENOSPC
            current = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return error
    }
}

/// The folder sync inside Kestrel Lab's iCloud container (Documents/Kestrel Lab Sync, the same place and format as
/// before), waiting for files iCloud hasn't downloaded yet and explaining iCloud errors.
final class ICloudSyncStorage: SyncStorage {
    private let folder: FolderSyncStorage
    private let fm = FileManager.default
    /// Set when iCloud reports that a file from this device could not upload; shown after the pass.
    private(set) var warning: String?

    init(documents: URL) { folder = FolderSyncStorage(directory: documents) }

    func list() async throws -> [CloudObject] {
        do { return try await folder.list() } catch { throw ICloudContainer.explain(error) }
    }

    func download(_ object: CloudObject, to destination: URL) async throws {
        do {
            try await waitForDownload(folder.root.appendingPathComponent(object.name))
            try await folder.download(object, to: destination)
        } catch { throw ICloudContainer.explain(error) }
    }

    func upload(_ file: URL, name: String, replacing object: CloudObject?) async throws -> CloudObject {
        let uploaded: CloudObject
        do { uploaded = try await folder.upload(file, name: name, replacing: object) } catch { throw ICloudContainer.explain(error) }
        // The copy into the container succeeds even when iCloud is full; iCloud then marks the file with an upload error.
        var url = folder.root.appendingPathComponent(name)
        url.removeAllCachedResourceValues()
        if let failure = (try? url.resourceValues(forKeys: [.ubiquitousItemUploadingErrorKey]))?.ubiquitousItemUploadingError {
            let explained = ICloudContainer.explain(failure)
            warning = (explained as? SyncProblem)?.errorDescription ?? ICloudContainer.quotaMessage
        }
        return uploaded
    }

    func remove(_ object: CloudObject) async throws {
        do { try await folder.remove(object) } catch { throw ICloudContainer.explain(error) }
    }

    func move(_ object: CloudObject, to name: String) async throws -> CloudObject? {
        do { return try await folder.move(object, to: name) } catch { throw ICloudContainer.explain(error) }
    }

    /// A game in iCloud and in the library would be on this device twice. Only files iCloud says it has in full are given
    /// up; one still uploading goes after a later sync.
    func freeLocalCopies(of objects: [CloudObject]) async {
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey,
                                         .ubiquitousItemUploadingErrorKey, .ubiquitousItemHasUnresolvedConflictsKey,
                                         .ubiquitousItemDownloadingStatusKey]
        var freed = 0
        for object in objects {
            if Task.isCancelled { break }
            var url = folder.root.appendingPathComponent(object.name)
            url.removeAllCachedResourceValues()
            guard let values = try? url.resourceValues(forKeys: keys), values.isUbiquitousItem == true,
                  values.ubiquitousItemIsUploaded == true, values.ubiquitousItemIsUploading != true,
                  values.ubiquitousItemUploadingError == nil, values.ubiquitousItemHasUnresolvedConflicts != true,
                  values.ubiquitousItemDownloadingStatus == .current else { continue }
            do { try fm.evictUbiquitousItem(at: url); freed += 1 } catch { SyncLog.write("couldn't free \(object.name): \(error.localizedDescription)") }
        }
        if freed > 0 { SyncLog.write("freed iCloud's local copy of \(freed) files") }
    }

    /// Asks iCloud for the file and waits until it is on this device. Gives up with a clear message rather than
    /// waiting forever while offline; the next sync picks it up again.
    private func waitForDownload(_ file: URL) async throws {
        guard fm.isUbiquitousItem(at: file) else { return }
        try fm.startDownloadingUbiquitousItem(at: file)
        let keys: Set<URLResourceKey> = [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsDownloadingKey,
                                         .ubiquitousItemDownloadingErrorKey, .fileSizeKey]
        let start = Date()
        while true {
            try Task.checkCancellation()
            var url = file
            url.removeAllCachedResourceValues()
            let values = try url.resourceValues(forKeys: keys)
            if values.ubiquitousItemDownloadingStatus == .current { return }
            if let failure = values.ubiquitousItemDownloadingError { throw failure }
            let waited = Date().timeIntervalSince(start)
            // An older copy is on this device and nothing is arriving: use it (catalog generations catch real gaps).
            if values.ubiquitousItemDownloadingStatus == .downloaded, values.ubiquitousItemIsDownloading != true, waited > 5 { return }
            // At least two minutes, more for big files (sync parts are at most 32 MB).
            let limit = max(120, Double(values.fileSize ?? 0) / 250_000)
            if waited > limit { throw SyncProblem(ICloudContainer.notDownloadedMessage) }
            try await Task.sleep(for: .milliseconds(500))
        }
    }
}
