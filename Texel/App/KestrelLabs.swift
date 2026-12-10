import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Settings › Kestrel Labs: experimental switches, off by default.
enum KestrelLabs {
    static let ps2SpeedupsKey = "labs.ps2SpeedupsEverywhere"
    static let ps2MetalKey = "labs.ps2MetalEverywhere"
    static let showTouchesKey = "labs.showTouches"
    static let screenshotAlbumKey = "labs.screenshotAlbum"
    static let statusBarKey = "labs.statusBarWhilePlaying"

    /// Read once per launch: the PS2 core takes its speed-up setting when it first loads.
    static let ps2SpeedupsEverywhere = UserDefaults.standard.bool(forKey: ps2SpeedupsKey)
    static var ps2MetalEverywhere: Bool { UserDefaults.standard.bool(forKey: ps2MetalKey) }
    static var showTouches: Bool { UserDefaults.standard.bool(forKey: showTouchesKey) }
    static var screenshotAlbum: Bool { UserDefaults.standard.bool(forKey: screenshotAlbumKey) }
    static var statusBarWhilePlaying: Bool { UserDefaults.standard.bool(forKey: statusBarKey) }
    static let heavyRewindKey = "labs.heavyRewind"
    static var heavyRewind: Bool { UserDefaults.standard.bool(forKey: heavyRewindKey) }
    static let slideBetweenButtonsKey = "labs.slideBetweenButtons"
    /// Read on every finger move over an on-screen button, so it is a plain stored value kept in step with the switch,
    /// not a UserDefaults lookup.
    static var slideBetweenButtons = UserDefaults.standard.bool(forKey: slideBetweenButtonsKey)
    static let saveTransferKey = "labs.saveTransfer"
    static var saveTransfer: Bool { UserDefaults.standard.bool(forKey: saveTransferKey) }
}

extension GameSystem {
    /// Consoles whose save states are too large for rewind by default; Kestrel Labs can turn it on for them.
    /// The GameCube's are about 40 MB, so it captures only every two seconds ("slow rewind"). Virtual Jaguar's are a fixed
    /// 2.5 MB (the Jaguar's 2 MB of RAM and its chips).
    var labsRewind: Bool { [.n64, .psp, .dreamcast, .saturn, .segaCD, .jaguar, .gamecube].contains(self) || self == .amiga }
    /// Rewind for this console, counting the Kestrel Labs switch. Arcade rewinds by default, with the same checks as the
    /// Labs consoles, because MAME's state size depends on the game's board. So does the Neo Geo CD: Geolith's disc
    /// states are about 7 MB (the CD system's program, sprite and sound RAM), so it captures at the large-state pace
    /// (every half second at first, backing off when a capture is slow) and within the history's 160 MB limit, which
    /// keeps a few dozen compressed captures.
    var rewindAvailable: Bool { supportsRewind || self == .arcade || self == .neoGeoCD || (labsRewind && KestrelLabs.heavyRewind) }
    /// Rewind that measures each capture and backs off (and finally turns off) when capturing slows the game.
    var adaptiveRewind: Bool { labsRewind || self == .arcade || self == .neoGeoCD }
    /// Frames between captures at the start, the most it backs off to before turning rewind off, and how long one
    /// capture may take, in frames, before it counts as slow.
    var rewindPlan: (start: Int, most: Int, budget: Double) {
        switch self {
        case .arcade: (RewindHistory.interval, RewindHistory.interval * 8, 0.5)
        // A GameCube capture takes a noticeable part of a second: capture every two seconds, accept a short hitch.
        case .gamecube: (120, 240, 3)
        default: (RewindHistory.interval * 2, RewindHistory.interval * 8, 0.5)
        }
    }
}

struct KestrelLabsView: View {
    @AppStorage(KestrelLabs.ps2SpeedupsKey) private var ps2Speedups = false
    @AppStorage(KestrelLabs.ps2MetalKey) private var ps2Metal = false
    @AppStorage(KestrelLabs.showTouchesKey) private var showTouches = false
    @AppStorage(KestrelLabs.screenshotAlbumKey) private var screenshotAlbum = false
    @AppStorage(KestrelLabs.statusBarKey) private var statusBar = false
    @AppStorage(KestrelLabs.heavyRewindKey) private var heavyRewind = false
    @AppStorage(GamePictureInPicture.gpuGamesKey) private var pipGPUGames = false
    @AppStorage(KestrelLabs.slideBetweenButtonsKey) private var slideBetweenButtons = false
    @AppStorage(KestrelLabs.saveTransferKey) private var saveTransfer = false

