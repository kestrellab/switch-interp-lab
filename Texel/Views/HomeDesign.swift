import SwiftUI

/// How the home grid's game tiles stand off the background (Settings › Display › Home design).
enum TileStyle: String, CaseIterable, Identifiable {
    /// The art on its own, as before.
    case plain
    /// Each game on a solid dark card with its name.
    case card
    /// Each tile lit from below by its own art's colours, with a bright rim.
    case glow
    /// A bevelled frame lit from the top left, like a game case.
    case gameCase
    /// The whole grid on a darker raised panel.
    case shelf

    static let key = "home.tileStyle"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .plain: "Plain"
        case .card: "Card stock"
        case .glow: "Own glow"
        case .gameCase: "Game case"
        case .shelf: "Dark shelf"
        }
    }

    var detail: String {
        switch self {
        case .plain: "The art on its own."
        case .card: "Each game on a solid card with its name."
        case .glow: "Each tile glows in its own game's colours."
        case .gameCase: "A bevelled frame, like a case on a shelf."
        case .shelf: "The grid sits on a darker panel."
        }
    }

    static var current: TileStyle { TileStyle(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .plain }

    /// Names sit under the tile in these styles.
    var namesBelow: Bool { self != .plain }
}

/// One game in the home grid, drawn in a tile style. `accent` colours the console line on cards (the preview passes the
/// theme being tried).
struct StyledGameTile: View {
    let game: Game
    let style: TileStyle
    let kind: ArtKind
    let aspect: CGFloat
    let mixed: Bool
    /// The title drawn on the art itself (plain style in a console's own grid).
    let titleOnArt: Bool
    let showsName: Bool
    let lit: Bool
    var accent: Color = Theme.v

