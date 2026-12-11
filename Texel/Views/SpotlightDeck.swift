import SwiftUI

/// Landscape "Jump back in" layouts other than the spotlight row: book stacks, cinema and spines.
///
/// `position` is where the deck is, in games (1.4 is 40% of the way from the second game to the third). It is the
/// view's animatable data, so a drag sets it directly and the spring that settles it is played through `body` frame
/// by frame: every card's place, size, angle and order is worked out from it, and moves continuously.
struct SpotlightDeck: View, Animatable {
    enum Style: String, CaseIterable, Identifiable {
        case spotlight, stacks, cinema, spines
        var id: String { rawValue }
        static let key = "home.landscapeStyle"

        var title: String {
            switch self {
            case .spotlight: "Spotlight row"
            case .stacks: "Book stacks"
            case .cinema: "Cinema"
            case .spines: "Spines"
            }
        }

        /// How far a finger moves for one game.
        var step: CGFloat {
            switch self {
            case .spotlight: 400
            case .stacks: 190
            case .cinema: 150
            case .spines: 130
            }
        }
    }

    var position: Double
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    let style: Style
    let games: [Game]
    let width: CGFloat
    let height: CGFloat
    /// The console, title, facts and buttons for a game.
    let info: (Game, CGFloat) -> AnyView
    let open: (Game) -> Void
    let select: (Int) -> Void

    private var current: Int { min(max(Int(position.rounded()), 0), games.count - 1) }
    /// 1 when the deck rests on a game, 0 halfway between two: details fade out and back in as a game changes.
    private var settled: Double { max(0, 1 - abs(position - position.rounded()) * 2.4) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !games.isEmpty {
                switch style {
                case .stacks: stacks
                case .cinema: cinema
                case .spines: spines
                case .spotlight: EmptyView()
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    // MARK: Pieces

    private func art(_ game: Game, _ w: CGFloat, _ h: CGFloat, radius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return GameArtwork(game: game, showsTitle: false, art: .wide, isMixedGrid: true)
            .aspectRatio(contentMode: .fill)
            .frame(width: w, height: h)
            .clipShape(shape)
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.06)],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: 1) }
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    // MARK: Book stacks

