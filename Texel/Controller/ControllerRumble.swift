import CoreHaptics
import Foundation
import GameController
import UIKit

/// Kestrel Lab: controller rumble. Libretro cores reach it through RETRO_ENVIRONMENT_GET_RUMBLE_INTERFACE
/// (`LibretroHost`), the Switch through MeloNX patch 0048 (`SwitchSession`). Each player port's strong and weak motor
/// drive that player's controller with Core Haptics: the left handle for the strong motor and the right for the weak
/// one where the controller has both (DualSense, Xbox), else the whole controller (Switch Pro). Player 1 without a
/// controller gets short, gentle taps of the iPhone's Taptic Engine instead, at most a few a second.
///
/// Nothing runs while no game rumbles: the interface is handed out only when rumble is on, a core's call only
/// compares with the last value under a lock, and the haptic engines are made the first time a motor turns.
/// All rumble stops on pause, quit, when the app leaves the foreground and when a controller disconnects.
final class ControllerRumble: @unchecked Sendable {
    static let shared = ControllerRumble()

    /// Settings › Controller rumble (on by default) and its strength (0.1...1, full by default).
    static let enabledKey = "controllerRumble"
    static let strengthKey = "controllerRumble.strength"

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: enabledKey) as? Bool ?? true }

    static func strength(_ defaults: UserDefaults = .standard) -> Double {
        min(1, max(0.1, defaults.object(forKey: strengthKey) as? Double ?? 1))
    }

    /// Whether a game starts with rumble: the switch in Settings and the game's own in Game settings.
    static func isOn(for preferences: GamePreferences, defaults: UserDefaults = .standard) -> Bool {
        isEnabled(defaults) && preferences.rumbleOff != true
    }

    /// Consoles whose cores rumble, for the per-game switch in Game settings. Any other core that asks gets rumble too.
    static func supports(_ system: GameSystem) -> Bool {
        [.n64, .ps1, .ps2, .gamecube, .wii, .dreamcast, .gba, .nintendoSwitch].contains(system)
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.kestrellab.rumble", qos: .userInitiated)

    // Guarded by `lock`.
    private var on = false
    private var paused = false
    private var appActive = true
    /// The Switch reads the current controller (`GameInput.poll`), not player seats.
    private var followsCurrentController = false
    private var gain: Float = 1
    private var seats: [GCController?] = [nil, nil, nil, nil]
    /// Strong (x) and weak (y) motor per port, 0...1, as the core last asked.
    private var levels = [SIMD2<Float>](repeating: .zero, count: 4)
    private var applyQueued = false

    // Only on `queue`.
    private var controllers: [ObjectIdentifier: ControllerMotors] = [:]
    private var phonePulse: DispatchSourceTimer?
    private var phoneLevel: Float = 0
    private var phoneSince: TimeInterval = 0
    private lazy var phoneHasHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.setAppActive(false)
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.setAppActive(false)
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.setAppActive(true)
        }
        center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: nil) { [weak self] note in
            guard let self, let controller = note.object as? GCController else { return }
            let id = ObjectIdentifier(controller)
            // Everything stops; the core asks again for what it wants, on the controllers still there.
            self.lock.withLock { self.levels = [SIMD2<Float>](repeating: .zero, count: 4) }
            self.queue.async {
                self.controllers.removeValue(forKey: id)?.shutDown()
                self.apply()
            }
        }
    }

    /// Whether the running game has rumble (the libretro interface is handed out only then).
    var isOn: Bool { lock.withLock { on } }

    /// A game is starting. `on` is `isOn(for:)`; nothing rumbles until the core asks.
    func begin(on: Bool, followsCurrentController: Bool = false) {
        let gain = Float(Self.strength())
        lock.withLock {
            self.on = on
            self.paused = false
            self.followsCurrentController = followsCurrentController
            self.gain = gain
            self.levels = [SIMD2<Float>](repeating: .zero, count: 4)
        }
        // Off, there is nothing to do: the previous game's `end()` already stopped everything.
        if on { scheduleApply() }
    }

    /// The game closed: everything stops and the haptic engines are let go.
    func end() {
        lock.withLock {
            on = false
            paused = false
            levels = [SIMD2<Float>](repeating: .zero, count: 4)
        }
        queue.async {
            for motors in self.controllers.values { motors.shutDown() }
            self.controllers.removeAll()
            self.stopPhone()
            self.phoneLevel = 0
        }
    }

    /// Pausing stops every motor; the core asks again for what it wants once it runs.
    func setPaused(_ value: Bool) {
        let changed = lock.withLock {
            guard paused != value else { return false }
            paused = value
            if value { levels = [SIMD2<Float>](repeating: .zero, count: 4) }
            return on
        }
        if changed { scheduleApply() }
    }

    /// The controller in each player port (libretro), kept by `EmulatorSession` as its seats change.
    func setSeats(_ controllers: [GCController?]) {
        var seats = Array(controllers.prefix(4))
        seats += repeatElement(nil, count: 4 - seats.count)
        let changed = lock.withLock {
            guard !zip(seats, self.seats).allSatisfy({ $0 === $1 }) else { return false }
            self.seats = seats
            return on
        }
        if changed { scheduleApply() }
    }

    /// Settings changed: the strength applies at once; turning rumble off stops it.
    func reloadSettings() {
        let enabled = Self.isEnabled(), gain = Float(Self.strength())
        lock.withLock {
            self.gain = gain
            if !enabled {
                on = false
                levels = [SIMD2<Float>](repeating: .zero, count: 4)
            }
        }
        scheduleApply()
    }

    /// From a core, on any thread: one or both motors of a player port, 0...1 (nil leaves that motor as it is).
    @discardableResult
    func set(port: Int, strong: Float?, weak: Float?) -> Bool {
        guard port >= 0 && port < 4 else { return false }
        lock.lock()
        guard on else { lock.unlock(); return false }
        var level = levels[port]
        if let strong { level.x = strong.isFinite ? min(1, max(0, strong)) : 0 }
        if let weak { level.y = weak.isFinite ? min(1, max(0, weak)) : 0 }
        guard !paused, appActive, level != levels[port] else { lock.unlock(); return true }
        levels[port] = level
        let schedule = !applyQueued
        applyQueued = true
        lock.unlock()
        if schedule { queue.async { self.apply() } }
        return true
    }

    private func setAppActive(_ active: Bool) {
        let changed = lock.withLock {
            guard appActive != active else { return false }
            appActive = active
            if !active { levels = [SIMD2<Float>](repeating: .zero, count: 4) }
            return true
        }
        if changed { scheduleApply() }
    }

    private func scheduleApply() {
        let schedule = lock.withLock {
            let first = !applyQueued
            applyQueued = true
            return first
        }
        if schedule { queue.async { self.apply() } }
    }

    // MARK: On `queue`

    private func apply() {
        lock.lock()
        applyQueued = false
        let live = on && !paused && appActive
        let levels = live ? self.levels : [SIMD2<Float>](repeating: .zero, count: 4)
        let follows = followsCurrentController
        var seats = self.seats
        let gain = self.gain
        lock.unlock()
        let connected = GCController.controllers()
        if follows { seats = [GCController.current ?? connected.first, nil, nil, nil] }
        // A controller that just disconnected can still sit in a seat until the session hears of it.
        seats = seats.map { seat in seat.flatMap { pad in connected.contains(where: { $0 === pad }) ? pad : nil } }
        var used = Set<ObjectIdentifier>()
        for port in 0..<4 {
            let level = levels[port] * gain
            guard let controller = seats[port] else {
                if port == 0 { setPhone(max(level.x, level.y)) }
                continue
            }
            if port == 0 { setPhone(0) }
            let id = ObjectIdentifier(controller)
            guard used.insert(id).inserted else { continue }
            if let motors = controllers[id] {
                motors.play(level)
            } else if level != .zero, let haptics = controller.haptics {
                let motors = ControllerMotors(haptics: haptics, queue: queue)
                controllers[id] = motors
                motors.play(level)
            }
        }
        for (id, motors) in controllers where !used.contains(id) { motors.play(.zero) }
    }

    /// The iPhone's own Taptic Engine for player 1 without a controller: a gentle tap when rumble starts, then a few a
    /// second for at most 1.5 s, so a game that keeps rumbling (an idling engine) doesn't buzz the phone without end.
    private func setPhone(_ level: Float) {
        guard phoneHasHaptics else { return }
        let level: Float = level < 0.05 ? 0 : level
        guard level != phoneLevel else { return }
        phoneLevel = level
        guard level > 0 else { stopPhone(); return }
        guard phonePulse == nil else { return }
        phoneSince = ProcessInfo.processInfo.systemUptime
        tapPhone()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.15, repeating: 0.15)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if self.phoneLevel > 0, ProcessInfo.processInfo.systemUptime - self.phoneSince < 1.5 {
                self.tapPhone()
            } else {
                self.stopPhone()
            }
        }
        timer.resume()
        phonePulse = timer
    }

    private func stopPhone() {
        phonePulse?.cancel()
        phonePulse = nil
    }

    private func tapPhone() {
        let intensity = CGFloat(min(0.7, 0.25 + 0.5 * phoneLevel))
        DispatchQueue.main.async {
            MainActor.assumeIsolated { PhoneRumble.tap(intensity) }
        }
    }
}