    var body: some View {
        switch style {
        case .plain:
            art(radius: 12)
                .overlay { shape(12).strokeBorder(.white.opacity(lit ? 0 : 0.12), lineWidth: 0.5) }
                .background { lift(12, opacity: 0.35, radius: 6, y: 4) }
                .focusRing(lit, cornerRadius: 12, scale: 1.05, lineWidth: 3)
        case .card:
            VStack(alignment: .leading, spacing: 6) {
                art(radius: 10)
                names
                    .padding(.horizontal, 3)
            }
            .padding(6)
            .padding(.bottom, 3)
            .background {
                shape(15)
                    .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.55), radius: 11, y: 9)
                    .overlay { shape(15).fill(accent.opacity(0.06)) }
                    .overlay { shape(15).strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .clear], startPoint: .top, endPoint: .center), lineWidth: 1) }
            }
            .focusRing(lit, cornerRadius: 15, scale: 1.05, lineWidth: 3)
        case .glow:
            VStack(alignment: .leading, spacing: 7) {
                art(radius: 12)
                    .overlay { shape(12).strokeBorder(.white.opacity(0.35), lineWidth: 1) }
                    .background { lift(12, opacity: 0.5, radius: 5, y: 3) }
                    .background { glow }
                    .focusRing(lit, cornerRadius: 12, scale: 1.05, lineWidth: 3)
                names
            }
        case .gameCase:
            VStack(alignment: .leading, spacing: 6) {
                art(radius: 9)
                    .overlay {
                        LinearGradient(stops: [.init(color: .white.opacity(0.22), location: 0), .init(color: .clear, location: 0.35)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                            .clipShape(shape(9))
                            .allowsHitTesting(false)
                    }
                    .overlay { shape(9).strokeBorder(.black.opacity(0.5), lineWidth: 1) }
                    .padding(5)
                    .background {
                        shape(14).fill(LinearGradient(stops: [.init(color: .white.opacity(0.32), location: 0),
                                                              .init(color: .white.opacity(0.04), location: 0.45),
                                                              .init(color: .black.opacity(0.55), location: 1)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                    .background { lift(14, opacity: 0.65, radius: 11, y: 10) }
                    .focusRing(lit, cornerRadius: 14, scale: 1.05, lineWidth: 3)
                names.padding(.horizontal, 2)
            }
        case .shelf:
            VStack(alignment: .leading, spacing: 7) {
                art(radius: 12)
                    .overlay { shape(12).strokeBorder(.white.opacity(0.16), lineWidth: 1) }
                    .background { lift(12, opacity: 0.8, radius: 8, y: 8) }
                    .focusRing(lit, cornerRadius: 12, scale: 1.05, lineWidth: 3)
                names
            }
        }
    }

    private func shape(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    /// A shadow cast by a plain rounded shape behind the tile. A shadow on the picture itself is worked out from its
    /// pixels each time it moves; a shape's is cheap, so scrolling the grid stays smooth.
    private func lift(_ radius: CGFloat, opacity: Double, radius blur: CGFloat, y: CGFloat) -> some View {
        shape(radius).fill(Color.black).shadow(color: .black.opacity(opacity), radius: blur, y: y)
    }

    private func art(radius: CGFloat) -> some View {
        GameArtwork(game: game, showsTitle: titleOnArt && !style.namesBelow, art: kind, isMixedGrid: mixed)
            .aspectRatio(aspect, contentMode: .fit)
            .clipShape(shape(radius))
    }

    /// The tile's own art, tiny and softened, spread out beneath it: a glow in the game's colours that costs a
    /// 16-point picture's blur rather than a full tile's.
    private var glow: some View {
        GeometryReader { proxy in
            let size = proxy.size
            GameArtwork(game: game, showsTitle: false, art: kind, isMixedGrid: mixed)
                .aspectRatio(contentMode: .fill)
                .frame(width: 16, height: max(16 * size.height / max(size.width, 1), 1))
                .clipped()
                .blur(radius: 2.2)
                .scaleEffect(size.width / 16 * 0.96)
                .frame(width: size.width, height: size.height)
                .offset(y: 12)
                .opacity(0.9)
                .saturation(1.4)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var names: some View {
        if showsName {
            VStack(alignment: .leading, spacing: 1) {
                Text(game.displayTitle)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(game.system.tag)
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(style == .card ? accent : .white.opacity(0.5))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension View {
    /// The dark raised panel the grid sits on in the Dark shelf style.
    @ViewBuilder
    func tileShelf(_ style: TileStyle) -> some View {
        if style == .shelf {
            self
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
                .background {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(LinearGradient(colors: [.black.opacity(0.62), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                        .overlay {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(LinearGradient(colors: [.white.opacity(0.14), .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                        }
                }
                .padding(.horizontal, -12)
        } else {
            self
        }
    }
}

/// "385 games across 12 consoles".
enum LibraryCount {
    static func line(games: Int, consoles: Int) -> String {
        let g = games == 1 ? "1 game".localized : String(format: "%d games".localized, games)
        let c = consoles == 1 ? "1 console".localized : String(format: "%d consoles".localized, consoles)
        return String(format: "%@ across %@".localized, g, c)
    }
}

// MARK: - Settings › Display › Home design

/// Pick the home screen's look and see it before it's used: the theme, the game tiles and the sideways "Jump back in".
/// Choices are tried on the preview at the top; Apply puts them on the real home screen.
struct HomeDesignView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TileStyle.key) private var savedTiles = TileStyle.plain.rawValue
    @AppStorage(SpotlightDeck.Style.key) private var savedLandscape = SpotlightDeck.Style.spotlight.rawValue
    @AppStorage(AppIconChoice.matchKey) private var iconMatchesTheme = true

    @State private var palette = ThemeStore.shared.palette
    @State private var tiles = TileStyle.current
    @State private var landscape = SpotlightDeck.Style.spotlight
    @State private var sideways = false
    @State private var loaded = false

    private var changed: Bool {
        palette != ThemeStore.shared.palette || tiles.rawValue != savedTiles || landscape.rawValue != savedLandscape
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    Picker("Preview", selection: $sideways) {
                        Text("Upright").tag(false)
                        Text("Sideways").tag(true)
                    }
                    .pickerStyle(.segmented)
                    HomeDesignPreview(palette: palette, tiles: tiles, landscape: landscape, sideways: sideways,
                                      games: Array(library.quickPlayGames(in: nil, limit: 6)) + library.games.prefix(9),
                                      consoles: library.systemsInLibrary.prefix(3).map { system in
                                          PreviewConsole(tag: system.tag, count: library.games.filter { $0.system == system }.count)
                                      },
                                      gameCount: library.games.count, consoleCount: library.systemsInLibrary.count)
                        .animation(.smooth(duration: 0.35), value: palette)
                        .animation(.smooth(duration: 0.35), value: tiles)
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                .listRowBackground(Color.clear)
            } footer: {
                Text(changed ? "This is a preview. Tap Apply to use it." : "This is your home screen now.")
            }

            Section("Colour theme") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                    ForEach(ThemePalette.allCases) { item in
                        let picked = item == palette
                        Button { palette = item } label: {
                            VStack(spacing: 5) {
                                LinearGradient(colors: item.swatches, startPoint: .topLeading, endPoint: .bottomTrailing)
                                    .frame(height: 36)
                                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(picked ? Color.white : .white.opacity(0.15), lineWidth: picked ? 2.5 : 1)
                                    }
                                Text(item.label.localized).font(.caption2.weight(picked ? .bold : .medium))
                                    .foregroundStyle(picked ? .primary : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.label.localized)
                        .accessibilityAddTraits(picked ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                ForEach(TileStyle.allCases) { style in
                    choiceRow(style.title, style.detail, picked: style == tiles) { tiles = style; sideways = false }
                }
            } header: {
                Text("Game tiles")
            }

            Section {
                ForEach(SpotlightDeck.Style.allCases) { style in
                    choiceRow(style.title, landscapeDetail(style), picked: style == landscape) { landscape = style; sideways = true }
                }
            } header: {
                Text("Jump back in, sideways")
            } footer: {
                Text("How the top row looks with the phone sideways. You can also change it from the menu on the row's label.")
            }
        }
        .navigationTitle("Home design")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply") { apply() }.disabled(!changed).fontWeight(.semibold)
            }
            ToolbarItem(placement: .cancellationAction) {
                if changed { Button("Undo") { load() } }
            }
        }
        .onAppear { if !loaded { load(); loaded = true } }
        .sensoryFeedback(.selection, trigger: palette)
        .sensoryFeedback(.selection, trigger: tiles)
        .sensoryFeedback(.selection, trigger: landscape)
    }

    private func choiceRow(_ title: String, _ detail: String, picked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.smooth) { action() } }) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.localized).foregroundStyle(.primary)
                    Text(detail.localized).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if picked { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(Theme.v) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func landscapeDetail(_ style: SpotlightDeck.Style) -> String {
        switch style {
        case .spotlight: "The front card in the middle, its neighbours angled either side."
        case .stacks: "Earlier games stacked behind, the next ones waiting on the right."
        case .cinema: "The game's art fills the top, the others on a filmstrip."
        case .spines: "The others stand as spines; the chosen one opens out."
        }
    }

    private func load() {
        withAnimation(.smooth) {
            palette = ThemeStore.shared.palette
            tiles = TileStyle(rawValue: savedTiles) ?? .plain
            landscape = SpotlightDeck.Style(rawValue: savedLandscape) ?? .spotlight
        }
    }

    private func apply() {
        savedTiles = tiles.rawValue
        savedLandscape = landscape.rawValue
        if palette != ThemeStore.shared.palette {
            withAnimation(.easeInOut(duration: 0.3)) { ThemeStore.shared.palette = palette }
            if iconMatchesTheme, UIApplication.shared.supportsAlternateIcons { AppIconChoice(theme: palette).apply() }
        }
    }
}

/// A console's tile in the preview's row.
private struct PreviewConsole: Hashable {
    let tag: String
    let count: Int
}

/// A small home screen in the choices being tried: the theme's background, the top row (upright or sideways) and the
/// first games in the chosen tile style.
private struct HomeDesignPreview: View {
    let palette: ThemePalette
    let tiles: TileStyle
    let landscape: SpotlightDeck.Style
    let sideways: Bool
    let games: [Game]
    let consoles: [PreviewConsole]
    let gameCount: Int
    let consoleCount: Int

    /// The home screen's own setting: with names hidden there, they are hidden here.
    @AppStorage(LibraryDisplay.hideNamesKey) private var hideNames = false
    @State private var deckPosition: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var colors: ThemePalette.Colors { palette.colors }
    private var brand: LinearGradient {
        LinearGradient(colors: palette.swatches, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    private var unique: [Game] {
        var seen = Set<Game.ID>()
        return games.filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        ZStack(alignment: .topLeading) {
            background
            if sideways { landscapeScreen } else { portraitScreen }
        }
        // From the top: a screen taller than the preview runs off the bottom, as a real one does.
        .frame(height: sideways ? 210 : 430, alignment: .top)
        .frame(maxWidth: sideways ? .infinity : 250)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.2), lineWidth: 1.5) }
        .shadow(color: Color(hex: colors.u).opacity(0.35), radius: 18, y: 8)
        .frame(maxWidth: .infinity)
        .task(id: sideways) { await cycle() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the home screen")
    }

    private var background: some View {
        let m = colors.middle, b = colors.bottom
        return LinearGradient(colors: [Color(hex: colors.violet).opacity(0.7), Color(hex: m.1), Color(hex: b.1), Color(hex: colors.graphite)],
                              startPoint: .topLeading, endPoint: .bottom)
    }

    private var logo: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkle").font(.system(size: 9, weight: .bold)).foregroundStyle(.orange)
                .frame(width: 16, height: 16).background(Color(white: 0.1), in: RoundedRectangle(cornerRadius: 4))
            Text("kestrel lab").font(.system(size: 11, weight: .heavy, design: .rounded)).foregroundStyle(.white)
        }
    }

    private var portraitScreen: some View {
        let list = unique
        return VStack(alignment: .leading, spacing: 9) {
            logo
            if let first = list.first { stage(first) }
            HStack(spacing: 6) {
                consoleTile("All".localized, gameCount, selected: true)
                ForEach(consoles, id: \.self) { consoleTile($0.tag, $0.count, selected: false) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("All games").font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                Text(LibraryCount.line(games: gameCount, consoles: consoleCount))
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 10) {
                ForEach(list.prefix(6)) { game in
                    StyledGameTile(game: game, style: tiles, kind: .portrait, aspect: ArtKind.portrait.aspectRatio(), mixed: true,
                                   titleOnArt: false, showsName: !hideNames, lit: false, accent: Color(hex: colors.v))
                        .environment(\.font, .system(size: 8))
                }
            }
            .tileShelf(tiles)
        }
        .padding(12)
    }

    /// The home screen's top row: the cover, with the console, the title and the buttons beside it.
    private func stage(_ game: Game) -> some View {
        HStack(alignment: .bottom, spacing: 9) {
            GameArtwork(game: game, showsTitle: false, art: .portrait, isMixedGrid: true)
                .aspectRatio(ArtKind.portrait.aspectRatio(), contentMode: .fit)
                .frame(width: 84)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 7, y: 5)
            VStack(alignment: .leading, spacing: 4) {
                Text(game.system.name.uppercased())
                    .font(.system(size: 7, weight: .heavy, design: .rounded)).tracking(0.8)
                    .foregroundStyle(Color(hex: colors.v)).lineLimit(1)
                Text(game.displayTitle)
                    .font(Theme.display(15)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7)
                HStack(spacing: 5) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill").font(.system(size: 8, weight: .black))
                        Text("Play").font(Theme.display(10))
                    }
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(brand, in: Capsule())
                    ForEach(["info", "star"], id: \.self) { symbol in
                        Image(systemName: symbol).font(.system(size: 9, weight: .bold))
                            .frame(width: 26, height: 26)
                            .background(.black.opacity(0.35), in: Circle())
                    }
                }
                .foregroundStyle(.white)
            }
            Spacer(minLength: 0)
        }
    }

    private func consoleTile(_ title: String, _ count: Int, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(spacing: 0) {
            Text(title).font(.system(size: 9, weight: .heavy, design: .rounded))
            Text("\(count)").font(Theme.mono(7, weight: .bold)).foregroundStyle(.white.opacity(selected ? 0.85 : 0.7))
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        .frame(minWidth: 40)
        .frame(height: 33)
        .background { if selected { shape.fill(brand) } else { shape.fill(.black.opacity(0.3)) } }
        .overlay { shape.strokeBorder(.white.opacity(selected ? 0.4 : 0.22), lineWidth: 0.7) }
        .shadow(color: Color(hex: colors.u).opacity(selected ? 0.5 : 0), radius: 6, y: 2)
    }

    private var landscapeScreen: some View {
        let list = Array(unique.prefix(7))
        let shown = list.isEmpty ? nil : list[min(max(Int(deckPosition.rounded()), 0), list.count - 1)]
        return ZStack(alignment: .topLeading) {
            // Cinema: the game's art fills the screen behind, as on the home screen.
            if landscape == .cinema, let shown {
                cinemaArt(shown)
                    .id(shown.id)
                    .transition(.opacity)
            }
            landscapeContent(list)
        }
        .animation(.smooth(duration: 0.5), value: shown?.id)
    }

    /// Sized from the preview, never sizing it: art left to choose its own size made the whole screen taller than the
    /// preview and pushed the top of it out of view. Drawn large enough that wide banners fill it too.
    private func cinemaArt(_ game: Game) -> some View {
        GeometryReader { geo in
            let height = geo.size.height * 0.85
            let side = max(geo.size.width, height * 2.2)
            GameArtwork(game: game, showsTitle: false, art: .wide, isMixedGrid: true, showsSystemTag: false)
                .frame(width: side, height: side)
                .frame(width: geo.size.width, height: height)
                .clipped()
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.58),
                                           .init(color: .clear, location: 0.96)], startPoint: .top, endPoint: .bottom)
                }
                .overlay {
                    LinearGradient(colors: [Color(hex: colors.graphite).opacity(0.85), .clear], startPoint: .leading, endPoint: .center)
                }
        }
    }

    private func landscapeContent(_ list: [Game]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            logo
            Text("JUMP BACK IN").font(.system(size: 8, weight: .heavy)).tracking(1.2).foregroundStyle(.white.opacity(0.7))
            GeometryReader { proxy in
                let scale: CGFloat = 0.42
                let width = proxy.size.width / scale
                Group {
                    if landscape == .spotlight || list.isEmpty {
                        spotlightRow(list, width: width)
                    } else {
                        SpotlightDeck(position: deckPosition, style: landscape, games: list, width: width, height: 236,
                                      info: { game, size in AnyView(deckInfo(game, size)) }, open: { _ in }, select: { _ in })
                    }
                }
                .frame(width: width, height: 250, alignment: .topLeading)
                .scaleEffect(scale, anchor: .topLeading)
                .allowsHitTesting(false)
            }
            // The deck's 250 points at that scale; the library starts under it, as on the home screen.
            .frame(height: 105)
            VStack(alignment: .leading, spacing: 1) {
                Text("All games").font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                Text(LibraryCount.line(games: gameCount, consoles: consoleCount))
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(12)
    }

    private func deckInfo(_ game: Game, _ size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(game.system.name.uppercased()).font(.system(size: 11, weight: .heavy)).tracking(1.4).foregroundStyle(Color(hex: colors.v))
            Text(game.displayTitle).font(Theme.display(size)).foregroundStyle(.white).lineLimit(2)
            HStack(spacing: 6) {
                Image(systemName: "play.fill")
                Text("Play").font(Theme.display(16))
            }
            .foregroundStyle(.white).padding(.horizontal, 18).frame(height: 44).background(brand, in: Capsule())
            .padding(.top, 8)
        }
    }

    /// The spotlight row, drawn still: the front card with its neighbours angled behind it.
    private func spotlightRow(_ list: [Game], width: CGFloat) -> some View {
        let cw = min(width * 0.5, 520), ch = cw * 9 / 16
        let index = min(max(Int(deckPosition.rounded()), 0), max(list.count - 1, 0))
        return ZStack {
            ForEach(Array(list.enumerated()), id: \.element.id) { offset, game in
                let d = Double(offset) - deckPosition
                if abs(d) < 2.2 {
                    GameArtwork(game: game, showsTitle: false, art: .wide, isMixedGrid: true)
                        .aspectRatio(16 / 9, contentMode: .fill)
                        .frame(width: cw, height: ch)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(alignment: .bottomLeading) {
                            if offset == index {
                                HStack(spacing: 6) { Image(systemName: "play.fill"); Text("Play").font(Theme.display(16)) }
                                    .foregroundStyle(.white).padding(.horizontal, 18).frame(height: 44)
                                    .background(brand, in: Capsule()).padding(18)
                            }
                        }
                        .rotation3DEffect(.degrees(-d * 36), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                        .scaleEffect(1 - min(abs(d), 1) * 0.2)
                        .offset(x: CGFloat(d) * (cw * 0.7))
                        .brightness(-min(abs(d), 1) * 0.22)
                        .zIndex(-abs(d))
                }
            }
        }
        .frame(width: width, height: 236)
    }

    /// Steps through the games every few seconds, so each layout shows how it moves.
    private func cycle() async {
        deckPosition = 0
        let count = max(min(unique.count, 7), 1)
        guard sideways, count > 1, !reduceMotion else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2.2))
            if Task.isCancelled { return }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.84)) {
                deckPosition = deckPosition + 1 >= Double(count) ? 0 : deckPosition + 1
            }
        }
    }
}
