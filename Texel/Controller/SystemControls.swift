import AVFoundation
import MediaPlayer
import Observation
import SwiftUI
import UIKit

/// Screen brightness, system volume and the idle timer, so a controller can change them without touching the phone.
@Observable
final class SystemControls {
    var brightness: Double = 0.5 {
        didSet {
            guard let screen, screen.brightness != CGFloat(brightness) else { return }
            screen.brightness = CGFloat(brightness)
        }
    }

    private(set) var volume: Double = 0.5

    /// Game audio level, the app's side of the mixer. Cores read this as their output gain,
    /// so lowering it lets a music app sit louder against the game.
    var gameLevel: Double = UserDefaults.standard.object(forKey: "gameLevel") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(gameLevel, forKey: "gameLevel") }
    }

    var keepAwake = false {
        didSet { UIApplication.shared.isIdleTimerDisabled = keepAwake }
    }

    /// iOS has no public setter for system volume. MPVolumeView's own slider is the supported control, so we drive that.
    @ObservationIgnored let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 100, height: 40))
    @ObservationIgnored private var volumeObservation: NSKeyValueObservation?

    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.session.role == .windowApplication }?.screen
    }

    func refreshBrightness() {
        if let screen { brightness = Double(screen.brightness) }
    }

    func start() {
        refreshBrightness()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: .mixWithOthers)
        try? session.setActive(true)
        GameAudioSession.noteAmbient()
        volume = Double(session.outputVolume)
        volumeObservation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            DispatchQueue.main.async { self?.volume = Double(value) }
        }
    }

    func setVolume(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        volume = clamped
        let slider = volumeView.subviews.compactMap { $0 as? UISlider }.first
        slider?.setValue(Float(clamped), animated: false)
        slider?.sendActions(for: .valueChanged)
    }

    func nudgeBrightness(_ delta: Double) {
        brightness = min(max(brightness + delta, 0), 1)
    }

    /// System permission prompts deactivate the handset. In-app UIKit alerts can leave it active.
    func adjustPauseShoulder(_ command: PadCommand, appState: UIApplication.State = UIApplication.shared.applicationState) {
        guard appState == .active,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.session.role == .windowApplication && $0.activationState == .foregroundActive }),
              var top = scene.keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        guard !(top is UIAlertController) else { return }
        switch command {
        case .previousTab: nudgeBrightness(-1.0 / 16)
        case .nextTab: nudgeBrightness(1.0 / 16)
        default: break
        }
    }
}

/// The app's audio session category. The app is `.ambient` with mixWithOthers: it follows the Ring/Silent switch and a
/// music app keeps playing underneath. It becomes `.playback` (still mixing with others) only while something needs
/// sound regardless of the switch: Picture in Picture, or a game while Settings › Game sound in Silent Mode is on.
/// Players call `setGameRunning` before their engine starts and after it stops, so the category never changes under a
/// running engine (the Switch engine's own audio, netplay and the libretro output are left alone).
enum GameAudioSession {
    static let silentModeKey = "audio.gameSoundInSilentMode"
    private static var pictureInPicture = false
    /// Game players open now: a closing player can let go a moment late while the next one has already started.
    private static var openGames = 0
    /// The category last set: true for playback. Nil until the app's first setting.
    private static var playback: Bool?

    static var soundInSilentMode: Bool { UserDefaults.standard.bool(forKey: silentModeKey) }

    /// SystemControls set the app's usual ambient category.
    static func noteAmbient() { playback = false }

    /// Main thread. A game player opened (true) or closed (false); each open is matched by one close.
    static func setGameRunning(_ running: Bool) {
        openGames = running ? openGames + 1 : max(0, openGames - 1)
        apply()
    }

    /// Main thread. Returns true when the category changed.
    @discardableResult
    static func setPictureInPicture(_ on: Bool) -> Bool {
        pictureInPicture = on
        return apply()
    }

    @discardableResult
    private static func apply() -> Bool {
        let wanted = pictureInPicture || (openGames > 0 && soundInSilentMode)
        guard wanted != playback else { return false }
        playback = wanted
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(wanted ? .playback : .ambient, options: .mixWithOthers)
        try? audio.setActive(true)
        return true
    }
}

/// Keeps the MPVolumeView in the hierarchy (off screen) so its slider stays live.
struct VolumeHost: UIViewRepresentable {
    let controls: SystemControls

    func makeUIView(context: Context) -> UIView {
        let host = UIView(frame: .zero)
        host.isUserInteractionEnabled = false
        host.clipsToBounds = false
        host.addSubview(controls.volumeView)
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Keeps the screen on while a game is shown. A player using a game controller never touches the screen, so without
/// this the phone auto-locks mid-game and iOS stops the emulator in the background.
struct KeepScreenAwakeWhilePlaying: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

extension View {
    func keepsScreenAwakeWhilePlaying() -> some View { modifier(KeepScreenAwakeWhilePlaying()) }
}
