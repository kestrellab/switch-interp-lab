import SwiftUI

/// Where the player moved the game picture and how far they zoomed it (pause menu, Adjust picture). The offset is a
/// fraction of the space the picture is shown in, so a placement still fits after a change of skin or screen; the zoom
/// is relative to the picture's usual size there (its Fit, Fill or Stretch). Stored per game and per orientation in
/// `GamePreferences`.
struct PicturePlacement: Codable, Equatable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var zoom: CGFloat = 1

    static let identity = PicturePlacement()
    static let zoomRange: ClosedRange<CGFloat> = 0.5...3

    var isIdentity: Bool { self == .identity }

    /// Keeps the zoom in range and a tenth of the picture on screen.
    func clamped() -> Self {
        var placement = self
        placement.zoom = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let reach = 0.4 + placement.zoom / 2
        placement.x = min(max(x, -reach), reach)
        placement.y = min(max(y, -reach), reach)
        return placement
    }

    /// Settles gently on centred, on the usual size and on the size that fills the space, when close to them.
    func snapped(fillZoom: CGFloat?) -> Self {
        var placement = self
        if abs(placement.x) < 0.015 { placement.x = 0 }
        if abs(placement.y) < 0.015 { placement.y = 0 }
        var targets: [CGFloat] = [1]
        if let fillZoom, fillZoom > 1.01 { targets.append(fillZoom) }
        for target in targets where abs(placement.zoom - target) < 0.04 * target {
            placement.zoom = target
        }
        return placement
    }

    /// The zoom at which a picture of this shape, fitted to the space, covers it exactly.
    static func fillZoom(aspect: CGFloat?, in space: CGSize) -> CGFloat? {
        guard let aspect, aspect.isFinite, aspect > 0, space.width > 1, space.height > 1 else { return nil }
        let width = min(space.width, space.height * aspect)
        let height = width / aspect
        guard width > 0, height > 0 else { return nil }
        return min(Self.zoomRange.upperBound, max(space.width / width, space.height / height))
    }
}

/// One player's picture placements and the Adjust picture mode. Each player keeps one in its state, loads it with
/// the game, applies it with `pictureAdjustment` and shows `PictureAdjustOverlay` while `isEditing`.
@Observable
final class PictureAdjuster {
    /// Held upright and held sideways.
    private(set) var upright = PicturePlacement.identity
    private(set) var sideways = PicturePlacement.identity
    /// True while the player moves and zooms the picture; the game stays paused.
    private(set) var isEditing = false

    @ObservationIgnored private var gameID: UUID?
    @ObservationIgnored private var before: (upright: PicturePlacement, sideways: PicturePlacement)?
    @ObservationIgnored private var dragOrigin: PicturePlacement?
    @ObservationIgnored private var pinchOrigin: PicturePlacement?
    /// The picture's space and orientation as last laid out, for turning drags into fractions and for snapping.
    @ObservationIgnored private var space = CGSize(width: 1, height: 1)
    @ObservationIgnored private var wide = false
    @ObservationIgnored private var fillZoom: CGFloat?

    func load(_ id: UUID) {
        gameID = id
        let preferences = GamePreferences.read(id)
        upright = preferences.picturePortrait ?? .identity
        sideways = preferences.pictureLandscape ?? .identity
    }

    func placement(landscape: Bool) -> PicturePlacement { landscape ? sideways : upright }

    /// The layout reports where the picture is (no redraw: these are only read by gestures and snapping).
    func report(space: CGSize, landscape: Bool, fillZoom: CGFloat?) {
        if space.width > 1, space.height > 1 { self.space = space }
        wide = landscape
        self.fillZoom = fillZoom
    }

    /// The placement being adjusted: the one for the orientation the picture is shown in now.
    private var current: PicturePlacement {
        get { wide ? sideways : upright }
        set {
            let settled = newValue.clamped().snapped(fillZoom: fillZoom)
            if wide { sideways = settled } else { upright = settled }
        }
    }

    var currentZoom: CGFloat { current.zoom }

    func begin() {
        before = (upright, sideways)
        dragOrigin = nil
        pinchOrigin = nil
        isEditing = true
    }

    /// Ends Adjust picture: saved for this game, or back to where the picture was.
    func finish(save: Bool) {
        guard isEditing else { return }
        if save {
            persist()
        } else if let before {
            withAnimation(.easeOut(duration: 0.2)) {
                upright = before.upright
                sideways = before.sideways
            }
        }
        before = nil
        isEditing = false
    }

    /// Back to the usual picture in the orientation being adjusted (Adjust picture's Reset, a controller's Y).
    func resetCurrent() {
        withAnimation(.easeOut(duration: 0.2)) { current = .identity }
    }

    /// The pause menu's Reset picture: both orientations, saved at once.
    func resetAll() {
        withAnimation(.easeOut(duration: 0.2)) {
            upright = .identity
            sideways = .identity
        }
        persist()
    }

    func drag(_ translation: CGSize) {
        let origin = dragOrigin ?? current
        dragOrigin = origin
        var moved = current
        moved.x = origin.x + translation.width / space.width
        moved.y = origin.y + translation.height / space.height
        current = moved
    }

    func pinch(_ magnification: CGFloat) {
        let origin = pinchOrigin ?? current
        pinchOrigin = origin
        var zoomed = current
        zoomed.zoom = origin.zoom * magnification
        current = zoomed
    }

