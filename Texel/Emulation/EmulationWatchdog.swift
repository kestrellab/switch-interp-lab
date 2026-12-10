import Foundation
import QuartzCore
import os

/// Kestrel Lab diagnostics for the libretro player: watches the emulation thread and the main thread from a timer of
/// its own, so a stall reaches kestrel-log.txt (`KestrelLog`) even when the thread that writes the other notes is the
/// one that's stuck. The emulation thread only marks what it is doing (`mark`), a few times a frame: a clock read and
/// an unfair lock each, nothing a console can feel.
final class EmulationWatchdog {
    enum Stage: Int, CaseIterable {
        case starting, queuedWork, paused, waitingForCore, core, achievements, rewind, betweenFrames, sleeping, stopped

        /// What the emulation thread is doing, for a sentence in the log.
        var activity: String {
            switch self {
            case .starting: "starting"
            case .queuedWork: "running work handed to it (cheats, save states, settings)"
            case .paused: "paused"
            case .waitingForCore: "waiting for the core (another thread holds it)"
            case .core: "inside the core, running a frame"
            case .achievements: "checking achievements"
            case .rewind: "saving a rewind capture"
            case .betweenFrames: "between frames (diagnostics, battery save)"
            case .sleeping: "waiting for the next frame's time"
            case .stopped: "stopped"
            }
        }

        /// A word for the per-second time summary.
        var short: String {
            switch self {
            case .starting: "start"
            case .queuedWork: "work"
            case .paused: "paused"
            case .waitingForCore: "lock wait"
            case .core: "core"
            case .achievements: "achievements"
            case .rewind: "rewind"
            case .betweenFrames: "between"
            case .sleeping: "sleep"
            case .stopped: "stopped"
            }
        }
    }

    private struct Beat {
        var stage = Stage.starting
        /// When the thread entered `stage`.
        var stageStart = 0.0
        /// Up to when `spent` counts.
        var accountedTo = 0.0
        /// Turns of the run loop, paused ones included.
        var loops = 0
        var spent = [Double](repeating: 0, count: Stage.allCases.count)
    }

    /// A stall long enough to tell the player about (`CheatFreezeWatch`).
    enum Stall {
        /// No frames made for `stallSeconds`.
        case noFrames
        /// The main thread hasn't answered for `stallSeconds`.
        case mainThread
    }

    /// State kept on the watchdog's own queue.
    private struct Watch {
        var lastLoops = -1
        var stalledSeconds = 0
        var mainSilentSeconds = 0
    }

    /// Seconds without a turn of the run loop before it is noted. Long enough that a slow first frame (a big core
    /// booting, shaders compiling) doesn't read as a hang.
    static let stallSeconds = 8
    /// Seconds without an answer from the main thread (the screen and touches frozen) before it is noted.
    static let mainSilentSeconds = 3

    private let beat = OSAllocatedUnfairLock(initialState: Beat())
    private let lastSecond = OSAllocatedUnfairLock(initialState: [Double]())
    private let mainAnswered = OSAllocatedUnfairLock(initialState: true)
    private let queue = DispatchQueue(label: "kestrel.watchdog", qos: .utility)
    /// Main thread only (`start`, `stop`).
    private var timer: DispatchSourceTimer?
    /// Watchdog queue only.
    private var watch = Watch()

    /// Emulation thread: it now does `stage`. `newLoop` counts a turn of the run loop.
    func mark(_ stage: Stage, newLoop: Bool = false) {
        let now = CACurrentMediaTime()
        beat.withLock { (state: inout Beat) in
            let current = state.stage.rawValue
            state.spent[current] += max(0, now - state.accountedTo)
            state.accountedTo = now
            if state.stage != stage {
                state.stage = stage
                state.stageStart = now
            }
            if newLoop { state.loops &+= 1 }
        }
    }

