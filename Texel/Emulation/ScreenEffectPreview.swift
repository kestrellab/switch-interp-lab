import SwiftUI
import UIKit

/// The pictures a screen effect preview draws: the game's own (its paused frame, or its newest save state's picture) or a
/// sample scene made for Kestrel Lab (Tools/make_effect_samples.py), one sized like a handheld's screen and one like a TV
/// console's.
enum ScreenEffectSamples {
    static func bundled(for system: GameSystem) -> CGImage? {
        let name = ScreenEffect.handhelds.contains(system) ? "EffectSampleHandheld" : "EffectSampleTV"
        return UIImage(named: name)?.cgImage
    }

    /// The picture saved with the game's newest save state (manual or automatic), or nil.
    static func gamePicture(for gameID: UUID) -> CGImage? {
        let slots = SaveStateStore.slots(for: gameID, kind: .manual) + SaveStateStore.slots(for: gameID, kind: .auto)
        let newest = slots.sorted { $0.date > $1.date }
        for slot in newest.prefix(4) {
            if let image = slot.thumbnail?.cgImage { return image }
        }
        return nil
    }
}

/// A picture drawn through a screen effect with the same Metal shaders and renderer the game uses
/// (`ScreenEffectRenderer`), at the top of the screen effect lists. It draws once per change (picture, effect or size),
/// and only while a list shows it: nothing runs when the list is closed.
struct ScreenEffectPreview: View {
    let effect: ScreenEffect
    let system: GameSystem
    /// The game's own picture, or nil when there is none (Settings, or a game never saved).
    let gamePicture: CGImage?
    @Binding var showsGamePicture: Bool

    private var picture: CGImage? {
        if showsGamePicture, let gamePicture { return gamePicture }
        return ScreenEffectSamples.bundled(for: system)
    }

    var body: some View {
        VStack(spacing: 10) {
            ScreenEffectPreviewSurface(image: picture, effect: effect, system: system)
                .frame(maxWidth: .infinity)
                .frame(height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityElement()
                .accessibilityLabel(Text(String(format: "Preview: %@".localized, effect.title.localized)))
            if gamePicture != nil {
                Button {
                    showsGamePicture.toggle()
                } label: {
                    Label(showsGamePicture ? "Show sample picture".localized : "Show game picture".localized,
                          systemImage: "photo.on.rectangle")
                        .font(.footnote)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("screenEffect.preview.source")
            }
        }
        .padding(.vertical, 4)
    }
}

/// Hosts the preview's layers.
struct ScreenEffectPreviewSurface: UIViewRepresentable {
    let image: CGImage?
    let effect: ScreenEffect
    let system: GameSystem

    func makeUIView(context: Context) -> ScreenEffectPreviewView {
        ScreenEffectPreviewView(frame: .zero)
    }

    func updateUIView(_ view: ScreenEffectPreviewView, context: Context) {
        view.show(image, effect: effect, system: system)
    }
}

/// The picture fitted in the middle, nearest-neighbour scaled when there is no effect and drawn through a
/// `ScreenEffectLayer` when there is one.
final class ScreenEffectPreviewView: UIView {
    private let effectLayer = ScreenEffectLayer()
    private let plainLayer = CALayer()
    private var image: CGImage?
    private var effect = ScreenEffect.none
    private var system = GameSystem.nes
    private var drawnSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        plainLayer.magnificationFilter = .nearest
        plainLayer.minificationFilter = .linear
        plainLayer.contentsGravity = .resize
        layer.addSublayer(plainLayer)
        layer.addSublayer(effectLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ image: CGImage?, effect: ScreenEffect, system: GameSystem) {
        let same = image === self.image && effect == self.effect && system == self.system
        self.image = image
        self.effect = effect
        self.system = system
        if !same { redraw() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != drawnSize { redraw() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { redraw() }
    }

    private func redraw() {
        drawnSize = bounds.size
        guard let image, image.width > 0, image.height > 0, bounds.width >= 1, bounds.height >= 1 else {
            plainLayer.contents = nil
            effectLayer.isHidden = true
            return
        }
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        let fit = min(bounds.width / imageWidth, bounds.height / imageHeight)
        let size = CGSize(width: (imageWidth * fit).rounded(), height: (imageHeight * fit).rounded())
        let origin = CGPoint(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded())
        let rect = CGRect(origin: origin, size: size)
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plainLayer.frame = rect
        effectLayer.frame = rect
        effectLayer.contentsScale = scale
        effectLayer.drawableSize = CGSize(width: size.width * scale, height: size.height * scale)
        CATransaction.commit()

        var drawn = false
        if effect != .none && window != nil {
            effectLayer.configure(effect, parameters: effect.parameters(for: system))
            drawn = effectLayer.draw(image, crop: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectLayer.isHidden = !drawn
        plainLayer.isHidden = drawn
        plainLayer.contents = drawn ? nil : image
        CATransaction.commit()
    }
}
