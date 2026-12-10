import Foundation
import QuartzCore

/// What the engine needs from the running game. `EmulatorSession` provides it; every call is on the emulation thread,
/// holding the core lock.
protocol NetplayHost: AnyObject {
    /// Runs one frame of the core with these inputs for ports 1 and 2.
    func netplayRun(_ inputs: (NetInput, NetInput), present: Bool, muted: Bool)
    func netplaySaveState() -> Data?
    func netplayLoadState(_ state: Data) -> Bool
    /// The console's main memory (libretro's SYSTEM_RAM), for checksums.
    func netplayWithMemory<T>(_ body: (UnsafeRawBufferPointer) -> T) -> T?
    func netplayBatteryData() -> Data?
    func netplayLoadBattery(_ data: Data)
}

/// Runs a match's frames: GGPO-style rollback for light cores, delay-based lockstep for heavy ones.
///
/// Thread use: `step` and everything it calls run on the emulation thread. `receive`, `report`, `setRoundTrip` and
/// `friendLeft` come from other threads and only touch what `lock` guards.
final class NetplayEngine {
    enum State: Equatable {
        /// Waiting for the host's start (or, as host, for the game to be ready to send it).
        case starting
        case running
        /// Waiting for the friend's inputs.
        case waiting
        case ended(String)
    }

    /// The in-game badge's figures.
    struct Report: Equatable {
        var state = State.starting
        var mode = Netplay.Mode.rollback
        var delay = 0
        var frame = 0
        /// Rolled-back frames in the last second.
        var rollbackFrames = 0
        var resyncs = 0
    }

    let match: NetplayMatch
    let mode: Netplay.Mode
    private let isHost: Bool
    private(set) var delay: Int
    private weak var host: NetplayHost?
    private let sendMessage: (NetMessage) -> Void
    private let sendBlob: (NetBlob.Kind, Data) -> Void

    // Shared with other threads.
    private let lock = NSLock()
    private var inbox: [NetMessage] = []
    private var roundTrip = 0.1
    private var endReason: String?
    private var published = Report()

    // Emulation thread only.
    private var state = State.starting
    private var frame = 0
    private var local: [Int: NetInput] = [:]
    private var remote: [Int: NetInput] = [:]
    /// The remote input each frame last ran with (rollback), to spot a wrong guess.
    private var used: [Int: NetInput] = [:]
    private var localNewest: Int
    private var remoteConfirmed: Int
    private var remoteAcknowledged: Int
    private var remoteFrame = 0
    private var firstWrong: Int?
    private var states: [(frame: Int, data: Data)]
    private var blobs = NetBlobAssembler()
    private var localHashes: [Int: UInt64] = [:]
    private var remoteHashes: [Int: UInt64] = [:]
    private var sentHashes: Set<Int> = []
    private var rolling: (window: Int, hash: UInt64) = (0, 0)
    private var mismatches = 0
    private var resyncs = 0
    private var rollbackWindow: (start: Double, frames: Int, last: Int) = (0, 0, 0)
    private var startSent = false
    private var skipCounter = 0
    private var lastTrim = 0

    /// Rollback goes back at most this many frames; further ahead than this, the game waits for the friend.
    static let maxRollback = 8
    static let checksumInterval = 120
    /// How much memory a lockstep frame hashes: a GameCube's 24 MB is covered every 120 frames.
    private static let chunkBytes = 256 * 1024

    init(match: NetplayMatch, host: NetplayHost, send: @escaping (NetMessage) -> Void, sendBlob: @escaping (NetBlob.Kind, Data) -> Void) {
        self.match = match
        mode = match.settings.mode
        isHost = match.isHost
        delay = max(1, match.settings.inputDelay)
        self.host = host
        sendMessage = send
        self.sendBlob = sendBlob
        localNewest = delay - 1
        remoteConfirmed = delay - 1
        remoteAcknowledged = delay - 1
        states = Array(repeating: (frame: -1, data: Data()), count: Self.maxRollback + 2)
        published.mode = mode
        published.delay = delay
    }

    // MARK: Other threads

    func receive(_ message: NetMessage) {
        lock.lock()
        inbox.append(message)
        lock.unlock()
    }

    func report() -> Report {
        lock.lock()
        defer { lock.unlock() }
        return published
    }

    func setRoundTrip(_ seconds: Double) {
        lock.lock()
        roundTrip = seconds
        lock.unlock()
    }

    func friendLeft(_ reason: String) {
        lock.lock()
        if endReason == nil { endReason = reason }
        lock.unlock()
    }

    // MARK: Emulation thread

    enum Step {
        /// Frames ran (or the engine waited); carry on next tick.
        case played
        /// The match is over: play on offline, or close.
        case ended(String)
    }

