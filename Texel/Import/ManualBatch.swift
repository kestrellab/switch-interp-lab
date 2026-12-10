import Foundation
import Network
import Observation
import UIKit

/// "Get all missing manuals": looks up every game without a manual on ScreenScraper and saves the manuals it has,
/// within the rules ScreenScraper sets for the player's account:
/// - One request at a time until the first answer reports the account's allowance (`ssuser`), then at most
///   `maxthreads` at once (and never more than 4), spaced by `maxrequestspermin`.
/// - It stops before the day's requests (`requeststoday` / `maxrequestsperday`) or the day's not-found answers
///   (`requestskotoday` / `maxrequestskoperday`) run out, and at once on a quota, overload or "API closed" answer
///   (HTTP 423, 429, 430, 431, 503, or a closed notice). Network errors wait 5, 15 then 45 seconds; a fourth in a row
///   stops. Stopping keeps everything found; starting again later skips the games done.
/// - One search per game, only for games with no manual, on consoles ScreenScraper lists, and not for games it said
///   had none in the last 30 days (`ManualLibrary.recentlyWithoutManual`).
/// - Wi-Fi only unless the player allows cellular, and it stops when the app leaves the screen. Nothing fetched is
///   shared or uploaded anywhere: each manual goes into Manuals › Downloaded on this device.
@MainActor
@Observable
final class ManualBatch {
    static let shared = ManualBatch()

    static let cellularKey = "manuals.batch.cellular"
    /// Requests never run more than this many at once, even when the account allows more.
    static let threadCap = 4

    enum Phase: Equatable {
        case idle, running, finished
    }

    private(set) var phase = Phase.idle
    private(set) var total = 0
    private(set) var done = 0
    private(set) var found = 0
    /// Bytes of the manuals saved in this run.
    private(set) var savedBytes: Int64 = 0
    /// Why the run stopped early, or nil when it went through every game.
    private(set) var stopReason: String?
    /// The account's allowance as last reported.
    private(set) var limits: ScreenScraper.Limits?
    /// True while the network is Wi-Fi or wired (or no answer yet).
    private(set) var onWiFi = true

    @ObservationIgnored private var queue: [Game.ID] = []
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var inFlight = 0
    @ObservationIgnored private var nextStart = Date.distantPast
    @ObservationIgnored private var networkErrors = 0
    @ObservationIgnored private var allowsCellular = false
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var backgroundObserver: NSObjectProtocol?
    @ObservationIgnored private var idleTimerWasDisabled = false

    private init() {}

    var isRunning: Bool { phase == .running }

    // MARK: Choosing

    /// The games a run would look up: not demos, no manual, on a console ScreenScraper lists, not recently without one.
    static func candidates(in library: LibraryStore) -> [Game] {
        let manuals = ManualLibrary.shared
        let skipped = ManualLibrary.recentlyWithoutManual()
        return library.games.filter { game in
            guard !game.isDemo, !skipped.contains(game.id), manuals.url(for: game) == nil else { return false }
            let name = library.fileURL(for: game).lastPathComponent
            return ScreenScraper.systemID(for: game.system, fileName: name) != nil
        }
    }

    // MARK: Network

