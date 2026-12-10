import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import os
import SwiftUI
import UIKit

/// Picture in Picture for games: the running game keeps playing in iOS's floating window while the player is on the
/// Home Screen or in another app, and tapping the window's return button brings them back to it.
///
/// The window shows an `AVSampleBufferDisplayLayer` fed with the core's frames as sample buffers. Frames are copied
/// only while the window is up or about to come up (and, with automatic start armed, at half rate so iOS sees the
/// picture playing); otherwise the emulation thread pays one lock per frame.
///
/// iOS stops GPU work from an app in the background. Games whose frames are made in memory (software-rendered cores)
/// keep running in the window; games the GPU draws (Vulkan, Metal, OpenGL ES cores) pause when the app leaves the
/// screen, as before, unless Kestrel Labs › "Picture in Picture for GPU games" is on to try them.
final class GamePictureInPicture: NSObject {
    static let shared = GamePictureInPicture()

    /// Settings › Picture in Picture when leaving a game. On by default.
    static let automaticKey = "pip.automatic"
    /// Kestrel Labs: also offer the window to games drawn by the GPU (test). Off by default.
    static let gpuGamesKey = "labs.pipGPUGames"
    static var automatic: Bool { UserDefaults.standard.object(forKey: automaticKey) as? Bool ?? true }
    static var gpuGames: Bool { UserDefaults.standard.bool(forKey: gpuGamesKey) }
    static var deviceSupports: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// True while the app is in the background. The player then skips updating its own (hidden) game layers, which
    /// for a screen effect would be GPU work iOS refuses. Main thread.
    static private(set) var appHidden = false

    /// The window is up, or coming up.
    private(set) var isActive = false
    private(set) var isStarting = false

    private let displayLayer = AVSampleBufferDisplayLayer()
    private var controller: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private weak var session: EmulatorSession?
    /// The player's answer to the window's play and pause buttons (true = play: closes the game menu).
    private var setPlaying: ((Bool) -> Void)?
    private var running = false
    /// The player pressed the menu's Picture in Picture button (the audio session must allow it even with automatic
    /// start off).
    private var requested = false
    private var playbackCategory = false

    // Emulation thread ↔ feed queue.
    private struct Feed {
        /// 0: no frames; 1: every second frame (armed for automatic start); 2: every frame (window up).
        var level = 0
        var counter = 0
        /// A frame is being turned into a sample buffer: later ones are dropped until it is done.
        var busy = false
        var hardwareSerial: UInt64 = 0
    }
    private let feed = OSAllocatedUnfairLock(initialState: Feed())
    private let queue = DispatchQueue(label: "kestrel.pip.frames", qos: .userInitiated)
    // Feed queue only.
    private var pool: CVPixelBufferPool?
    private var poolSize = (width: 0, height: 0)