    func endGestures() {
        dragOrigin = nil
        pinchOrigin = nil
    }

    /// A controller's step: `dx` and `dy` in fractions of the space, `zoomStep` multiplies the zoom.
    func nudge(dx: CGFloat = 0, dy: CGFloat = 0, zoomStep: CGFloat = 1) {
        var moved = current
        moved.x += dx
        moved.y += dy
        moved.zoom *= zoomStep
        current = moved
    }

    private func persist() {
        guard let gameID else { return }
        var preferences = GamePreferences.read(gameID)
        preferences.picturePortrait = upright.isIdentity ? nil : upright
        preferences.pictureLandscape = sideways.isIdentity ? nil : sideways
        preferences.save(gameID)
    }
}

struct PictureSpace: Equatable {
    var size: CGSize
    var landscape: Bool
    var fillZoom: CGFloat?
}

/// Moves and zooms the game picture only; the controls around it stay where they are. Unchanged, this is an identity
/// transform on the picture's layer: no extra drawing.
struct PictureAdjustment: ViewModifier {
    let adjuster: PictureAdjuster
    let space: PictureSpace
    let enabled: Bool

    func body(content: Content) -> some View {
        let placement = enabled ? adjuster.placement(landscape: space.landscape) : .identity
        content
            .scaleEffect(placement.zoom)
            .offset(x: placement.x * space.size.width, y: placement.y * space.size.height)
            .onChange(of: space, initial: true) { _, value in
                adjuster.report(space: value.size, landscape: value.landscape, fillZoom: value.fillZoom)
            }
    }
}

extension View {
    /// Applies the player's picture placement. `space` is the space the picture is laid out in, `aspect` the picture's
    /// shape (for snapping to "fills exactly"); `enabled` false (the picture is on a TV) leaves it as it is.
    func pictureAdjustment(_ adjuster: PictureAdjuster, space: CGSize, landscape: Bool, aspect: CGFloat?,
                           enabled: Bool = true) -> some View {
        modifier(PictureAdjustment(adjuster: adjuster,
                                   space: PictureSpace(size: space, landscape: landscape,
                                                       fillZoom: PicturePlacement.fillZoom(aspect: aspect, in: space)),
                                   enabled: enabled))
    }
}

/// Adjust picture: drag to move, pinch to zoom; with a controller the stick or d-pad moves, L and R (or the triggers)
/// zoom, A saves, B cancels and Y resets. The game stays paused underneath; `onFinish` runs after Save or Cancel so the
/// player can resume it.
struct PictureAdjustOverlay: View {
    let adjuster: PictureAdjuster
    let onFinish: () -> Void
    @Environment(ControllerManager.self) private var pad
    @State private var savedRawMenu: ((Bool) -> Void)?

    private static let step: CGFloat = 0.02
    private static let zoomStep: CGFloat = 1.06

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in adjuster.drag(value.translation) }
                        .onEnded { _ in adjuster.endGestures() }
                        .simultaneously(with: MagnifyGesture()
                            .onChanged { value in adjuster.pinch(value.magnification) }
                            .onEnded { _ in adjuster.endGestures() })
                )
                .accessibilityHidden(true)
            bar
        }
        .onAppear {
            pad.push("picture-adjust") { command in handle(command) }
            pad.triggersSendShoulders = true
            // The Menu button saves here, instead of opening the game menu over Adjust picture.
            savedRawMenu = pad.onRawMenu
            pad.onRawMenu = { pressed in if pressed { finish(save: true) } }
        }
        .onDisappear {
            pad.pop("picture-adjust")
            pad.triggersSendShoulders = false
            pad.onRawMenu = savedRawMenu
        }
    }

    private var bar: some View {
        VStack(spacing: 8) {
            Text("Drag to move the picture, pinch to zoom")
                .font(Theme.display(14, weight: .semibold))
                .multilineTextAlignment(.center)
            if pad.isConnected {
                Text("Stick or D-pad moves · L and R zoom · A saves · B cancels · Y resets")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.75))
            }
            Text(verbatim: String(format: "%.0f%%", adjuster.currentZoom * 100))
                .font(Theme.mono(12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.75))
            HStack(spacing: 10) {
                Button("Reset") { adjuster.resetCurrent() }
                    .buttonStyle(.bordered)
                Button("Cancel") { finish(save: false) }
                    .buttonStyle(.bordered)
                Button("Save") { finish(save: true) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .font(.callout)
        .foregroundStyle(.white)
        .padding(14)
        .glassCard(cornerRadius: 22)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
    }

    private func handle(_ command: PadCommand) {
        switch command {
        case .up: adjuster.nudge(dy: -Self.step)
        case .down: adjuster.nudge(dy: Self.step)
        case .left: adjuster.nudge(dx: -Self.step)
        case .right: adjuster.nudge(dx: Self.step)
        case .previousTab: adjuster.nudge(zoomStep: 1 / Self.zoomStep)
        case .nextTab: adjuster.nudge(zoomStep: Self.zoomStep)
        case .confirm: finish(save: true)
        case .back: finish(save: false)
        case .favorite: adjuster.resetCurrent()
        default: break
        }
    }

    private func finish(save: Bool) {
        guard adjuster.isEditing else { return }
        adjuster.finish(save: save)
        onFinish()
    }
}
