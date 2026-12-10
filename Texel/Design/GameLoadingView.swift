import SwiftUI

/// What a game's screen shows while its core boots: the game's own artwork far out of focus, the Kestrel Lab
/// kestrel beating its wings (the loading indicator), then the console and title.
/// It fills the game's screen (not the controls) and scales from a small portrait screen to a full TV picture.
/// It fades in after a moment, so a game that starts at once never flashes it.
struct GameLoadingView: View {
    let game: Game
    var status = "Starting game"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let compact = size.height < 300
            let mark = min(size.height * (compact ? 0.38 : 0.30), size.width * 0.26, 150)
            ZStack {
                backdrop
                VStack(spacing: compact ? 8 : 14) {
                    LoadingMark(animated: !reduceMotion)
                        .frame(width: mark, height: mark)
                    VStack(spacing: compact ? 2 : 5) {
                        Text(game.system.name.uppercased())
                            .font(.custom("Oxanium-Bold", size: compact ? 10 : 12, relativeTo: .caption2))
                            .tracking(1.6)
                            .foregroundStyle(Theme.v)
                        Text(game.displayTitle)
                            .font(Theme.display(compact ? 17 : 24))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    Text(status.localized)
                        .font(.system(size: compact ? 11 : 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 16)
            }
            .frame(width: size.width, height: size.height)
        }
        .clipped()
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.35).delay(0.3)) { shown = true } }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Starting %@".localized, game.displayTitle))
    }

    private var backdrop: some View {
        ZStack {
            Theme.graphite
            GameArtwork(game: game, showsTitle: false, art: .wide, showsSystemTag: false)
                .scaledToFill()
                .blur(radius: 22)
                .opacity(0.75)
                .scaleEffect(1.2)
            LinearGradient(colors: [Theme.violet.opacity(0.22), Theme.u.opacity(0.10), Theme.v.opacity(0.16)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Theme.graphite.opacity(0.35), Theme.graphite.opacity(0.7)], center: .center, startRadius: 20, endRadius: 420)
        }
    }
}