    private override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        var timebase: CMTimebase?
        let clock = CMClockGetHostTimeClock()
        if CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: clock, timebaseOut: &timebase) == noErr,
           let timebase {
            CMTimebaseSetTime(timebase, time: CMClockGetTime(clock))
            CMTimebaseSetRate(timebase, rate: 1)
            displayLayer.controlTimebase = timebase
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(willEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    // MARK: The player

    /// The game the window would show. `setPlaying` answers the window's play/pause buttons.
    func attach(session: EmulatorSession, setPlaying: @escaping (Bool) -> Void) {
        self.session = session
        self.setPlaying = setPlaying
        running = false
        requested = false
        update()
    }

    func detach(_ session: EmulatorSession) {
        guard self.session === session else { return }
        if isActive || isStarting { controller?.stopPictureInPicture() }
        self.session = nil
        setPlaying = nil
        running = false
        requested = false
        isActive = false
        isStarting = false
        update()
        queue.async { [displayLayer] in displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil) }
    }

    /// The game is running (not paused in its menu, rewinding or being rearranged).
    func setRunning(_ running: Bool) {
        guard self.running != running else { return }
        self.running = running
        update()
    }

    /// Why this game can't use the window, or nil when it can.
    var unavailableReason: String? {
        guard Self.deviceSupports else { return "This device doesn't support Picture in Picture." }
        guard let session, session.canFeedPictureInPicture else { return "Picture in Picture isn't available for this game." }
        if session.drawsOnGPU && !Self.gpuGames {
            return "This game is drawn by the GPU, which iOS stops when Kestrel Lab is in the background, so it can't play in Picture in Picture. Kestrel Labs › Picture in Picture for GPU games tries it anyway."
        }
        return nil
    }

    private var supported: Bool { unavailableReason == nil }

    /// Leaving the app (`phase`) keeps the game playing: the window is up or coming up, or iOS is about to start it on
    /// its own (decided while the scene is only inactive; the background phase follows).
    func keepsPlaying(through phase: ScenePhase) -> Bool {
        if isActive || isStarting { return true }
        guard controller?.canStartPictureInPictureAutomaticallyFromInline == true else { return false }
        if phase == .background {
            // iOS may start the window just after the scene reaches the background: give it a moment, then pause
            // into the menu if it didn't.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, Self.appHidden, !(self.isActive || self.isStarting) else { return }
                self.stoppedInBackground()
            }
        }
        return true
    }

    /// The menu's Picture in Picture button. Calls back with a message to show when the window can't open.
    func start(failed: @escaping (String) -> Void) {
        if let reason = unavailableReason { failed(reason); return }
        if isActive || isStarting { return }
        requested = true
        update()
        showStill()
        attemptStart(tries: 20, failed: failed)
    }

    /// The paused game's last picture, so the window has something to show before the game runs again.
    private func showStill() {
        guard let session, let image = session.presentedSoftwareFrame, image.bitsPerPixel == 32,
              image.bytesPerRow == image.width * 4, let data = image.dataProvider?.data as Data?,
              feed.withLock({ (state: inout Feed) -> Bool in
                  guard !state.busy else { return false }
                  state.busy = true
                  return true
              }) else { return }
        let shown = session.frameSize
        let displayWidth = shown.height > 0 ? shown.width * CGFloat(image.height) / shown.height : CGFloat(image.width)
        offer(data, width: image.width, height: image.height, rgba: image.alphaInfo == .noneSkipLast, displayWidth: displayWidth)
    }

    private func attemptStart(tries: Int, failed: @escaping (String) -> Void) {
        guard requested, session != nil else { return }
        if let controller, controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
            return
        }
        guard tries > 0 else {
            requested = false
            update()
            failed("Picture in Picture couldn't start. Try again in a moment.")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.attemptStart(tries: tries - 1, failed: failed) }
    }

    // MARK: The view that holds the layer

    /// Puts the sample buffer layer in `view` (the player's background) and makes the controller the first time.
    fileprivate func host(in view: UIView) {
        if displayLayer.superlayer !== view.layer {
            view.layer.insertSublayer(displayLayer, at: 0)
        }
        layout(in: view)
        guard controller == nil, Self.deviceSupports else { return }
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: displayLayer, playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.requiresLinearPlayback = true
        self.controller = controller
        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.new]) { _, change in
            NSLog("kestrel-pip possible=%d", change.newValue == true ? 1 : 0)
        }
        update()
    }

    fileprivate func layout(in view: UIView) {
        guard displayLayer.superlayer === view.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = view.bounds
        CATransaction.commit()
    }

    // MARK: State

    private func update() {
        let wanted = supported && session != nil
        let armed = wanted && running && Self.automatic
        controller?.canStartPictureInPictureAutomaticallyFromInline = armed
        let level = !wanted ? 0 : (isActive || isStarting || requested) ? 2 : (armed ? 1 : 0)
        feed.withLock {
            $0.level = level
            if level == 0 { $0.busy = false }
        }
        updateAudioSession(playback: wanted && (Self.automatic || requested || isActive || isStarting))
        controller?.invalidatePlaybackState()
    }

    /// PiP needs the playback category (with the audio background mode) so the game's sound and the app keep going in
    /// the background. Otherwise the app keeps its usual ambient category, which follows the Ring/Silent switch.
    private func updateAudioSession(playback: Bool) {
        guard playback != playbackCategory else { return }
        playbackCategory = playback
        // The category is shared with Game sound in Silent Mode (GameAudioSession), which may already hold playback.
        guard GameAudioSession.setPictureInPicture(playback) else { return }
        // A category change can stop the engine; in the background without the window it stays stopped.
        if !Self.appHidden || isActive || isStarting { session?.audio.resumeOutput() }
    }

    @objc private func didEnterBackground() {
        Self.appHidden = true
        update()
        // A game paused in its menu: with nothing to play, iOS can suspend the app (the playback category would
        // otherwise keep it awake playing silence).
        if !(isActive || isStarting) { session?.audio.suspendOutput() }
    }

    @objc private func willEnterForeground() {
        Self.appHidden = false
        session?.audio.resumeOutput()
        // Back in the game itself: the window has done its job.
        if isActive || isStarting { controller?.stopPictureInPicture() }
        update()
    }

    // MARK: Frames (emulation thread)

    /// Whether to send the frame just made. When true, the caller must pass a frame (or nil) to `offer`.
    func wantsFrame(hardware: Bool = false) -> Bool {
        feed.withLock { (state: inout Feed) -> Bool in
            guard state.level > 0, !state.busy else { return false }
            state.counter &+= 1
            // GPU readbacks cost more: at most every second frame in the window.
            let step = (state.level == 1 ? 2 : 1) * (hardware ? 2 : 1)
            guard state.counter % step == 0 else { return false }
            state.busy = true
            return true
        }
    }

    /// A frame of BGRA (or RGBA) pixels, top row first, rows packed. `displayWidth` is the width the picture is
    /// shown at, for cores whose pixels aren't square.
    func offer(_ frame: Data?, width: Int, height: Int, rgba: Bool, displayWidth: CGFloat) {
        guard let frame, width > 0, height > 0, frame.count >= width * height * 4 else {
            feed.withLock { $0.busy = false }
            return
        }
        queue.async { [self] in
            if let sample = makeSample(frame, width: width, height: height, rgba: rgba, displayWidth: displayWidth) {
                let renderer = displayLayer.sampleBufferRenderer
                if renderer.status == .failed { renderer.flush() }
                renderer.enqueue(sample)
            }
            feed.withLock { $0.busy = false }
        }
    }

    /// A hardware-rendered (Kestrel Labs) frame: the copy `texel_hw_present` made, if it is a new one.
    func offerHardwareCapture(displayWidth: (Int, Int) -> CGFloat) {
        var width: UInt32 = 0, height: UInt32 = 0
        let serial = texel_hw_copy_capture(nil, 0, &width, &height)
        let previous = feed.withLock { $0.hardwareSerial }
        guard serial != 0, serial != previous, width > 0, height > 0 else { offer(nil, width: 0, height: 0, rgba: false, displayWidth: 0); return }
        var data = Data(count: Int(width) * Int(height) * 4)
        let copied = data.withUnsafeMutableBytes { texel_hw_copy_capture($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &width, &height) }
        guard copied != 0 else { offer(nil, width: 0, height: 0, rgba: false, displayWidth: 0); return }
        feed.withLock { $0.hardwareSerial = copied }
        offer(data, width: Int(width), height: Int(height), rgba: false, displayWidth: displayWidth(Int(width), Int(height)))
    }

    /// Feed queue. Small pictures are doubled with nearest-neighbour scaling so the window's smoothing keeps pixel art
    /// readable; the alpha byte is set (cores leave the X byte of XRGB at 0).
    private func makeSample(_ frame: Data, width: Int, height: Int, rgba: Bool, displayWidth: CGFloat) -> CMSampleBuffer? {
        let scale = height <= 300 && width <= 640 ? 2 : 1
        let outWidth = width * scale, outHeight = height * scale
        if pool == nil || poolSize.width != outWidth || poolSize.height != outHeight {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: outWidth,
                kCVPixelBufferHeightKey: outHeight,
                kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
                kCVPixelBufferMetalCompatibilityKey: true,
            ]
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, [kCVPixelBufferPoolMinimumBufferCountKey: 3] as CFDictionary,
                                    attributes as CFDictionary, &created)
            pool = created
            poolSize = (outWidth, outHeight)
        }
        guard let pool else { return nil }
        var made: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made) == kCVReturnSuccess, let buffer = made else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            frame.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                guard let input = source.baseAddress else { return }
                for y in 0..<height {
                    let from = input.advanced(by: y * width * 4).assumingMemoryBound(to: UInt32.self)
                    let rowStart = base.advanced(by: y * scale * stride)
                    let to = rowStart.assumingMemoryBound(to: UInt32.self)
                    if scale == 1 {
                        for x in 0..<width {
                            let p = from[x]
                            to[x] = 0xFF00_0000 | (rgba ? ((p & 0x0000_FF00) | ((p & 0xFF) << 16) | ((p >> 16) & 0xFF)) : p)
                        }
                    } else {
                        for x in 0..<width {
                            let p = from[x]
                            let pixel = 0xFF00_0000 | (rgba ? ((p & 0x0000_FF00) | ((p & 0xFF) << 16) | ((p >> 16) & 0xFF)) : p)
                            to[2 * x] = pixel
                            to[2 * x + 1] = pixel
                        }
                        base.advanced(by: (y * scale + 1) * stride).copyMemory(from: rowStart, byteCount: outWidth * 4)
                    }
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        // Cores shown at another aspect (a reported aspect, or the game's Aspect ratio setting) have non-square pixels.
        let shown = Int(displayWidth.rounded())
        if shown > 0, shown != width {
            let aspect: [CFString: Any] = [kCVImageBufferPixelAspectRatioHorizontalSpacingKey: shown,
                                           kCVImageBufferPixelAspectRatioVerticalSpacingKey: width]
            CVBufferSetAttachment(buffer, kCVImageBufferPixelAspectRatioKey, aspect as CFDictionary, .shouldPropagate)
        }
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                           formatDescriptionOut: &format) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format,
                                                       sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}