    /// The game in front heads a stack on the left, earlier games' edges showing behind it up and to the left. Its
    /// details and buttons sit in the open space beside it. The games to come lean away in a stack on the right; a
    /// swipe brings the nearest across onto the front of the left stack.
    private var stacks: some View {
        let w = min(width * 0.34, 330), h = w * 9 / 16
        let x0: CGFloat = 20 + 3 * 14, y0: CGFloat = 44
        let small: CGFloat = 0.58
        let rx = width - w * small - 3 * 22 - 28
        let infoX = x0 + w + 26
        return ZStack(alignment: .topLeading) {
            ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                let t = stackPlace(Double(index) - position, x0: x0, y0: y0, rx: rx, small: small)
                art(game, w, h)
                    .shadow(color: .black.opacity(0.5), radius: 14, y: 10)
                    .brightness(t.dim)
                    .scaleEffect(t.scale, anchor: .topLeading)
                    .rotation3DEffect(.degrees(t.angle), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.5)
                    .offset(x: t.x, y: t.y)
                    .opacity(t.opacity)
                    .zIndex(t.z)
                    .onTapGesture { index == current ? open(game) : select(index) }
                    .accessibilityElement()
                    .accessibilityLabel(game.displayTitle)
                    .accessibilityAddTraits(.isButton)
            }
            info(games[current], 24)
                .frame(width: max(160, rx - infoX - 18), alignment: .leading)
                .offset(x: infoX, y: y0 + 8)
                .opacity(settled)
                .zIndex(200)
            if current < games.count - 1 {
                Text("Up next ›".localized.uppercased())
                    .font(.system(size: 10, weight: .heavy, design: .rounded)).tracking(1.5)
                    .foregroundStyle(.white.opacity(0.55))
                    .offset(x: rx + 4, y: y0 + h * small + 34)
                    .zIndex(200)
                    .onTapGesture { select(current + 1) }
            }
        }
    }

    private struct Place {
        var x: CGFloat, y: CGFloat, scale: CGFloat, angle: Double, dim: Double, opacity: Double, z: Double
    }

    /// Where a card sits `d` games from the front: behind the front card (d < 0), crossing from the right stack to
    /// the front (0 < d < 1), or in the right stack (d >= 1).
    private func stackPlace(_ d: Double, x0: CGFloat, y0: CGFloat, rx: CGFloat, small: CGFloat) -> Place {
        func left(_ k: Double) -> Place {
            Place(x: x0 - CGFloat(k) * 14, y: y0 - CGFloat(k) * 10, scale: 1 - CGFloat(k) * 0.03, angle: 0,
                  dim: -min(k, 4) * 0.13, opacity: k <= 3 ? 1 : max(0, 4 - k), z: 100 - k * 10)
        }
        func right(_ j: Double) -> Place {
            Place(x: rx + CGFloat(j) * 22, y: y0 + 22 - CGFloat(j) * 12, scale: small * (1 - CGFloat(j) * 0.05),
                  angle: -28, dim: -0.05 - min(j, 4) * 0.15, opacity: j <= 3 ? 1 : max(0, 4 - j), z: 50 - j * 10)
        }
        if d <= 0 { return left(-d) }
        if d >= 1 { return right(d - 1) }
        // On its way onto the front of the left stack: above everything while it travels.
        let a = left(0), b = right(0), t = CGFloat(d)
        return Place(x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t), scale: lerp(a.scale, b.scale, t),
                     angle: b.angle * d, dim: b.dim * d, opacity: 1, z: 110)
    }

    // MARK: Cinema

    /// The game's art fills the stage, fading into the page; its details sit over it on the left. The other games run
    /// along a filmstrip on the right, the chosen one first and ringed.
    private var cinema: some View {
        let lower = min(max(Int(position.rounded(.down)), 0), games.count - 1)
        let blend = min(max(position - Double(lower), 0), 1)
        let tw: CGFloat = 116, th: CGFloat = 65, gap: CGFloat = 12
        let stripX = width * 0.5, stripY = height - th - 18
        return ZStack(alignment: .topLeading) {
            ZStack {
                hero(games[lower])
                if lower + 1 < games.count, blend > 0.001 { hero(games[lower + 1]).opacity(blend) }
            }
            .frame(width: width, height: height)
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3)],
                               startPoint: .leading, endPoint: .trailing)
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .allowsHitTesting(false)
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .leading, endPoint: .center)
                .frame(width: width, height: height)
                .allowsHitTesting(false)
            info(games[current], 28)
                .frame(width: width * 0.44, alignment: .leading)
                .offset(x: 20, y: height * 0.2)
                .opacity(settled)
            ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                let d = Double(index) - position
                let near = max(0, 1 - abs(d))
                art(game, tw, th, radius: 12)
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.brand, lineWidth: 2)
                            .padding(-4)
                            .opacity(near)
                    }
                    .shadow(color: .black.opacity(0.45), radius: 8, y: 5)
                    .scaleEffect(1 + 0.1 * near, anchor: .bottomLeading)
                    .brightness(-(1 - near) * 0.12)
                    .offset(x: stripX + CGFloat(d) * (tw + gap), y: stripY)
                    // Games already passed slide out to the left and fade.
                    .opacity(d < -0.4 ? max(0, 1 + (d + 0.4) * 2.5) : 1)
                    .onTapGesture { index == current ? open(game) : select(index) }
                    .accessibilityElement()
                    .accessibilityLabel(game.displayTitle)
                    .accessibilityAddTraits(.isButton)
            }
        }
    }

    private func hero(_ game: Game) -> some View {
        GameArtwork(game: game, showsTitle: false, art: .wide, isMixedGrid: true)
            .aspectRatio(contentMode: .fill)
            .frame(width: width, height: height)
            .clipped()
            .id(game.id)
    }

    // MARK: Spines

    /// The other games stand as slim spines with their titles up them; the chosen one opens out wide like a book
    /// drawn from the shelf, its details beside its art. Swiping opens the next spine as this one closes.
    private var spines: some View {
        let spine: CGFloat = 44, gap: CGFloat = 8
        let openWidth = min(width * 0.56, 520), h = height - 10
        let widths = games.indices.map { spine + (openWidth - spine) * CGFloat(max(0, 1 - abs(Double($0) - position))) }
        var xs: [CGFloat] = []
        var x: CGFloat = 0
        for w in widths { xs.append(x); x += w + gap }
        let lower = min(max(Int(position.rounded(.down)), 0), games.count - 1)
        let frac = CGFloat(min(max(position - Double(lower), 0), 1))
        let anchor = 20 + 2 * (spine + gap)
        let shift = anchor - (xs[lower] + frac * (widths[lower] + gap))
        return ZStack(alignment: .topLeading) {
            ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                let w = widths[index]
                let e = Double((w - spine) / (openWidth - spine))
                ZStack(alignment: .topLeading) {
                    art(game, w, h)
                        .brightness(-(1 - e) * 0.3)
                    LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.9), location: 0.62)],
                                   startPoint: .leading, endPoint: .trailing)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .opacity(e)
                        .allowsHitTesting(false)
                    // The title up the spine, read bottom to top as on a book's spine.
                    Text(game.displayTitle)
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                        .frame(width: h - 28, alignment: .leading)
                        .rotationEffect(.degrees(-90))
                        .frame(width: spine, height: h)
                        .shadow(color: .black.opacity(0.7), radius: 3)
                        .opacity(max(0, 1 - e * 2.5))
                        .allowsHitTesting(false)
                    if e > 0.4 {
                        info(game, 21)
                            .frame(width: openWidth * 0.42, alignment: .leading)
                            .padding(.trailing, 18)
                            .frame(width: w, height: h, alignment: .trailing)
                            .opacity(e * e)
                    }
                }
                .frame(width: w, height: h)
                .shadow(color: .black.opacity(0.5), radius: 12, y: 8)
                .offset(x: xs[index] + shift, y: 4)
                .zIndex(e)
                .onTapGesture { index == current ? open(game) : select(index) }
                .accessibilityLabel(game.displayTitle)
            }
        }
    }
}