    /// One tick of the emulation loop. `localInput` is this player's controls now.
    func step(localInput: NetInput) -> Step {
        lock.lock()
        let messages = inbox
        inbox.removeAll(keepingCapacity: true)
        let ending = endReason
        lock.unlock()
        if case .ended(let reason) = state { return .ended(reason) }
        if let ending {
            finish(ending)
            return .ended(ending)
        }
        for message in messages { handle(message) }
        if case .ended(let reason) = state { return .ended(reason) }

        if state == .starting {
            startIfReady()
            if state == .starting { publish(); return .played }
        }
        switch mode {
        case .rollback: rollbackTick(localInput)
        case .lockstep: lockstepTick(localInput)
        }
        sendChecksums()
        publish()
        if case .ended(let reason) = state { return .ended(reason) }
        return .played
    }

    private func finish(_ reason: String) {
        state = .ended(reason)
        publish()
    }

    private func publish() {
        let now = CACurrentMediaTime()
        if now - rollbackWindow.start >= 1 {
            rollbackWindow = (now, 0, rollbackWindow.frames)
        }
        lock.lock()
        published.state = state
        published.frame = frame
        published.delay = delay
        published.rollbackFrames = rollbackWindow.last
        published.resyncs = resyncs
        lock.unlock()
    }

    // MARK: Starting

    /// Rollback: the host's state at frame 0 goes to the guest, so both start from the same moment. Lockstep: both
    /// games booted fresh with the same settings; the host sends its battery save (a cartridge's saves) to start.
    private func startIfReady() {
        guard isHost, !startSent, let host else { return }
        var payload = Data()
        var flags: UInt8 = 0
        if mode == .rollback {
            guard let saved = host.netplaySaveState() else {
                // Some cores have no state before their first frame: run one, alone, then send.
                host.netplayRun((NetInput(), NetInput()), present: true, muted: false)
                return
            }
            payload = saved
        } else {
            payload = host.netplayBatteryData() ?? Data()
            flags |= 2
        }
        startSent = true
        sendBlob(.start, Self.pack(frame: 0, flags: flags, body: payload))
        if mode == .rollback { store(payload, for: 0) }
        state = .running
    }

    private func handle(_ message: NetMessage) {
        switch message {
        case .inputs(let packet):
            received(packet)
        case .checksum(let at, let value):
            remoteHashes[Int(at)] = value
            compareHash(Int(at))
        case .blob(let kind, let id, let index, let count, let bytes):
            guard let whole = blobs.add(id: id, index: index, count: count, bytes: bytes),
                  let payload = Self.unpack(whole) else { return }
            if kind == .start, !isHost, state == .starting { started(flags: payload.flags, body: payload.body) }
            if kind == .resync, !isHost { resync(at: payload.frame, state: payload.body) }
        case .control(.desync, _):
            finish("The games fell out of step and couldn't be put back together.".localized)
        default:
            break
        }
    }

    private func started(flags: UInt8, body: Data) {
        guard let host else { return }
        if flags & 2 != 0 {
            if !body.isEmpty { host.netplayLoadBattery(body) }
        } else {
            guard host.netplayLoadState(body) else {
                sendMessage(.control(.bye, argument: NetLeaveReason.failed.rawValue))
                finish("Couldn't load your friend's game state. Both players need the same game and Kestrel Lab build.".localized)
                return
            }
            store(body, for: 0)
        }
        state = .running
    }

    // MARK: Inputs

    /// Samples this frame's controls once, for the frame `delay` later, and sends the newest few.
    private func sampleAndSend(_ input: NetInput) {
        let target = frame + delay
        if target > localNewest {
            local[target] = input
            localNewest = target
        }
        sendInputs()
    }

    private func sendInputs() {
        let first = max(remoteAcknowledged + 1, localNewest - NetInputs.maxCount + 1, 0)
        guard first <= localNewest else {
            sendMessage(.inputs(NetInputs(frame: UInt32(frame), acknowledged: UInt32(max(0, remoteConfirmed)), first: UInt32(localNewest + 1), inputs: [])))
            return
        }
        let inputs = (first...localNewest).map { local[$0] ?? NetInput() }
        sendMessage(.inputs(NetInputs(frame: UInt32(frame), acknowledged: UInt32(max(0, remoteConfirmed)), first: UInt32(first), inputs: inputs)))
    }

    private func received(_ packet: NetInputs) {
        remoteFrame = max(remoteFrame, Int(packet.frame))
        remoteAcknowledged = max(remoteAcknowledged, Int(packet.acknowledged))
        for (offset, input) in packet.inputs.enumerated() {
            let at = Int(packet.first) + offset
            guard at > remoteConfirmed, remote[at] == nil else { continue }
            remote[at] = input
        }
        while let next = remote[remoteConfirmed + 1] {
            remoteConfirmed += 1
            // Rollback: a frame that already ran on a guess that turned out wrong.
            if mode == .rollback, remoteConfirmed < frame, let guess = used[remoteConfirmed], guess != next {
                firstWrong = min(firstWrong ?? remoteConfirmed, remoteConfirmed)
            }
        }
        trim()
    }