// MARK: The window's controls and life

extension GamePictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        setPlaying?(playing)
        // The player answers on the next turn of the run loop (the session's phase changes there).
        DispatchQueue.main.async { pictureInPictureController.invalidatePlaybackState() }
    }

    /// A live picture: no timeline to scrub.
    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        session?.phase != .running
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                    completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }
}

extension GamePictureInPicture: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        NSLog("kestrel-pip will start (background=%d)", Self.appHidden ? 1 : 0)
        isStarting = true
        update()
        session?.audio.resumeOutput()
        // Started from the menu's button, or iOS started it while leaving and the player had already paused into the
        // menu: the game plays in the window.
        setPlaying?(true)
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        isStarting = false
        isActive = true
        requested = false
        update()
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        NSLog("kestrel-pip failed to start: %@", error.localizedDescription)
        isStarting = false
        isActive = false
        requested = false
        update()
        if Self.appHidden { stoppedInBackground() }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        NSLog("kestrel-pip stopped (background=%d)", Self.appHidden ? 1 : 0)
        isStarting = false
        isActive = false
        requested = false
        update()
        if Self.appHidden { stoppedInBackground() }
    }

    /// The window closed with the app still in the background: pause into the menu (which writes the battery save)
    /// and let iOS suspend the app.
    fileprivate func stoppedInBackground() {
        setPlaying?(false)
        session?.audio.suspendOutput()
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        // The player is still on screen under the window: nothing to rebuild.
        completionHandler(true)
    }
}