    var body: some View {
        Form {
            Section {
                row("PS2 speed-ups for any game", symbol: "hare",
                    detail: "Uses the PS2 speed-ups in games they haven't been tested with yet. Some games may run faster, show glitches or stop. A game's own Interpreter speed-ups setting still wins when it's Disabled.",
                    note: ps2Speedups != KestrelLabs.ps2SpeedupsEverywhere ? "Takes effect the next time Kestrel Lab opens." : nil,
                    isOn: $ps2Speedups)
                row("PS2 Metal renderer for any game", symbol: "cpu",
                    detail: "Draws PS2 games with the native Metal renderer on iPhone, not only God of War. Starts with the next PS2 game you open.",
                    isOn: $ps2Metal)
                row("Show touches", symbol: "hand.point.up.left",
                    detail: "Draws a circle where you touch the screen while you play, for recordings and tutorials.",
                    isOn: $showTouches)
                row("Screenshots album", symbol: "photo.on.rectangle",
                    detail: "Saves game screenshots to a Kestrel Lab album in Photos. Photos asks for access to your library the first time.",
                    isOn: $screenshotAlbum)
                row("Status bar while playing", symbol: "battery.75percent",
                    detail: "Shows the time, battery and signal at the top of the screen while you play.",
                    isOn: $statusBar)
                row("Rewind on N64, PSP, Dreamcast, Saturn, Sega CD, Jaguar and GameCube", symbol: "gobackward",
                    detail: "Keeps rewind history on these consoles too. Their save states are large, so rewind saves less often (every two seconds on the GameCube), and it turns itself off in a game if saving slows the game down. Starts with the next game you open.",
                    isOn: $heavyRewind)
                row("Picture in Picture for GPU games", symbol: "pip",
                    detail: "Lets games drawn by the GPU (PSP, 3DS, GameCube, Wii, N64, PS2 and others) keep playing in Picture in Picture too. iOS may refuse GPU work from an app in the background, so the game may freeze, stop or close. A test, to see which consoles manage.",
                    isOn: $pipGPUGames)
                row("Sliding between buttons", symbol: "hand.draw",
                    detail: "Slide a finger from one on-screen button to the next and the new one is pressed, as on a real pad: A to B without lifting your thumb.",
                    isOn: $slideBetweenButtons)
                    .onChange(of: slideBetweenButtons) { _, on in KestrelLabs.slideBetweenButtons = on }
                row("Save export and import for Switch, Wii, Wii U, PSP and Vita", symbol: "externaldrive.badge.plus",
                    detail: "Adds this game's own save folders to its Save files page: export them as a .zip to Files, or bring a .zip back in. Kestrel Lab checks the save is this game's and keeps a copy of the old one in Files › Kestrel Lab › Save Backups before replacing it.",
                    isOn: $saveTransfer)
            } header: {
                Text("Features")
            } footer: {
                Text("Experiments that may not work in every game. Turn one off if a game misbehaves.")
            }
        }
        .labelStyle(.tealIcon)
        .navigationTitle("Kestrel Labs")
        .tint(Theme.v)
    }

    private func row(_ title: String, symbol: String, detail: String, note: String? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(Theme.v)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.localized)
                    Text(detail.localized).font(.footnote).foregroundStyle(.secondary)
                    if let note { Text(note.localized).font(.footnote).foregroundStyle(Theme.v) }
                }
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: Show touches

extension View {
    /// Kestrel Labs › Show touches: circles where fingers are on the screen, over everything in the window, while this
    /// view is shown. Touches still go to the game as usual.
    func showsTouchesIfEnabled() -> some View {
        background { if KestrelLabs.showTouches { TouchIndicatorInstaller().allowsHitTesting(false) } }
    }
}

private struct TouchIndicatorInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> TouchIndicatorHost { TouchIndicatorHost() }
    func updateUIView(_ view: TouchIndicatorHost, context: Context) {}
    static func dismantleUIView(_ view: TouchIndicatorHost, coordinator: ()) { view.uninstall() }
}

/// Watches the window's touches with a recogniser that never recognises (so it takes nothing from the game) and draws
/// a circle layer per touch on top of the window.
final class TouchIndicatorHost: UIView {
    private var watcher: TouchWatcher?
    private let canvas = CALayer()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        uninstall()
        guard let window else { return }
        canvas.frame = window.bounds
        canvas.zPosition = 10_000
        window.layer.addSublayer(canvas)
        let watcher = TouchWatcher(canvas: canvas)
        window.addGestureRecognizer(watcher)
        self.watcher = watcher
    }

    func uninstall() {
        if let watcher { watcher.view?.removeGestureRecognizer(watcher) }
        watcher = nil
        canvas.sublayers?.forEach { $0.removeFromSuperlayer() }
        canvas.removeFromSuperlayer()
    }
}

private final class TouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let canvas: CALayer
    private var dots: [ObjectIdentifier: CAShapeLayer] = [:]

    init(canvas: CALayer) {
        self.canvas = canvas
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let view { canvas.frame = view.bounds }
        for touch in touches {
            let dot = CAShapeLayer()
            let radius: CGFloat = 22
            dot.path = UIBezierPath(ovalIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)).cgPath
            dot.fillColor = UIColor.white.withAlphaComponent(0.28).cgColor
            dot.strokeColor = UIColor.white.withAlphaComponent(0.85).cgColor
            dot.lineWidth = 2
            dot.position = touch.location(in: view)
            canvas.addSublayer(dot)
            dots[ObjectIdentifier(touch)] = dot
        }
        CATransaction.commit()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for touch in touches { dots[ObjectIdentifier(touch)]?.position = touch.location(in: view) }
        CATransaction.commit()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        for touch in touches {
            guard let dot = dots.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            CATransaction.begin()
            CATransaction.setCompletionBlock { dot.removeFromSuperlayer() }
            dot.opacity = 0
            CATransaction.commit()
        }
        // Never recognise: the touches belong to the game.
        if dots.isEmpty { state = .failed }
    }
}