@MainActor
private enum PhoneRumble {
    private static let generator = UIImpactFeedbackGenerator(style: .medium)

    static func tap(_ intensity: CGFloat) {
        generator.impactOccurred(intensity: intensity)
    }
}

/// One controller's motors: the left and right handles where it has both, else the whole controller.
private final class ControllerMotors {
    private let strong: HapticMotor
    private let weak: HapticMotor?

    init(haptics: GCDeviceHaptics, queue: DispatchQueue) {
        let localities = haptics.supportedLocalities
        if localities.contains(.leftHandle) && localities.contains(.rightHandle) {
            strong = HapticMotor(haptics: haptics, locality: .leftHandle, sharpness: 0.15, queue: queue)
            weak = HapticMotor(haptics: haptics, locality: .rightHandle, sharpness: 0.6, queue: queue)
        } else {
            strong = HapticMotor(haptics: haptics, locality: .default, sharpness: 0.3, queue: queue)
            weak = nil
        }
    }

    func play(_ level: SIMD2<Float>) {
        if let weak {
            strong.set(level.x)
            weak.set(level.y)
        } else {
            strong.set(max(level.x, level.y))
        }
    }

    func shutDown() {
        strong.shutDown()
        weak?.shutDown()
    }
}

/// One motor: a looping continuous haptic whose intensity follows the core. Used only on the rumble queue.
private final class HapticMotor {
    private let haptics: GCDeviceHaptics
    private let locality: GCHapticsLocality
    private let sharpness: Float
    private let queue: DispatchQueue
    private var engine: CHHapticEngine?
    private var player: CHHapticAdvancedPatternPlayer?
    private var playing = false
    private var level: Float = 0
    /// The controller can't make this engine: don't try again on every change.
    private var unavailable = false