    /// Frames 0 to delay-1 run with no buttons on both sides.
    private func localInput(at index: Int) -> NetInput { local[index] ?? NetInput() }

    private func remoteInput(at index: Int) -> NetInput {
        if index <= remoteConfirmed { return remote[index] ?? NetInput() }
        // A guess: the friend still holds what they held last.
        return remote[remoteConfirmed] ?? NetInput()
    }

    /// Ports in player order: the host is player 1.
    private func inputs(at index: Int) -> (NetInput, NetInput) {
        let mine = localInput(at: index), theirs = remoteInput(at: index)
        return isHost ? (mine, theirs) : (theirs, mine)
    }

    private func trim() {
        let keep = min(frame, remoteConfirmed) - 64
        guard keep > 0, keep - lastTrim >= 32 else { return }
        lastTrim = keep
        for key in local.keys where key < keep { local[key] = nil }
        for key in remote.keys where key < keep - 1 { remote[key] = nil }
        for key in used.keys where key < keep { used[key] = nil }
        for key in localHashes.keys where key < keep - 600 { localHashes[key] = nil; sentHashes.remove(key) }
        for key in remoteHashes.keys where key < keep - 600 { remoteHashes[key] = nil }
    }

    // MARK: Rollback

    private func rollbackTick(_ input: NetInput) {
        guard let host else { return }
        if let wrong = firstWrong {
            firstWrong = nil
            replay(from: wrong, host: host)
        }
        // Too far ahead of the friend: wait for their inputs rather than guess further.
        if frame - remoteConfirmed > Self.maxRollback {
            state = .waiting
            sendInputs()
            return
        }
        // Keeping time: the side ahead of the other gives up a frame now and then, so neither has to roll back far.
        lock.lock()
        let trip = roundTrip
        lock.unlock()
        let friendNow = Double(remoteFrame) + trip / 2 * 60
        if Double(frame) - friendNow > 2 {
            skipCounter += 1
            if skipCounter % 4 == 0 {
                state = .waiting
                sendInputs()
                return
            }
        }
        state = .running
        sampleAndSend(input)
        guard let saved = host.netplaySaveState() else {
            finish("This game couldn't save its state for rollback.".localized)
            return
        }
        store(saved, for: frame)
        hashCheckpoint(frame, state: saved)
        let now = inputs(at: frame)
        used[frame] = isHost ? now.1 : now.0
        host.netplayRun(now, present: true, muted: false)
        frame += 1
    }

    /// The friend's real inputs for `start` differ from the guess: back to the state before `start`, then every frame
    /// since again, silently, saving states as it goes.
    private func replay(from start: Int, host: NetplayHost) {
        guard start < frame, let saved = storedState(for: start) else {
            // Too far back to fix here; the checksums will catch it and the host resyncs.
            return
        }
        guard host.netplayLoadState(saved) else { return }
        for index in start..<frame {
            if index > start, let state = host.netplaySaveState() {
                store(state, for: index)
                hashCheckpoint(index, state: state)
            } else if index == start {
                hashCheckpoint(index, state: saved)
            }
            let now = inputs(at: index)
            used[index] = isHost ? now.1 : now.0
            host.netplayRun(now, present: false, muted: true)
        }
        rollbackWindow.frames += frame - start
    }

    private func store(_ state: Data, for index: Int) {
        states[index % states.count] = (index, state)
    }

    private func storedState(for index: Int) -> Data? {
        let slot = states[index % states.count]
        return slot.frame == index ? slot.data : nil
    }

    /// The state at the start of every 120th frame is hashed (the console's memory, or the state itself without it).
    private func hashCheckpoint(_ index: Int, state: Data) {
        guard index > 0, index % Self.checksumInterval == 0, !sentHashes.contains(index) else { return }
        let value = host?.netplayWithMemory { NetHash.memory($0) } ?? NetHash.data(state)
        localHashes[index] = value
    }

    /// The host's state for a frame both sides have every input before, sent to the guest after a mismatch.
    private func sendResync() {
        let target = min(frame - 1, remoteConfirmed + 1)
        guard target >= 0, let saved = storedState(for: target) else { return }
        resyncs += 1
        sendBlob(.resync, Self.pack(frame: target, flags: 0, body: saved))
    }

