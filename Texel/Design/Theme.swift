import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

/// Kestrel Lab's own look ("Dusk"): the colours of a kestrel at evening. Rufous back, amber eye-ring, slate-blue
/// head and cream breast over warm charcoal. The names below are kept so every screen picks the new colours up:
/// `v` is the main accent, `u` the second one.
enum Theme {
    /// Slate blue (a male kestrel's head and tail): the second accent.
    static let u = Color(hex: 0x6F8FB4)
    /// Amber: the main accent (buttons, toggles, focus, selected items).
    static let v = Color(hex: 0xF2A33A)
    /// Rufous: the warm third colour, used in gradients and highlights.
    static let violet = Color(hex: 0xC4552B)
    /// Alarm red.
    static let rose = Color(hex: 0xE8504A)
    /// Warm near-black ground.
    static let graphite = Color(hex: 0x100D0A)
    /// Raised surfaces: cards, tiles, sheets.
    static let substrate = Color(hex: 0x1E1A15)
    /// Cream text.
    static let wafer = Color(hex: 0xF6EFE5)

    /// Pale gold: the light end of the signature sweep.
    static let gold = Color(hex: 0xFFD993)

    /// The signature sweep: rufous through amber into pale gold, like a kestrel's back in low sun.
    static let brand = LinearGradient(
        colors: [violet, v, gold], startPoint: .topLeading, endPoint: .bottomTrailing)

    static let brandAngular = AngularGradient(
        colors: [violet, v, gold, u, violet], center: .center)

    /// Headings: a serif at sizes that read as titles, the plain system face below that, for a field-guide feel.
    static func display(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        size >= 18 ? .system(size: size, weight: weight, design: .serif) : .system(size: size, weight: weight)
    }

    /// Numbers, timers and small labels: the system font with even-width digits, so counters don't jitter.
    static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}

/// The app's ground: a dusk sky that drifts slowly. Rufous and amber light high up, slate blue to one side, falling
/// into warm charcoal, with faint diagonal barring like a kestrel's feathers. Same cost as the old moving mesh
/// (one mesh at 20 frames a second); named for it, so every screen uses this one.
struct AuroraBackground: View {
    var intensity: Double = 1

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { context in
            let t = Float(context.date.timeIntervalSinceReferenceDate)
            let a = sin(t * 0.19) * 0.08
            let b = cos(t * 0.15) * 0.08
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5 + a, 0], [1, 0],
                    [0, 0.44 + b], [0.5 - b, 0.38 + a], [1, 0.48 - a],
                    [0, 1], [0.5 + b, 1], [1, 1],
                ],
                colors: [
                    Theme.violet.opacity(0.95 * intensity), Theme.v.opacity(0.85 * intensity), Theme.u.opacity(0.75 * intensity),
                    Color(hex: 0x3A1A10).opacity(0.92), Color(hex: 0x2B1D12).opacity(0.92), Color(hex: 0x1A2230).opacity(0.92),
                    // The bottom keeps some colour so the lower part of a screen never reads as a black band.
                    Color(hex: 0x1C120C), Color(hex: 0x17120E), Color(hex: 0x10151E),
                ])
        }
        .background(Theme.graphite)
        .overlay(
            // A scrim keeps cream text and icons readable at the bright top edge.
            LinearGradient(
                colors: [Theme.graphite.opacity(0.36), Theme.graphite.opacity(0.6), Theme.graphite.opacity(0.52)],
                startPoint: .top, endPoint: .bottom))
        .overlay(
            Canvas { context, size in
                var lines = Path()
                var x = -size.height
                while x < size.width {
                    lines.move(to: CGPoint(x: x, y: size.height))
                    lines.addLine(to: CGPoint(x: x + size.height * 0.55, y: 0))
                    x += 22
                }
                context.stroke(lines, with: .color(Theme.wafer.opacity(0.02 * intensity)), lineWidth: 1)
            }
            .allowsHitTesting(false))
        .ignoresSafeArea()
    }
}

extension View {
    /// Content fades softly under navigation and tool bars instead of meeting them at a hard line.
    @ViewBuilder
    func softScrollEdges() -> some View {
        if #available(iOS 26.0, *) {
            // Top only: at the bottom the effect blurs far too much of a cover grid.
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }

    /// Liquid Glass with a faint warm tint on iOS 26 and later; a material card with a gold-edged rim before that.
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat = 24) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.tint(Theme.violet.opacity(0.10)), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(LinearGradient(colors: [Theme.gold.opacity(0.28), .white.opacity(0.06)],
                                                           startPoint: .top, endPoint: .bottom)))
        }
    }

    /// The gradient ring and lift that mark the focused tile in controller mode.
    /// `scale` is the lift: wide controls (PadFocus) use a smaller one so they don't cover their neighbours.
    func focusRing(_ focused: Bool, cornerRadius: CGFloat, scale: CGFloat = 1.07, lineWidth: CGFloat = 4) -> some View {
        self
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.brand, lineWidth: focused ? lineWidth : 0))
            .shadow(color: Theme.v.opacity(focused ? 0.55 : 0), radius: 22, y: 8)
            .scaleEffect(focused ? scale : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: focused)
    }
}

/// The foreground of the app icon. Each image set links to its original Icon Composer layer.
struct TexelMark: View {
    // Kestrel Lab's mark (its app icon) in place of Texel's five-tile logo.
    var body: some View {
        Image(.kestrelMark)
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}