    init(haptics: GCDeviceHaptics, locality: GCHapticsLocality, sharpness: Float, queue: DispatchQueue) {
        self.haptics = haptics
        self.locality = locality
        self.sharpness = sharpness
        self.queue = queue
    }

    func set(_ value: Float) {
        let value: Float = value < 0.02 ? 0 : min(1, value)
        guard value != level else { return }
        level = value
        if value == 0 {
            if playing { try? player?.stop(atTime: CHHapticTimeImmediate) }
            playing = false
            return
        }
        do {
            if !playing {
                guard let player = try makePlayer() else { return }
                try player.start(atTime: CHHapticTimeImmediate)
                playing = true
            }
            try player?.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: value, relativeTime: 0)],
                                       atTime: CHHapticTimeImmediate)
        } catch {
            // The engine stopped or reset (the controller slept, the app went away): make it again next time.
            player = nil
            engine = nil
            playing = false
            level = 0
        }
    }

    private func makePlayer() throws -> CHHapticAdvancedPatternPlayer? {
        if let player { return player }
        guard !unavailable else { return nil }
        if engine == nil {
            guard let made = haptics.createEngine(withLocality: locality) else {
                unavailable = true
                return nil
            }
            made.playsHapticsOnly = true
            made.isAutoShutdownEnabled = false
            made.stoppedHandler = { [weak self] _ in
                guard let self else { return }
                self.queue.async { [weak self] in self?.engineLost() }
            }
            made.resetHandler = { [weak self] in
                guard let self else { return }
                self.queue.async { [weak self] in self?.engineLost() }
            }
            try made.start()
            engine = made
        }
        guard let engine else { return nil }
        // A continuous event lasts at most 30 s; the player loops it for as long as the motor runs.
        let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
        ], relativeTime: 0, duration: 30)
        let made = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
        made.loopEnabled = true
        player = made
        return made
    }

    private func engineLost() {
        player = nil
        engine = nil
        playing = false
        level = 0
    }

    func shutDown() {
        if playing { try? player?.stop(atTime: CHHapticTimeImmediate) }
        playing = false
        player = nil
        engine?.stoppedHandler = { _ in }
        engine?.resetHandler = {}
        engine?.stop(completionHandler: nil)
        engine = nil
        level = 0
    }
}
