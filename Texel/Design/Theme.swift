import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

enum Theme {
    static let u = Color(hex: 0x3B6BFF)
    static let v = Color(hex: 0x2EE6C5)
    static let violet = Color(hex: 0x8A5CFF)
    static let rose = Color(hex: 0xFF5C9A)
    static let graphite = Color(hex: 0x080A12)
    static let substrate = Color(hex: 0x141927)
    static let wafer = Color(hex: 0xEEF1F5)

    /// The signature sweep: violet through U blue into V mint.
    static let brand = LinearGradient(
        colors: [violet, u, v], startPoint: .topLeading, endPoint: .bottomTrailing)

    static let brandAngular = AngularGradient(
        colors: [violet, u, v, u, violet], center: .center)

    /// Headings: the plain system face, set heavy and a little tight, for a console-menu feel.
    static func display(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight == .bold ? .heavy : weight)
    }

    /// Numbers, timers and small labels: the system font with even-width digits, so counters don't jitter.
    /// (It was a monospaced typewriter face, which read as retro.)
    static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}

/// The app's ground: a deep night with two slow pools of violet and blue light and a faint pixel grid, like the
/// glow of a screen in a dark room. Cheaper than a mesh: two radial gradients moved 20 times a second, and the grid
/// drawn once.
struct AuroraBackground: View {
    var intensity: Double = 1

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x0E1030), Theme.graphite, Color(hex: 0x060814)],
                           startPoint: .top, endPoint: .bottom)
            TimelineView(.animation(minimumInterval: 1 / 20)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let drift = CGFloat(sin(t * 0.13)) * 0.08, lift = CGFloat(cos(t * 0.11)) * 0.06
                ZStack {
                    RadialGradient(colors: [Theme.violet.opacity(0.62 * intensity), .clear],
                                   center: UnitPoint(x: 0.12 + drift, y: 0.04 + lift), startRadius: 0, endRadius: 430)
                    RadialGradient(colors: [Theme.u.opacity(0.55 * intensity), .clear],
                                   center: UnitPoint(x: 0.95 - drift, y: 0.3 - lift), startRadius: 0, endRadius: 400)
                    RadialGradient(colors: [Theme.v.opacity(0.13 * intensity), .clear],
                                   center: UnitPoint(x: 0.5 + drift, y: 1.05), startRadius: 0, endRadius: 520)
                }
            }
            Canvas { context, size in
                // A pixel matrix: one dot every 18 points, brighter where the light falls.
                let step: CGFloat = 18
                var dots = Path()
                var y: CGFloat = step / 2
                while y < size.height {
                    var x: CGFloat = step / 2
                    while x < size.width {
                        dots.addRect(CGRect(x: x, y: y, width: 1.4, height: 1.4))
                        x += step
                    }
                    y += step
                }
                context.fill(dots, with: .linearGradient(Gradient(colors: [.white.opacity(0.10 * intensity), .white.opacity(0.03)]),
                                                         startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
            .drawingGroup()
            .allowsHitTesting(false)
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

    /// Liquid Glass on iOS 26 and later, a material card before that.
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat = 24) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.12)))
        }
    }

    /// The gradient ring and lift that mark the focused tile in controller mode.
    /// `scale` is the lift: wide controls (PadFocus) use a smaller one so they don't cover their neighbours.
    func focusRing(_ focused: Bool, cornerRadius: CGFloat, scale: CGFloat = 1.07, lineWidth: CGFloat = 4) -> some View {
        self
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.brand, lineWidth: focused ? lineWidth : 0))
            .shadow(color: Theme.u.opacity(focused ? 0.65 : 0), radius: 22, y: 8)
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
