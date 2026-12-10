import SwiftUI
import UIKit

/// An immediate, independently owned touch on a control. A second thumb can play another control.
/// Set while a pad is rendered to a still image (the review sheet), where live UIKit touch surfaces can't be drawn.
private struct PadSnapshotKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var padSnapshot: Bool {
        get { self[PadSnapshotKey.self] }
        set { self[PadSnapshotKey.self] = newValue }
    }
}

/// A touch surface for one pad control. Renders nothing when the pad is drawn as a still image.
/// `slides`: a button that a finger can slide onto from another button and off to the next one (Kestrel Labs ›
/// Sliding between buttons). Sticks and the d-pad keep their finger.
struct PadContact: View {
    @Environment(\.padSnapshot) private var snapshot
    var slides = false
    let move: (CGPoint, CGSize) -> Void
    let finish: (_ cancelled: Bool) -> Void

    init(slides: Bool = false, move: @escaping (CGPoint, CGSize) -> Void, finish: @escaping (_ cancelled: Bool) -> Void) {
        self.slides = slides
        self.move = move
        self.finish = finish
    }

    var body: some View {
        if snapshot { Color.clear } else { PadContactSurface(slides: slides, move: move, finish: finish) }
    }
}

struct PadContactSurface: UIViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    var slides = false
    let move: (CGPoint, CGSize) -> Void
    let finish: (_ cancelled: Bool) -> Void

    final class Surface: UIView {
        var move: ((CGPoint, CGSize) -> Void)?
        var finish: ((Bool) -> Void)?
        var slides = false {
            didSet {
                guard slides != oldValue else { return }
                if slides { Self.sliding.add(self) } else { Self.sliding.remove(self) }
            }
        }
        private var finger: UITouch?
        /// The button the finger is on now, when it slid off this one (where it first touched) onto another. UIKit keeps
        /// sending the finger's moves here, so this surface passes them on.
        private weak var handedTo: Surface?
        /// A finger that slid here from another button: this surface is pressed without owning the touch.
        private var borrowed = false

        /// Every live button surface a finger can slide onto.
        private static let sliding = NSHashTable<Surface>.weakObjects()

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard finger == nil, !borrowed, let touch = touches.first else { return }
            finger = touch
            move?(touch.location(in: self), bounds.size)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let finger, touches.contains(finger) else { return }
            // The usual path is unchanged: one call, as before. Only a button with sliding on looks further.
            guard slides, KestrelLabs.slideBetweenButtons else {
                move?(finger.location(in: self), bounds.size)
                return
            }
            let current = handedTo ?? self
            let here = finger.location(in: current)
            if current.bounds.contains(here) {
                current.move?(here, current.bounds.size)
                return
            }
            // Off the button it was on: onto another button, if there is one under the finger.
            let window = finger.location(in: nil)
            guard let next = Self.button(at: window, in: self.window, excluding: current, owner: self) else { return }
            if current === self { finish?(false) } else { current.releaseBorrowed() }
            if next === self {
                handedTo = nil
                move?(finger.location(in: self), bounds.size)
            } else {
                handedTo = next
                next.borrowed = true
                next.move?(finger.location(in: next), next.bounds.size)
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            if let finger, touches.contains(finger) { end(cancelled: false) }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { end(cancelled: true) }

        func end(cancelled: Bool) {
            guard finger != nil else { return }
            finger = nil
            if let next = handedTo {
                handedTo = nil
                next.releaseBorrowed(cancelled: cancelled)
            } else {
                finish?(cancelled)
            }
        }

        func releaseBorrowed(cancelled: Bool = false) {
            guard borrowed else { return }
            borrowed = false
            finish?(cancelled)
        }

        /// The topmost-registered free button under a point in window coordinates.
        /// `owner` is the button the finger first touched, which it may slide back onto.
        private static func button(at point: CGPoint, in window: UIWindow?, excluding: Surface, owner: Surface) -> Surface? {
            guard let window else { return nil }
            for surface in sliding.allObjects where surface !== excluding && surface.window === window
                && !surface.isHidden && surface.isUserInteractionEnabled && surface.alpha > 0.01
                && (surface === owner || (surface.finger == nil && !surface.borrowed)) {
                if surface.bounds.contains(surface.convert(point, from: nil)) { return surface }
            }
            return nil
        }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.move = move
        view.finish = finish
        view.slides = slides
        if !isEnabled { view.end(cancelled: true) }
        view.isUserInteractionEnabled = isEnabled
    }

    static func dismantleUIView(_ view: Surface, coordinator: ()) {
        view.end(cancelled: true)
        view.releaseBorrowed(cancelled: true)
        view.slides = false
    }
}

@MainActor
enum PadHaptics {
    static let preference = "touchControlHaptics"
    private static let click = UIImpactFeedbackGenerator(style: .rigid)
    private static let spring = UIImpactFeedbackGenerator(style: .soft)
    private static let detent = UISelectionFeedbackGenerator()
    private static var enabled: Bool { UserDefaults.standard.object(forKey: preference) as? Bool ?? true }

    static func press() {
        guard enabled else { return }
        click.impactOccurred(intensity: 0.65)
        spring.prepare()
    }

    static func release() {
        guard enabled else { return }
        spring.impactOccurred(intensity: 0.30)
    }

    static func direction() {
        guard enabled else { return }
        detent.selectionChanged()
        detent.prepare()
    }

    static func stickEngaged() {
        guard enabled else { return }
        spring.impactOccurred(intensity: 0.40)
        click.prepare()
    }

    static func rim() {
        guard enabled else { return }
        click.impactOccurred(intensity: 0.85)
        spring.prepare()
    }

    static func recenter(distance: CGFloat) {
        guard enabled, distance > 0.14 else { return }
        spring.impactOccurred(intensity: 0.25 + 0.35 * min(1, distance))
    }
}
