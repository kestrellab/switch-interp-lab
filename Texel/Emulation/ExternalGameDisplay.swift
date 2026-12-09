import SwiftUI
import UIKit

/// UIKit supplies the same noninteractive scene for wired TVs and AirPlay Screen Mirroring.
/// TV mode: while a game runs, the TV gets its own window at the TV's resolution and this device becomes the
/// controller. With TV mode off, or outside a game, the window stays hidden and the TV mirrors this device.
@Observable
final class ExternalGameDisplay {
    static let shared = ExternalGameDisplay()
    static let enabledKey = "tv.enabled"
    weak var session: EmulatorSession?
    weak var wiiU: WiiUSession?
    weak var webPS2: PS2WebSession?
    /// The Switch's drawing surface (MoltenVK's layer lives in it); the TV hosts it while connected.
    weak var switchSurface: UIView?
    private var receivers: [UUID] = []

    /// TV mode, on by default. Off, a connected TV mirrors this device as it would for any app.
    var enabled: Bool {
        get { storedEnabled }
        set {
            storedEnabled = newValue
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
        }
    }
    private var storedEnabled = UserDefaults.standard.object(forKey: ExternalGameDisplay.enabledKey) as? Bool ?? true

    /// DS and 3DS with their screens split: the TV shows the touch screen and this device the top screen.
    /// Changed from the pause menu; for this run of the app.
    var swapsScreens = false

    var connected: Bool {
        #if DEBUG
        if ScreenshotMode.pretendsTV { return true }
        #endif
        return enabled && !receivers.isEmpty
    }

    /// A game is open to show on the TV.
    var hasGame: Bool { session != nil || wiiU != nil || webPS2 != nil || switchSurface != nil }

    func splitsDSScreens(for game: EmulatorSession) -> Bool {
        game.input.system == .nds && game.dsTopScreenOnTV && session === game && connected
    }

    /// The 3DS draws through Vulkan into one layer; split, TexelHardwareRender.c draws each screen into its own.
    func splits3DSScreens(for game: EmulatorSession) -> Bool {
        game.input.system == .n3ds && game.dsTopScreenOnTV && session === game && connected
    }

    func didConnect(_ id: UUID) {
        guard !receivers.contains(id) else { return }
        receivers.append(id)
    }

    func didDisconnect(_ id: UUID) {
        receivers.removeAll { $0 == id }
    }

    func presents(on id: UUID) -> Bool { receivers.first == id }

    /// The TV's window shows: TV mode on, a game open, and this is the first TV.
    func showsWindow(on id: UUID) -> Bool { enabled && hasGame && presents(on: id) }
}

final class ExternalGameSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let receiverID = UUID()

    func scene(_ scene: UIScene, willConnectTo connection: UISceneSession, options: UIScene.ConnectionOptions) {
        guard connection.role == .windowExternalDisplayNonInteractive, let screen = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: screen)
        window.rootViewController = UIHostingController(rootView: TVGameView(receiverID: receiverID))
        window.backgroundColor = .black
        self.window = window
        ExternalGameDisplay.shared.didConnect(receiverID)
        followVisibility()
    }

    /// A hidden window leaves the TV mirroring this device: the library before a game, or with TV mode off.
    private func followVisibility() {
        guard let window else { return }
        let display = ExternalGameDisplay.shared
        let shows = withObservationTracking {
            display.showsWindow(on: receiverID)
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.followVisibility() }
        }
        if window.isHidden == shows { window.isHidden = !shows }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        ExternalGameDisplay.shared.didDisconnect(receiverID)
        window = nil
    }
}

extension View {
    /// iOS 27 starts the noninteractive scene only after the foreground player registers an accessory.
    @ViewBuilder func gameExternalDisplay() -> some View {
        #if KESTREL_OLD_SDK
        self
        #else
        if #available(iOS 27.0, *), ExternalGameDisplay.shared.enabled {
            sceneAccessory {
                ExternalNonInteractiveAccessory { ExternalGameAccessoryView() }
            }
        } else {
            self
        }
        #endif
    }
}

private struct ExternalGameAccessoryView: View {
    @State private var receiverID = UUID()

    var body: some View {
        TVGameView(receiverID: receiverID)
            .onAppear { ExternalGameDisplay.shared.didConnect(receiverID) }
            .onDisappear { ExternalGameDisplay.shared.didDisconnect(receiverID) }
    }
}

private struct TVGameView: View {
    let receiverID: UUID
    var body: some View {
        let display = ExternalGameDisplay.shared
        ZStack {
            Color.black
            if !display.presents(on: receiverID) {
                Color.black
            } else if let session = display.session {
                if display.splitsDSScreens(for: session) {
                    DSSingleScreen(session: session, panel: .topOnTV, swapped: display.swapsScreens)
                } else if display.splits3DSScreens(for: session) {
                    // TexelHardwareRender.c crops the picture to the screen the TV shows.
                    GameScreenView(session: session, external: true, acceptsTouch: false)
                        .aspectRatio(display.swapsScreens ? 4.0 / 3 : 5.0 / 3, contentMode: .fit)
                } else {
                    GameScreenView(session: session, external: true, acceptsTouch: false)
                        .aspectRatio(session.frameSize, contentMode: .fit)
                }
            } else if let surface = display.switchSurface {
                GameDisplaySurface(surface: surface).aspectRatio(16/9, contentMode: .fit)
            } else if let wiiU = display.wiiU {
                WiiUScreenView(session: wiiU, external: true).aspectRatio(16/9, contentMode: .fit)
            } else if let web = display.webPS2 {
                PS2WebScreen(external: true, session: web).aspectRatio(web.displayAspect, contentMode: .fit)
            } else {
                Text("Open a game in Kestrel Lab").font(.title2).foregroundStyle(.white)
            }
        }
        .ignoresSafeArea()
    }
}

/// This device's side while the game plays on the TV: where the picture would be, a quiet note, so the controls
/// around it are all there is to look at.
struct TVPhonePanel: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                }
            VStack(spacing: 8) {
                Image(systemName: "tv").font(.system(size: 30, weight: .regular))
                Text("Playing on the TV").font(.footnote.weight(.semibold))
            }
            .foregroundStyle(.white.opacity(0.45))
        }
        .accessibilityElement(children: .combine)
    }
}

/// A single core-owned drawing surface follows the active presentation window, including while paused.
struct GameDisplaySurface: UIViewRepresentable {
    let surface: UIView?

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ container: UIView, context: Context) {
        if let surface { Self.mount(surface, in: container) }
    }

    static func mount(_ surface: UIView, in container: UIView) {
        guard surface.superview !== container else { return }
        surface.frame = container.bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(surface)
        surface.setNeedsLayout()
    }
}
