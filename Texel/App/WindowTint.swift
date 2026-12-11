import SwiftUI
import UIKit

/// Keeps the app's teal as the UIKit tint of every window and every presented screen.
///
/// SwiftUI's `.tint` reaches SwiftUI views, but list-row icons, sheets and their navigation controllers also read the
/// UIKit `tintColor` they inherit from their window. `UIWindow.appearance()` alone did not hold: an appearance value is
/// applied once, when a view joins a window, and a sheet's or pushed screen's UIKit tint can be reset later (a pushed
/// screen updating, a screenshot, light/dark or size changes, the app coming back from the background). The inherited
/// colour then fell back to system blue. This sets the window's own tint explicitly, and sets it again whenever a window
/// becomes key or visible, a scene activates or returns to the foreground, or a presented screen's traits change.
enum WindowTint {
    static var color: UIColor { UIColor(Theme.v) }

    /// Called once at launch.
    @MainActor static func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            UIWindow.didBecomeKeyNotification,
            UIWindow.didBecomeVisibleNotification,
            UIScene.willEnterForegroundNotification,
            UIScene.didActivateNotification,
            UIApplication.didBecomeActiveNotification,
            UIApplication.userDidTakeScreenshotNotification,
        ]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { applyEverywhere() }
            }
        }
        applyEverywhere()
    }

    @MainActor private static var observers: [NSObjectProtocol] = []

    /// Every window of every connected scene, and each screen presented in it.
    @MainActor static func applyEverywhere() {
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            for window in scene.windows { apply(to: window) }
        }
    }

    @MainActor static func apply(to window: UIWindow) {
        if window.tintColor != color { window.tintColor = color }
        // A presented screen's root view gets its tint set too, so a nil tint further down still inherits teal even
        // if something between the window and the sheet was reset.
        var presented = window.rootViewController?.presentedViewController
        while let controller = presented {
            if controller.isViewLoaded, controller.view.tintColor != color { controller.view.tintColor = color }
            presented = controller.presentedViewController
        }
    }
}

extension View {
    /// The app's teal for this screen, in SwiftUI and in the UIKit window and presented screens around it.
    func keepsAppTint() -> some View {
        tint(Theme.v).background(WindowTintProbe().allowsHitTesting(false).accessibilityHidden(true))
    }
}

/// An empty view that reapplies the window tint when it joins a window (a sheet or cover was presented) and when its
/// traits change (light/dark, size class, a screenshot's snapshot pass).
private struct WindowTintProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> ProbeView { ProbeView() }
    func updateUIView(_ view: ProbeView, context: Context) { view.reapplySoon() }

    final class ProbeView: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            _ = registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitHorizontalSizeClass.self,
                                     UITraitVerticalSizeClass.self, UITraitActiveAppearance.self]) { (view: ProbeView, _) in
                view.reapplySoon()
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reapplySoon()
        }

        /// After the current update, so the presentation that owns this view is in place.
        func reapplySoon() {
            DispatchQueue.main.async { [weak self] in
                if let window = self?.window { WindowTint.apply(to: window) } else { WindowTint.applyEverywhere() }
            }
        }
    }
}

// MARK: Teal row icons

/// A Label whose icon is the app's teal, set on the icon itself. Row icons in a Form or List (NavigationLink and Button
/// labels) take their colour from the UIKit cell's tint, which can be system blue even while SwiftUI's `.tint` is teal;
/// an explicit foreground style does not depend on either. Applied to whole Forms and Lists with `.labelStyle(.tealIcon)`.
/// A row whose icon should keep its own colour (a red delete, a green "added") opts out with `.labelStyle(.titleAndIcon)`.
/// Menus, context menus and swipe actions draw their Labels themselves and ignore this.
struct TealIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        TealIconLabel(configuration: configuration)
    }
}

private struct TealIconLabel: View {
    let configuration: LabelStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        // .automatic inside, so the row keeps the usual Form layout and this style is not applied to itself again.
        Label {
            configuration.title
        } icon: {
            configuration.icon.foregroundStyle(isEnabled ? AnyShapeStyle(Theme.v) : AnyShapeStyle(.tertiary))
        }
        .labelStyle(.automatic)
    }
}

extension LabelStyle where Self == TealIconLabelStyle {
    static var tealIcon: TealIconLabelStyle { TealIconLabelStyle() }
}
