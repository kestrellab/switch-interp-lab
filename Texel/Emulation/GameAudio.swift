import AVFoundation
import os

/// Plays the core's audio. The core pushes 16-bit stereo frames into a ring buffer and an AVAudioSourceNode drains it.
/// The app's audio session stays `.ambient` with mixWithOthers, so a music app keeps playing underneath.
final class GameAudio {
    /// Output gain, 0 to 1. Driven by the Game level in the quick menu.
    var gain: Float = 1
    /// Frames received from the core since start, for diagnostics.
    private(set) var totalFrames = 0

    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode?
    private var lock = os_unfair_lock()
    private let capacity = 16_384
    private var ring: [Int16]
    private var readIndex = 0
    private var count = 0
    /// Sound latency (`SoundLatency`): the frames the ring aims to hold, 0 for Automatic, where the ring plays whatever
    /// it holds exactly as before. Guarded by `lock`.
    private var targetFrames = 0
    /// With a target: playback has the target queued and is draining. Cleared by a flush or the ring running dry.
    private var primed = false
    /// With a target: the queue's smoothed level (`pacingAdjustment`). Guarded by `lock`.
    private var level = 0.0

    init() {
        ring = [Int16](repeating: 0, count: capacity * 2)
    }

    func start(sampleRate: Double) {
        guard node == nil, sampleRate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return }
        let source = AVAudioSourceNode { [unowned self] _, _, frameCount, bufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            let left = buffers[0].mData?.assumingMemoryBound(to: Float.self)
            let right = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
            let scale = self.gain / 32_768
            os_unfair_lock_lock(&self.lock)
            if self.targetFrames > 0 {
                self.drainTowardTarget(left: left, right: right, frames: Int(frameCount), scale: scale)
            } else {
                for frame in 0..<Int(frameCount) {
                    if self.count > 0 {
                        left?[frame] = Float(self.ring[self.readIndex * 2]) * scale
                        right?[frame] = Float(self.ring[self.readIndex * 2 + 1]) * scale
                        self.readIndex = (self.readIndex + 1) % self.capacity
                        self.count -= 1
                    } else {
                        left?[frame] = 0
                        right?[frame] = 0
                    }
                }
            }
            os_unfair_lock_unlock(&self.lock)
            return noErr
        }
        node = source
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        try? engine.start()
    }

    /// Picture in Picture (GamePictureInPicture): with the playback category, a running engine keeps the app awake in
    /// the background even when it only plays silence, so it is paused while the app is away without the window.
    func suspendOutput() {
        if engine.isRunning { engine.pause() }
    }

    func resumeOutput() {
        if node != nil, !engine.isRunning { try? engine.start() }
    }

    func stop() {
        engine.stop()
        if let node { engine.detach(node) }
        node = nil
    }

    /// Called on the emulation thread. When the buffer is full (fast-forward) the oldest audio is dropped.
    func push(_ samples: UnsafePointer<Int16>, frames: Int) {
        os_unfair_lock_lock(&lock)
        for frame in 0..<frames {
            if count == capacity {
                readIndex = (readIndex + 1) % capacity
                count -= 1
            }
            let writeIndex = (readIndex + count) % capacity
            ring[writeIndex * 2] = samples[frame * 2]
            ring[writeIndex * 2 + 1] = samples[frame * 2 + 1]
            count += 1
        }
        totalFrames += frames
        if targetFrames > 0 && count > targetFrames * 2 {
            // Far past the target (after fast-forward, or a core that sent a burst): the oldest sound goes in one cut
            // instead of the queue taking many seconds to drain back by pacing alone.
            let extra = count - targetFrames
            readIndex = (readIndex + extra) % capacity
            count -= extra
        }
        os_unfair_lock_unlock(&lock)
    }

    func flush() {
        os_unfair_lock_lock(&lock)
        count = 0
        primed = false
        os_unfair_lock_unlock(&lock)
    }

    // MARK: Sound latency

    /// Sets the queue to aim for (`SoundLatency`); nil is Automatic. Any thread.
    func setLatency(milliseconds: Int?, sampleRate: Double) {
        var frames = 0
        if let milliseconds, sampleRate > 0 {
            let wanted = Int(Double(milliseconds) * sampleRate / 1000)
            frames = max(1, min(wanted, capacity / 2))
        }
        os_unfair_lock_lock(&lock)
        targetFrames = frames
        primed = false
        level = Double(frames)
        os_unfair_lock_unlock(&lock)
    }

    /// The render callback with a target, holding `lock`: silence until the target is queued, then the queue plays;
    /// running dry waits for the target again rather than stuttering on every late frame.
    private func drainTowardTarget(left: UnsafeMutablePointer<Float>?, right: UnsafeMutablePointer<Float>?,
                                   frames: Int, scale: Float) {
        if !primed && count >= targetFrames { primed = true }
        for frame in 0..<frames {
            if primed && count > 0 {
                left?[frame] = Float(ring[readIndex * 2]) * scale
                right?[frame] = Float(ring[readIndex * 2 + 1]) * scale
                readIndex = (readIndex + 1) % capacity
                count -= 1
            } else {
                left?[frame] = 0
                right?[frame] = 0
            }
        }
        if count == 0 { primed = false }
    }

    /// Emulation thread, once a frame, only with a target: seconds to add to (or, negative, take from) the wait before
    /// the next frame so the queue settles at the target. At most half a percent of a frame, which no one can hear or
    /// see, as RetroArch's dynamic rate control; it steers the game's speed instead of resampling its sound.
    func pacingAdjustment(frameTime: Double) -> Double {
        os_unfair_lock_lock(&lock)
        let target = targetFrames
        let draining = primed
        if target > 0, draining { level += (Double(count) - level) * 0.05 }
        let smoothed = level
        os_unfair_lock_unlock(&lock)
        guard target > 0, draining else { return 0 }
        let error = min(max((smoothed - Double(target)) / Double(target), -1), 1)
        return frameTime * 0.005 * error
    }
}