    /// Where the emulation thread's time went in the last whole second, for the other notes' context.
    var lastSecondSummary: String {
        let spent = lastSecond.withLock { $0 }
        guard spent.count == Stage.allCases.count else { return "thread time not measured yet" }
        let parts = Stage.allCases.compactMap { stage -> String? in
            let ms = Int((spent[stage.rawValue] * 1000).rounded())
            return ms > 0 ? "\(stage.short) \(ms) ms" : nil
        }
        return "last second: " + (parts.isEmpty ? "nothing" : parts.joined(separator: ", "))
    }

    /// Starts watching a game. `describe` gives the play time and the settings for a note; `stalled` hears of a long
    /// stall, once each time one reaches `stallSeconds`. Both run on the watchdog's queue. Main thread.
    func start(describe: @escaping () -> (time: String, context: String), stalled: @escaping (Stall) -> Void) {
        stop()
        let now = CACurrentMediaTime()
        beat.withLock { (state: inout Beat) in state = Beat(stageStart: now, accountedTo: now) }
        lastSecond.withLock { $0 = [] }
        mainAnswered.withLock { $0 = true }
        queue.async { self.watch = Watch() }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.tick(describe, stalled) }
        self.timer = timer
        timer.resume()
    }

    deinit { timer?.cancel() }

    /// Main thread.
    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func tick(_ describe: () -> (time: String, context: String), _ stalled: (Stall) -> Void) {
        let now = CACurrentMediaTime()
        let seen = beat.withLock { (state: inout Beat) -> Beat in
            let current = state.stage.rawValue
            state.spent[current] += max(0, now - state.accountedTo)
            state.accountedTo = now
            let copy = state
            for index in state.spent.indices { state.spent[index] = 0 }
            return copy
        }
        lastSecond.withLock { $0 = seen.spent }

        // The emulation thread: a paused or stopped game makes no frames on purpose.
        let progressed = seen.loops != watch.lastLoops
        watch.lastLoops = seen.loops
        let resting = seen.stage == .paused || seen.stage == .stopped
        if progressed || resting {
            if watch.stalledSeconds >= Self.stallSeconds {
                KestrelLog.once("thread.moving", "\(describe().time): frames are made again after \(watch.stalledSeconds) s")
            }
            watch.stalledSeconds = 0
        } else {
            watch.stalledSeconds += 1
            if watch.stalledSeconds == Self.stallSeconds {
                let about = describe()
                let mainState = watch.mainSilentSeconds > 0 ? "not answering for \(watch.mainSilentSeconds) s" : "answering"
                KestrelLog.once("thread.stalled", "\(about.time): no frames made for \(Self.stallSeconds) s: the emulation thread has been \(seen.stage.activity) for \(Int(now - seen.stageStart)) s; main thread \(mainState) · \(about.context)")
                stalled(.noFrames)
            }
        }

        // The main thread: asked once a second, answered when it gets to it.
        if mainAnswered.withLock({ $0 }) {
            if watch.mainSilentSeconds >= Self.mainSilentSeconds {
                KestrelLog.once("main.answering", "\(describe().time): the main thread answers again after \(watch.mainSilentSeconds) s")
            }
            watch.mainSilentSeconds = 0
            mainAnswered.withLock { $0 = false }
            DispatchQueue.main.async { [mainAnswered] in mainAnswered.withLock { $0 = true } }
        } else {
            watch.mainSilentSeconds += 1
            if watch.mainSilentSeconds == Self.mainSilentSeconds {
                let about = describe()
                KestrelLog.once("main.stalled", "\(about.time): the main thread hasn't answered for \(Self.mainSilentSeconds) s (the app's screen and touches are frozen); the emulation thread is \(seen.stage.activity), \(progressed ? "still making frames" : "making no frames") · \(about.context)")
            }
            // A short wait (a big save state, a slow menu) isn't a freeze: only a long one is passed on.
            if watch.mainSilentSeconds == Self.stallSeconds { stalled(.mainThread) }
        }
    }
}