// MARK: SwiftUI

extension View {
    /// The player's hookup: the layer the window takes its picture from (behind everything) and whether the game runs.
    func gamePictureInPicture(running: Bool) -> some View {
        background { PictureInPictureAnchor().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) }
            .onChange(of: running, initial: true) { _, running in GamePictureInPicture.shared.setRunning(running) }
    }
}

private struct PictureInPictureAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> AnchorView { AnchorView() }
    func updateUIView(_ view: AnchorView, context: Context) {}

    final class AnchorView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { GamePictureInPicture.shared.host(in: self) }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            GamePictureInPicture.shared.layout(in: self)
        }
    }
}

/// Settings: Picture in Picture when leaving a game.
struct PictureInPictureSettingsSection: View {
    @AppStorage(GamePictureInPicture.automaticKey) private var automatic = true

    var body: some View {
        if GamePictureInPicture.deviceSupports {
            Section {
                Toggle("Picture in Picture when you leave a game", isOn: $automatic)
            } footer: {
                Text("Go to the Home Screen while a game plays and it keeps playing in a small window, for example to let an arcade game finish setting up. Tap the window to come back. While this is on, game sound plays even with the Ring/Silent switch on silent. Games drawn by the GPU (such as PSP, 3DS, GameCube, Wii, Nintendo 64 and PS2) pause instead, because iOS stops GPU work in the background. The game menu has a Picture in Picture button too.")
            }
        }
    }
}