    /// The guest takes the host's state for `at` and plays its own frames since then again.
    private func resync(at: Int, state saved: Data) {
        guard let host, at <= frame, host.netplayLoadState(saved) else { return }
        resyncs += 1
        store(saved, for: at)
        localHashes = localHashes.filter { $0.key < at }
        remoteHashes = remoteHashes.filter { $0.key < at }
        sentHashes = sentHashes.filter { $0 < at }
        hashCheckpoint(at, state: saved)
        if at < frame {
            // Back to the state just loaded and forward again to now.
            firstWrong = nil
            for index in at..<frame {
                if index > at, let state = host.netplaySaveState() {
                    store(state, for: index)
                    hashCheckpoint(index, state: state)
                }
                let now = inputs(at: index)
                used[index] = isHost ? now.1 : now.0
                host.netplayRun(now, present: false, muted: true)
            }
        }
    }

    // MARK: Lockstep

    private func lockstepTick(_ input: NetInput) {
        guard let host else { return }
        sampleAndSend(input)
        guard remoteConfirmed >= frame else {
            state = .waiting
            return
        }
        state = .running
        // Behind the friend: catch up a frame (unshown) so both stay close.
        let runs = remoteConfirmed >= frame + delay + 2 ? 2 : 1
        for run in 0..<runs where remoteConfirmed >= frame {
            if run > 0 { sampleAndSend(input) }
            host.netplayRun(inputs(at: frame), present: run == runs - 1, muted: false)
            rollingHash(host)
            frame += 1
        }
    }

    /// A slice of memory each frame, all of it over a window of 120 frames: both sides hash the same slices at the same
    /// frames, so the window's hashes match unless the games went different ways.
    private func rollingHash(_ host: NetplayHost) {
        let window = frame / Self.checksumInterval
        let slot = frame % Self.checksumInterval
        if window != rolling.window { rolling = (window, 0) }
        let value: UInt64? = host.netplayWithMemory { memory in
            guard memory.count > 0 else { return 0 }
            let per = min(Self.chunkBytes, (memory.count + Self.checksumInterval - 1) / Self.checksumInterval)
            let start = slot * per
            guard start < memory.count else { return 0 }
            let end = min(memory.count, start + per)
            return NetHash.memory(UnsafeRawBufferPointer(rebasing: memory[start..<end]), seed: UInt64(slot))
        }
        guard let value else { return }
        rolling.hash = (rolling.hash ^ value) &* 0x0000_0100_0000_01B3
        if slot == Self.checksumInterval - 1, window > 0 {
            localHashes[(window + 1) * Self.checksumInterval] = rolling.hash
        }
    }

    // MARK: Checksums

    private func sendChecksums() {
        for (at, value) in localHashes where !sentHashes.contains(at) {
            // Rollback: only once every input before it is known, so it can't change again.
            if mode == .rollback && (at > remoteConfirmed + 1 || at >= frame) { continue }
            sentHashes.insert(at)
            sendMessage(.checksum(frame: UInt32(at), value: value))
            compareHash(at)
        }
    }

    private func compareHash(_ at: Int) {
        guard sentHashes.contains(at), let mine = localHashes[at], let theirs = remoteHashes[at] else { return }
        localHashes[at] = nil
        remoteHashes[at] = nil
        guard mine != theirs else {
            mismatches = 0
            return
        }
        mismatches += 1
        NSLog("kestrel netplay: checksum mismatch at frame %d", at)
        switch mode {
        case .rollback:
            if mismatches > 3 {
                sendMessage(.control(.desync, argument: UInt32(at)))
                finish("The games fell out of step and couldn't be put back together.".localized)
            } else if isHost {
                sendResync()
            }
        case .lockstep:
            // A GameCube's state is too big to send mid-game: the match ends with an explanation.
            sendMessage(.control(.desync, argument: UInt32(at)))
            finish("The games fell out of step (a desync), so the match ended. Check that both players use the same settings and game file.".localized)
        }
    }

    // MARK: Payloads

    /// Flags (bit 0: compressed, bit 1: battery save instead of a state), frame, then the bytes.
    static func pack(frame: Int, flags: UInt8, body: Data) -> Data {
        var writer = NetWriter()
        let compressed = (try? (body as NSData).compressed(using: .lzfse) as Data).flatMap { $0.count < body.count ? $0 : nil }
        writer.u8(flags | (compressed != nil ? 1 : 0))
        writer.u32(UInt32(frame))
        writer.bytes(compressed ?? body)
        return writer.data
    }

    static func unpack(_ data: Data) -> (frame: Int, flags: UInt8, body: Data)? {
        var reader = NetReader(data)
        guard let flags = reader.u8(), let frame = reader.u32() else { return nil }
        var body = reader.rest()
        if flags & 1 != 0 {
            guard let plain = try? (body as NSData).decompressed(using: .lzfse) as Data else { return nil }
            body = plain
        }
        return (Int(frame), flags, body)
    }
}
