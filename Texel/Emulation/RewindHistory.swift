import CoreGraphics
import Foundation

/// Frame-aligned checkpoints. A snapshot stays immutable while the player scrubs.
final class RewindHistory {
    struct Entry {
        let frame: Int
        let time: Double
        let image: CGImage?
        fileprivate let bytes: Data
        fileprivate let compressed: Bool
        /// False when `image` is the previous capture's picture, shared (long rewind keeps one picture a second).
        fileprivate let ownsImage: Bool

        func restoreData() -> Data? {
            guard compressed else { return bytes }
            guard let decoded = try? (bytes as NSData).decompressed(using: .lz4) else { return nil }
            return decoded as Data
        }

        fileprivate var cost: Int { bytes.count + (ownsImage ? image.map { $0.bytesPerRow * $0.height } ?? 0 : 0) }
    }

    static let interval = 15
    static let budget = 160 << 20
    // Mupen64Plus requests a fixed buffer a little over 16 MiB.
    static let largestState = 20 << 20
    static let maximumEntries = 120

    /// Kestrel Labs rewind for consoles with large states (N64, PSP, Dreamcast): a bigger size limit, and
    /// compression on a background queue so the emulation thread only pays for the copy. Set while no capture runs.
    struct Heavy {
        static let largestState = 96 << 20
    }
    /// Consoles with small states (`GameSystem.longQuickRewind`): up to 3 minutes back (720 captures of 15 frames),
    /// so a player can go back past a spot where the game hung, within the same memory budget. A new picture is kept
    /// every fourth capture (once a second); the captures between show the last one.
    struct Long {
        static let maximumEntries = 720
        static let pictureEvery = 4
    }
    private var maximumEntries = RewindHistory.maximumEntries
    private var pictureEvery = 1
    /// Captures since the last kept picture, and that picture. Touched only by `store` and with no capture running.
    private var sincePicture = 0
    private var lastPicture: CGImage?
    var largestState = RewindHistory.largestState
    var compressesInBackground = false
    private let compressQueue = DispatchQueue(label: "kestrel.rewind.compress", qos: .utility)
    private var compressing = false

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var bytesUsed = 0
    private var unavailable = false
    private var tooSlow = false

    var isUnavailable: Bool { lock.withLock { unavailable } }
    /// Rewind was turned off for this game because saving states slowed it down.
    var wasTooSlow: Bool { lock.withLock { tooSlow } }
    func snapshot() -> [Entry] {
        if compressesInBackground { compressQueue.sync {} }
        return lock.withLock { entries }
    }

    func markTooSlow() {
        lock.withLock { unavailable = true; tooSlow = true }
    }

    func append(_ state: Data, image: CGImage?, frame: Int, fps: Double) {
        guard state.count <= largestState else {
            lock.withLock { unavailable = true }
            KestrelLog.once("rewind.large", "rewind unavailable: a \(state.count >> 10) KiB state is over the \(largestState >> 20) MiB limit")
            return
        }
        if compressesInBackground {
            // One capture at a time: if the last one is still compressing, this one is skipped.
            let start = lock.withLock { () -> Bool in
                guard !compressing else { return false }
                compressing = true
                return true
            }
            guard start else { return }
            compressQueue.async { [self] in
                store(state, image: image, frame: frame, fps: fps)
                lock.withLock { compressing = false }
            }
        } else {
            store(state, image: image, frame: frame, fps: fps)
        }
    }

    private func store(_ state: Data, image: CGImage?, frame: Int, fps: Double) {
        var bytes = state
        if state.count >= 65536, let packed = try? (state as NSData).compressed(using: .lz4), packed.length < state.count {
            bytes = packed as Data
        }
        var picture: CGImage?
        var ownsPicture = true
        if pictureEvery <= 1 {
            picture = image.flatMap(Self.preview)
        } else if sincePicture + 1 < pictureEvery, let lastPicture {
            sincePicture += 1
            picture = lastPicture
            ownsPicture = false
        } else {
            sincePicture = 0
            picture = image.flatMap(Self.preview)
            lastPicture = picture
        }
        let entry = Entry(frame: frame, time: Double(frame) / fps, image: picture,
                          bytes: bytes, compressed: bytes.count < state.count, ownsImage: ownsPicture)
        let full = lock.withLock { () -> (count: Int, seconds: Double, bytes: Int)? in
            entries.append(entry)
            bytesUsed += entry.cost
            var dropped = false
            while bytesUsed > Self.budget || entries.count > maximumEntries {
                bytesUsed -= entries.removeFirst().cost
                dropped = true
            }
            guard dropped, let first = entries.first else { return nil }
            return (entries.count, entry.time - first.time, bytesUsed)
        }
        if let full {
            // Kestrel Lab diagnostics: how far back quick rewind reaches for this game, noted once per game session.
            KestrelLog.once("rewind.full", String(format: "rewind history full: keeps the last %ld captures, %.0f s back, %ld MiB; older ones are dropped",
                                                  full.count, full.seconds, full.bytes >> 20))
        }
    }

    private static func preview(_ image: CGImage) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > 320 else { return image }
        let width = max(1, image.width * 320 / longest), height = max(1, image.height * 320 / longest)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    func keep(through frame: Int) {
        if compressesInBackground { compressQueue.sync {} }
        lock.withLock {
            while let last = entries.last, last.frame > frame {
                bytesUsed -= entries.removeLast().cost
            }
        }
    }

    func clear() {
        if compressesInBackground { compressQueue.sync {} }
        // A game found too slow for rewind stays that way until the session is set up again.
        lock.withLock { entries.removeAll(); bytesUsed = 0; unavailable = tooSlow }
        sincePicture = 0
        lastPicture = nil
    }

    /// Sets up for a game: large-state consoles get the Kestrel Labs limits, small-state ones the long window.
    /// Call with no capture running.
    func configure(heavy: Bool, long: Bool = false) {
        clear()
        largestState = heavy ? Heavy.largestState : Self.largestState
        compressesInBackground = heavy
        let long = long && !heavy
        maximumEntries = long ? Long.maximumEntries : Self.maximumEntries
        pictureEvery = long ? Long.pictureEvery : 1
        lock.withLock { tooSlow = false; unavailable = false }
    }
}

extension GameSystem {
    /// Quick rewind reaches about 3 minutes back (`RewindHistory.Long`) on these consoles, whose states are small and
    /// quick to save. Every other console keeps 30 seconds.
    var longQuickRewind: Bool {
        switch self {
        case .nes, .snes, .gb, .gbc, .gba, .genesis: true
        default: false
        }
    }
}