    /// Starts watching the network (Wi-Fi or not). Called when the sheet opens.
    func watchNetwork() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.status == .satisfied
                && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
                && !path.usesInterfaceType(.cellular)
            DispatchQueue.main.async { self?.networkChanged(wifi: wifi) }
        }
        monitor.start(queue: DispatchQueue(label: "kestrel.manuals.network"))
        self.monitor = monitor
    }

    /// Stops watching when the sheet closes and nothing is running.
    func stopWatchingNetwork() {
        guard !isRunning else { return }
        monitor?.cancel()
        monitor = nil
    }

    private func networkChanged(wifi: Bool) {
        onWiFi = wifi
        if isRunning, !wifi, !allowsCellular { stop(because: "Stopped: the iPhone left Wi-Fi.".localized) }
    }

    // MARK: Running

    func start(_ games: [Game], library: LibraryStore, allowCellular: Bool) {
        guard !isRunning, ManualLibrary.shared.onlineReady else { return }
        allowsCellular = allowCellular
        if !allowCellular && !onWiFi {
            stopReason = "Connect to Wi-Fi, or allow cellular data.".localized
            phase = .finished
            return
        }
        queue = games.map(\.id)
        total = queue.count
        done = 0
        found = 0
        savedBytes = 0
        stopReason = nil
        networkErrors = 0
        inFlight = 0
        nextStart = .distantPast
        phase = .running
        idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled
        // The run carries on while the screen is on; it stops if the app leaves the screen.
        UIApplication.shared.isIdleTimerDisabled = true
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                                    object: nil, queue: .main) { _ in
            Task { @MainActor in
                ManualBatch.shared.stop(because: "Stopped when Kestrel Lab left the screen. Start again to carry on.".localized)
            }
        }
        runTask = Task { @MainActor in
            await self.run(library: library)
        }
    }

    /// Cancel in the sheet.
    func cancel() {
        stop(because: "Cancelled. Start again to carry on; games already looked up are skipped.".localized)
    }

    private func stop(because reason: String) {
        guard isRunning else { return }
        if stopReason == nil { stopReason = reason }
        queue.removeAll()
        runTask?.cancel()
    }

    private func finish() {
        runTask = nil
        queue.removeAll()
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        backgroundObserver = nil
        UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled
        phase = .finished
    }

    private func run(library: LibraryStore) async {
        // The first game alone: its answer tells how many requests may run at once.
        if let first = nextGame() { await process(first, library: library) }
        let threads = max(1, min(limits?.maxThreads ?? 1, Self.threadCap))
        if threads == 1 {
            while let id = nextGame() { await process(id, library: library) }
        } else {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<threads {
                    group.addTask { @MainActor in
                        while let id = self.nextGame() { await self.process(id, library: library) }
                    }
                }
            }
        }
        finish()
    }

    private func nextGame() -> Game.ID? {
        guard isRunning, !Task.isCancelled, !queue.isEmpty else { return nil }
        if let reason = budgetProblem() {
            stop(because: reason)
            return nil
        }
        return queue.removeFirst()
    }

    /// Stops a request short of the account's daily allowance, counting the requests already on their way.
    private func budgetProblem() -> String? {
        guard let limits else { return nil }
        // A game's search and its download: two requests each.
        let pending = inFlight * 2 + 2
        if let used = limits.requestsToday, let most = limits.maxRequestsPerDay, most > 0, used + pending > most {
            return String(format: "Stopped: today's ScreenScraper requests are used up (%lld of %lld). Start again tomorrow to carry on.".localized, used, most)
        }
        if let misses = limits.failuresToday, let most = limits.maxFailuresPerDay, most > 0, misses + inFlight + 1 > most {
            return String(format: "Stopped: today's allowance of games ScreenScraper doesn't know is used up (%lld of %lld). Start again tomorrow to carry on.".localized, misses, most)
        }
        return nil
    }

    /// Waits for this request's turn: requests start at most `maxrequestspermin` a minute, and never closer than a
    /// second apart.
    private func waitTurn() async {
        let perMinute = limits?.maxRequestsPerMinute ?? 0
        let spacing = perMinute > 0 ? max(1.0, 60.0 / Double(perMinute)) : 1.0
        let now = Date()
        let start = max(now, nextStart)
        nextStart = start.addingTimeInterval(spacing)
        let wait = start.timeIntervalSince(now)
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
    }

    private func process(_ id: Game.ID, library: LibraryStore) async {
        let manuals = ManualLibrary.shared
        guard let game = library.games.first(where: { $0.id == id }), manuals.url(for: game) == nil else {
            done += 1
            return
        }
        while manuals.gameRunning && isRunning && !Task.isCancelled { try? await Task.sleep(nanoseconds: 2_000_000_000) }
        await waitTurn()
        guard isRunning, !Task.isCancelled else { return }
        inFlight += 1
        let lookup = await ScreenScraper.lookup(for: game.system, file: library.fileURL(for: game))
        inFlight -= 1
        if let reported = lookup.limits { limits = reported }
        guard isRunning, !Task.isCancelled else { return }
        switch lookup.result {
        case .failure(let failure):
            if !handle(failure, game: game) { return }
        case .success(let medias):
            networkErrors = 0
            await downloadFirst(of: medias, for: game, library: library)
        }
        if isRunning { done += 1 }
    }

    /// The first manual that downloads, best region first; at most two tries.
    private func downloadFirst(of medias: [ScreenScraper.ManualMedia], for game: Game, library: LibraryStore) async {
        for media in medias.prefix(2) {
            guard isRunning, !Task.isCancelled else { return }
            if let problem = Self.spaceProblem(adding: media.size) {
                stop(because: problem)
                return
            }
            await waitTurn()
            guard isRunning, !Task.isCancelled else { return }
            inFlight += 1
            let result = await ScreenScraper.download(media)
            inFlight -= 1
            switch result {
            case .success(let data):
                guard isRunning, !Task.isCancelled else { return }
                if await ManualLibrary.shared.saveDownloaded(data, for: game, library: library) {
                    found += 1
                    savedBytes += Int64(data.count)
                } else {
                    stop(because: "Stopped: a manual couldn't be saved. Check the iPhone's free space.".localized)
                }
                return
            case .failure(let failure):
                if case .noManual = failure { continue }
                _ = handle(failure, game: game)
                return
            }
        }
        ManualLibrary.markNoManual(game.id)
    }

    /// Deals with a failed request. False when the run stops or this game should be tried again later.
    private func handle(_ failure: ScreenScraper.Failure, game: Game) -> Bool {
        switch failure {
        case .noManual, .notFound:
            networkErrors = 0
            ManualLibrary.markNoManual(game.id)
            return true
        case .unsupportedConsole:
            return true
        case .notSetUp:
            stop(because: failure.message)
            return false
        case .login, .busy:
            // Quota, overload or a closed API: stop now, say why, and leave the rest for later.
            stop(because: failure.message + " " + "Start again later to carry on.".localized)
            return false
        case .unreachable:
            networkErrors += 1
            if networkErrors > 3 {
                stop(because: failure.message)
                return false
            }
            // Back off (5, 15, then 45 seconds) and put the game back for another try.
            queue.append(game.id)
            let delay = 5.0 * pow(3.0, Double(networkErrors - 1))
            nextStart = max(nextStart, Date().addingTimeInterval(delay))
            return false
        }
    }

    /// Stops before the iPhone runs short of space: under 500 MB free after this manual.
    private static func spaceProblem(adding size: Int64?) -> String? {
        let values = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage else { return nil }
        let reserve: Int64 = 500 * 1_000_000
        guard free - (size ?? 0) < reserve else { return nil }
        return "Stopped: less than 500 MB of space is free on this iPhone.".localized
    }

    // MARK: Estimate

    /// "About N games → roughly X–Y" from the usual 2–20 MB a manual.
    static func estimate(games: Int) -> String {
        let low = ByteCountFormatter.string(fromByteCount: Int64(games) * 2_000_000, countStyle: .file)
        let high = ByteCountFormatter.string(fromByteCount: Int64(games) * 20_000_000, countStyle: .file)
        return String(format: "Manuals are usually 2–20 MB each; about %lld games → roughly %@–%@ (less, since not every game has one).".localized,
                      games, low, high)
    }
}
