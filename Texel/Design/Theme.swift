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

    /// The signature band: rufous into amber, like a kestrel's back in low sun.
    static let brand = LinearGradient(
        colors: [violet, v], startPoint: .leading, endPoint: .trailing)

    static let brandAngular = AngularGradient(
        colors: [violet, v, u, v, violet], center: .center)

    /// Headings: a serif at sizes that read as titles, the plain system face below that, for a field-guide feel.
    static func display(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        size >= 18 ? .system(size: size, weight: weight, design: .serif) : .system(size: size, weight: weight)
    }

    /// Numbers, timers and small labels: the system font with even-width digits, so counters don't jitter.
    static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}

/// The app's ground: a still dusk sky. Warm charcoal, a low amber glow at the horizon, a rufous haze high up and
/// faint diagonal lines like the barring on a kestrel's feathers. Drawn once (no animation), so it costs nothing
/// while the library is open. (Named for the old moving background, so every screen uses this one.)
struct AuroraBackground: View {
    var intensity: Double = 1

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x24170F), Theme.graphite, Color(hex: 0x0C0B0A)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Theme.violet.opacity(0.30 * intensity), .clear],
                           center: UnitPoint(x: 0.88, y: 0.02), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Theme.v.opacity(0.16 * intensity), .clear],
                           center: UnitPoint(x: 0.1, y: 1.05), startRadius: 0, endRadius: 560)
            Canvas { context, size in
                var lines = Path()
                let gap: CGFloat = 22
                var x = -size.height
                while x < size.width {
                    lines.move(to: CGPoint(x: x, y: size.height))
                    lines.addLine(to: CGPoint(x: x + size.height * 0.55, y: 0))
                    x += gap
                }
                context.stroke(lines, with: .color(Theme.wafer.opacity(0.018 * intensity)), lineWidth: 1)
            }
            .drawingGroup()
        }
        .background(Theme.graphite)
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

    /// A matte card: a warm raised surface with a fine cream edge and a squarer corner than the system's glass.
    func glassCard(cornerRadius: CGFloat = 24) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(8, cornerRadius * 0.6), style: .continuous)
        return self.background(Theme.substrate.opacity(0.94), in: shape)
            .overlay(shape.strokeBorder(Theme.wafer.opacity(0.10), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }

    /// The gradient ring and lift that mark the focused tile in controller mode.
    /// `scale` is the lift: wide controls (PadFocus) use a smaller one so they don't cover their neighbours.
    func focusRing(_ focused: Bool, cornerRadius: CGFloat, scale: CGFloat = 1.07, lineWidth: CGFloat = 4) -> some View {
        // Dusk: a solid amber ring with a thin dark gap inside it, and a gentler lift than before.
        self
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.graphite, lineWidth: focused ? lineWidth + 2 : 0)
                    .padding(-1))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius + 3, style: .continuous)
                    .strokeBorder(Theme.v, lineWidth: focused ? max(2, lineWidth - 1) : 0)
                    .padding(-4))
            .shadow(color: Theme.v.opacity(focused ? 0.35 : 0), radius: 14, y: 4)
            .scaleEffect(focused ? 1 + (scale - 1) * 0.6 : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.8), value: focused)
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
