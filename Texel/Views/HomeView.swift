import SwiftUI

/// The touch layout: an iOS-style library with search, carousels and a cover grid.
/// In landscape (compact height) it drops the large title and packs headers onto one line so covers get the room.
struct HomeView: View {
    /// False while the console grid is on screen over it: the controller then drives the grid.
    var isActive = true
    @Environment(AppModel.self) private var app
    @Environment(LibraryStore.self) private var library
    @Environment(LauncherStore.self) private var launcher
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var query = ""
    @State private var system: GameSystem?
    @State private var directLaunchApp: StoreApp?
    @State private var barSearching = false
    /// Jump back in: the game in front, and the row's width (for the card size and the room after the last game).
    @State private var quickScrolled: UUID?
    @State private var quickRowWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var barSearchFocused: Bool
    @AppStorage("library.sort") private var sortRaw = LibrarySort.title.rawValue
    @State private var filter = LibraryFilter()
    @State private var naming: CollectionNameRequest?
    @State private var renaming: Game?
    /// The game whose system is being changed in the system picker (long-press › Change system).
    @State private var changingSystem: Game?
    /// Settings › Hide game names in the grid: covers only.
    @AppStorage(LibraryDisplay.hideNamesKey) private var hideNames = false
    /// The "Get all missing manuals" sheet (`ManualBatch`).
    @State private var showManualBatch = false

    /// The game in the spotlight: the one last tapped on the shelf, or else the last one played.
    @State private var focusedID: UUID?
    /// The page the spotlight carousel shows (follows swipes; set with the shelf).
    @State private var carouselID: UUID?
    /// The carousel's width, for centring the front card in landscape.
    @State private var carouselWidth: CGFloat = 0
    /// How far the carousel has scrolled, in cards (1.5 is halfway from the second to the third), so the backdrop
    /// blends from one game's colours to the next as the finger moves rather than switching when a card settles.
    @State private var carouselScroll = CarouselScroll()
    /// The landscape layout of the top row (Settings › Display, or the menu on its label).
    @AppStorage(TileStyle.key) private var tileStyleRaw = TileStyle.plain.rawValue
    @AppStorage(SpotlightDeck.Style.key) private var landscapeStyleRaw = SpotlightDeck.Style.spotlight.rawValue

    private var landscapeStyle: SpotlightDeck.Style { SpotlightDeck.Style(rawValue: landscapeStyleRaw) ?? .spotlight }

    /// The carousel's games: the recent ones, with a game picked on the shelf added in front when it isn't one of them.
    private var spotlightGames: [Game] {
        var recent = library.quickPlayGames(in: system, limit: 10)
        if recent.isEmpty, let first = games.first ?? library.games.first { recent = [first] }
        if let focusedID, !recent.contains(where: { $0.id == focusedID }),
           let picked = library.games.first(where: { $0.id == focusedID }) {
            recent.insert(picked, at: 0)
        }
        return recent
    }

    private var focusedGame: Game? {
        if let focusedID, let game = library.games.first(where: { $0.id == focusedID }) { return game }
        return spotlightGames.first
    }

    private var sort: LibrarySort { LibrarySort(rawValue: sortRaw) ?? .title }
    private var games: [Game] { library.games(in: system, matching: query, sort: sort, filter: filter) }
    private var compact: Bool { verticalSizeClass == .compact }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let wide = geometry.size.width > geometry.size.height * 1.15
                if library.games.isEmpty {
                    ScrollView { emptyLibrary.padding(.top, 8) }
                } else if wide {
                    // Landscape: the consoles ride in the bar (inline on an iPad), the recent games stay big across
                    // the top, and the rest of the library runs underneath; the whole page scrolls together.
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if !compact { consoleDock(compact: false) }
                            spotlightCarousel(wide: true)
                            shelfContent(wide: true)
                        }
                        .padding(.top, 2)
                    }
                    .scrollIndicators(.hidden)
                    .softScrollEdges()
                } else {
                    // Upright: the spotlight stays put at the top and the shelf scrolls under it, as on a console.
                    VStack(spacing: 0) {
                        stagePanel(wide: false)
                        shelf(wide: false)
                    }
                }
            }
            .background {
                SpotlightBackdrop(games: spotlightGames, scroll: carouselScroll, fallback: focusedGame,
                                  cinema: compact && landscapeStyle == .cinema)
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            // The title lives in the page, not the bar: with four buttons the bar has no room for it once it collapses.
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .uprightSearch(text: $query, enabled: !compact)
            .toolbar {
                logoItem
                filterItem
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if compact {
                        // Landscape has no room for a search field under the bar, so search opens in the bar itself.
                        Button {
                            barSearching.toggle()
                            if !barSearching { query = "" }
                        } label: { Image(systemName: barSearching ? "xmark" : "magnifyingglass") }
                            .accessibilityLabel(barSearching ? "Close search" : "Search")
                    }
                    Button { app.layoutMode = .grid } label: { Image(systemName: "square.grid.2x2") }
                        .accessibilityLabel("Switch to grid layout")
                    Button { app.showPanel = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Quick menu")
                    Menu {
                        Button { app.showAddGames = true } label: { Label("Add games, BIOS & manuals", systemImage: "tray.and.arrow.down") }
                        if ManualLibrary.shared.onlineReady {
                            Button { showManualBatch = true } label: { Label("Get all missing manuals", systemImage: "book.closed") }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add")
                    Button { app.showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
            // White reads on every part of the gradient; the mint accent does not.
            .tint(.white)
            .collectionNamePrompt($naming) { id in if case .create(adding: nil) = naming { filter.collection = id } }
            .gameRenamePrompt($renaming)
            // Year, genre and players for games added since the last look (one game at a time, in the background).
            .task(id: library.games.count) { library.fillMissingFacts() }
            .onChange(of: library.collections) {
                if let id = filter.collection, !library.collections.contains(where: { $0.id == id }) { filter.collection = nil }
            }
        }
        .sheet(isPresented: $showManualBatch) { Group { ManualBatchSheet() }.texelEnvironment() }
        .sheet(item: $directLaunchApp) { item in Group { DirectLaunchSheet(app: item) }.texelEnvironment() }
        .sheet(item: $changingSystem) { game in Group {
            SystemPickerSheet(current: game.system, suggested: SystemPickerSheet.suggestions(for: game)) { system in
                library.setSystem(system, for: game)
            }
        }.texelEnvironment() }
        // A controller works here too: the d-pad moves through Jump back in, the consoles and the games; A plays the
        // game in front or opens a tile; Y favourites; X opens the game's page; the shoulders change console.
        .padFocusScope("home", initial: "home.spotlight", active: isActive, back: {
            if !query.isEmpty { query = "" } else if system != nil { withAnimation(.snappy) { system = nil } }
        }, extra: { command in
            switch command {
            case .previousTab, .nextTab:
                stepConsole(command == .nextTab ? 1 : -1)
                return true
            default:
                return false
            }
        })
    }

    /// The shoulder buttons: the console before or after this one in the chips (All first).
    private func stepConsole(_ step: Int) {
        let order: [GameSystem?] = [nil] + library.systemsInLibrary
        let index = order.firstIndex(of: system) ?? 0
        let next = min(max(index + step, 0), order.count - 1)
        guard next != index else { return }
        withAnimation(.snappy) { system = order[next] }
    }

    /// Starts a game: straight in, or through its page when something must be explained first.
    private func play(_ game: Game) {
        if GameLaunch.startsDirectly(game, file: library.fileURL(for: game)) {
            library.markPlayed(game)
            app.playingGame = game
        } else {
            PlayRequest.request(game.id)
            app.selectedGame = game
        }
    }

    /// The controller on the Jump back in row: left and right move through it, A plays, Y favourites, X opens the page.
    private func spotlightCommand(_ command: PadCommand, _ picks: [Game]) {
        guard let current = focusedGame else { return }
        switch command {
        case .left, .right:
            guard let index = picks.firstIndex(where: { $0.id == current.id }) else { return }
            let next = min(max(index + (command == .right ? 1 : -1), 0), picks.count - 1)
            guard next != index else { return }
            withAnimation(.smooth(duration: 0.45)) { carouselID = picks[next].id }
        case .confirm: play(current)
        case .favorite: library.toggleFavorite(current)
        case .secondary: app.selectedGame = current
        default: break
        }
    }

    private var logo: some View {
        HStack(spacing: 7) {
            TexelMark().frame(width: 28, height: 28)
            Text("kestrel lab").font(Theme.display(21)).foregroundStyle(.white)
        }
        .fixedSize()
        .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kestrel Lab")
        .accessibilityAddTraits(.isHeader)
    }

    /// The logo is a label, not a control, so it sits in the bar without the glass capsule buttons get.
    @ToolbarContentBuilder
    private var logoItem: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { logo }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { logo }
        }
    }

    /// The system filters, shown in the middle of the navigation bar in landscape.
    @ViewBuilder
    private var barFilters: some View {
        if compact && !library.games.isEmpty {
            if barSearching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.7))
                    TextField("Search your games", text: $query)
                        .focused($barSearchFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: 420, minHeight: 36)
                .background(.white.opacity(0.14), in: Capsule())
                .onAppear { barSearchFocused = true }
            } else {
                consoleDock(compact: true).frame(maxWidth: 460)
            }
        }
    }

    @ToolbarContentBuilder
    private var filterItem: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .principal) { barFilters }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .principal) { barFilters }
        }
    }

    /// Which artwork the game grid shows, its tile shape and the narrowest a tile may be.
    /// One system selected: that console's box scans. Otherwise wide art upright and portrait art in landscape.
    private var gridArt: (kind: ArtKind, aspect: CGFloat, minWidth: CGFloat) {
        if let system { return (.box, system.boxAspect, compact ? 112 : 150) }
        if compact { return (.portrait, ArtKind.portrait.aspectRatio(), 104) }
        return (.wide, ArtKind.wide.aspectRatio(), 150)
    }

    // MARK: Spotlight

    /// The top (or, in landscape, the left): the spotlight carousel and the console dock.
    private func stagePanel(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            spotlightCarousel(wide: wide)
            consoleDock(compact: false)
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    /// Recent games, one per page: swipe sideways for the next. The page in front is the spotlit game, and the whole
    /// screen (backdrop and Play) follows it.
    private func spotlightCarousel(wide: Bool) -> some View {
        let picks = spotlightGames
        let current = carouselID ?? focusedGame?.id
        let played = focusedGame?.lastPlayedAt != nil
        let recentIDs = Set(library.quickPlayGames(in: system, limit: 10).map(\.id))
        let pickedOffShelf = focusedGame.map { !recentIDs.contains($0.id) } ?? false
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                let heading = Text((pickedOffShelf ? "Selected" : played ? "Jump back in" : "Quick play").localized.uppercased())
                    .font(.system(size: 12, weight: .heavy, design: .rounded)).tracking(1.6)
                    .foregroundStyle(.white.opacity(0.72))
                    .contentTransition(.opacity)
                if wide {
                    // The layout can be changed right here, to try each one with its animation.
                    Menu {
                        Picker("Layout", selection: $landscapeStyleRaw) {
                            ForEach(SpotlightDeck.Style.allCases) { Text($0.title.localized).tag($0.rawValue) }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            heading
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    .accessibilityLabel("Layout")
                } else {
                    heading
                }
                Spacer(minLength: 0)
                if picks.count > 1 { pageDots(picks, current: current) }
            }
            .padding(.horizontal, 20)
            .accessibilityAddTraits(.isHeader)

            if wide && landscapeStyle != .spotlight {
                deck(picks)
            } else {
            ScrollView(.horizontal) {
                // Not lazy: a lazy stack doesn't keep zIndex between its cells, so a neighbour could be drawn over
                // the front card. The row holds at most eleven games.
                HStack(alignment: .center, spacing: wide ? Self.wideGap : 0) {
                    ForEach(Array(picks.enumerated()), id: \.element.id) { index, game in
                        if wide {
                            // Landscape: a centred card with its neighbours either side, turned away in depth like
                            // cards on a shelf; only the front one carries buttons.
                            // Neighbours tuck partly behind the front card, angled, so the front game is always seen
                            // whole: the card nearest the middle is drawn on top.
                            wideStage(game, front: game.id == current)
                                .frame(width: wideCardWidth)
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    let v = phase.value, d = min(abs(v), 1)
                                    return content
                                        .rotation3DEffect(.degrees(reduceMotion ? 0 : -v * 36), axis: (x: 0, y: 1, z: 0),
                                                          perspective: 0.5)
                                        .scaleEffect(reduceMotion ? 1 : 1 - d * 0.2)
                                        .offset(x: reduceMotion ? 0 : -v * (Self.wideGap + wideCardWidth * 0.3))
                                        .brightness(-d * 0.22)
                                }
                                .zIndex(-Double(abs(index - (picks.firstIndex { $0.id == current } ?? 0))))
                        } else {
                            tallStage(game)
                                .containerRelativeFrame(.horizontal)
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    content
                                        .opacity(phase.isIdentity ? 1 : 0.25)
                                        .scaleEffect(phase.isIdentity || reduceMotion ? 1 : 0.94)
                                        .offset(x: reduceMotion ? 0 : phase.value * -36)
                                }
                        }
                    }
                }
                .scrollTargetLayout()
            }
            // Landscape: the front card sits in the middle, with room for its neighbours either side.
            .contentMargins(.horizontal, wide ? max(20, (carouselWidth - wideCardWidth) / 2) : 0, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { carouselWidth = $0 }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x + $0.contentInsets.leading } action: { _, x in
                let step = wide ? wideCardWidth + Self.wideGap : max(carouselWidth, 1)
                // Only the backdrop reads this, so scrolling redraws the backdrop and not the whole page. Steps of
                // 1/50 of a card: smooth to the eye, and no redraw for a sub-pixel move.
                let next = (max(0, Double(x / step)) * 50).rounded() / 50
                if next != carouselScroll.progress { carouselScroll.progress = next }
            }
            .scrollTargetBehavior(WheelScroll(step: wide ? wideCardWidth + Self.wideGap : max(carouselWidth, 1)))
            .scrollPosition(id: $carouselID, anchor: wide ? .center : nil)
            .onScrollPhaseChange { _, phase in
                carouselScroll.spinning = phase == .interacting || phase == .decelerating
                // The page follows once, where the wheel stops.
                if phase == .idle { spotlight(carouselID) }
            }
            // Only as tall as a page: otherwise it shares the screen's height with the shelf and leaves a gap above.
            .fixedSize(horizontal: false, vertical: true)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .accessibilityIdentifier("quickPlayShelf")
            }
        }
        .onChange(of: carouselID) { _, id in if !carouselScroll.spinning { spotlight(id) } }
        .onChange(of: system) {
            focusedID = nil
            carouselID = nil
        }
        // The deck ticks by itself as its games pass.
        .sensoryFeedback(.selection, trigger: wide && landscapeStyle != .spotlight ? nil : carouselID)
        .padFocusable("home.spotlight", style: .ring(cornerRadius: 24), captures: [.left, .right, .favorite, .secondary]) { command in
            spotlightCommand(command, picks)
        }
    }

    private func spotlight(_ id: UUID?) {
        guard let id, id != focusedID else { return }
        withAnimation(.easeInOut(duration: 0.35)) { focusedID = id }
    }

    // MARK: Stacks, cinema and spines

    private func deck(_ picks: [Game]) -> some View {
        let style = landscapeStyle
        let height: CGFloat = style == .cinema ? 250 : 236
        // Its own view, holding its own position: a drag redraws the deck, not the whole home screen.
        return DeckShelf(style: style, games: picks, width: max(carouselWidth, 300), height: height,
                         selectedID: carouselID ?? focusedID, scroll: carouselScroll,
                         info: { game, size in AnyView(deckInfo(game, titleSize: size)) },
                         open: { app.selectedGame = $0 },
                         settled: { id in if carouselID != id { carouselID = id } })
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { carouselWidth = $0 }
            .accessibilityIdentifier("quickPlayShelf")
            // Every card here is landscape: look for wide art for the games that have none.
            .task(id: picks.map(\.id)) { picks.forEach { library.prepareGridArt(for: $0, preferring: .wide) } }
    }

    /// The console, title, facts and buttons, beside the art rather than on it.
    private func deckInfo(_ game: Game, titleSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(game.system.name.uppercased())
                .font(.system(size: 11, weight: .heavy, design: .rounded)).tracking(1.4)
                .foregroundStyle(Theme.v)
            Text(game.displayTitle)
                .font(Theme.display(titleSize))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
            factsLine(game)
            HStack(spacing: 10) {
                playButton(game)
                stageButton("info", label: "Game page") { app.selectedGame = game }
                stageButton(game.isFavorite ? "star.fill" : "star", label: game.isFavorite ? "Remove favorite" : "Favorite") {
                    library.toggleFavorite(game)
                }
            }
            .padding(.top, 10)
        }
    }

    private func pageDots(_ picks: [Game], current: UUID?) -> some View {
        HStack(spacing: 5) {
            ForEach(picks) { game in
                let on = game.id == current
                Capsule()
                    .fill(on ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.white.opacity(0.28)))
                    .frame(width: on ? 18 : 6, height: 6)
                    .onTapGesture { withAnimation(.smooth(duration: 0.45)) { carouselID = game.id } }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: current)
        .accessibilityHidden(true)
    }

    private static let wideGap: CGFloat = 26

    /// Half the row, so a good part of each neighbour shows, and never so big the card fills a tablet.
    private var wideFullWidth: CGFloat {
        guard carouselWidth > 0 else { return 460 }
        return min(max(carouselWidth * 0.5, 340), 620)
    }

    /// As tall as wide art across that width would be.
    private var wideArtHeight: CGFloat { (wideFullWidth - 20) / ArtKind.wide.aspectRatio() }

    /// Narrower than wide art, so a cover fills more of the card; on a phone, still wide enough for its title and
    /// buttons. With the card's 10 points either side.
    private var wideCardWidth: CGFloat { max(wideArtHeight * 1.85, min(wideFullWidth - 20, 380)) + 20 }

    /// Landscape: the game's wide artwork as one card, with the console, title, facts and (on the front card) the
    /// buttons laid over its lower edge.
    private func wideStage(_ game: Game, front: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack(alignment: .bottomLeading) {
            Button {
                // A card beside the front one slides to the front (the colours blend across as it moves).
                if front { app.selectedGame = game } else { withAnimation(.smooth(duration: 0.45)) { carouselID = game.id } }
            } label: {
                GameArtwork(game: game, showsTitle: false, art: .wide, isMixedGrid: true)
                    .frame(width: wideCardWidth - 20, height: wideArtHeight)
                    .clipped()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(front ? "Open \(game.displayTitle)" : "Show \(game.displayTitle)")
            // Darker only where the words are, and only on the card in front, which is the one that shows them.
            LinearGradient(stops: [.init(color: .clear, location: 0.42), .init(color: .black.opacity(0.5), location: 0.7),
                                   .init(color: .black.opacity(0.8), location: 1)], startPoint: .top, endPoint: .bottom)
                .opacity(front ? 1 : 0)
                .animation(.smooth(duration: 0.25), value: front)
                .allowsHitTesting(false)
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(game.system.name.uppercased())
                        .font(.system(size: 11, weight: .heavy, design: .rounded)).tracking(1.4)
                        .foregroundStyle(Theme.v)
                    Text(game.displayTitle)
                        .font(Theme.display(20))
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
                    factsLine(game)
                }
                .opacity(front ? 1 : 0)
                .animation(.smooth(duration: 0.25), value: front)
                .allowsHitTesting(false)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    playButton(game)
                    stageButton("info", label: "Game page") { app.selectedGame = game }
                    stageButton(game.isFavorite ? "star.fill" : "star", label: game.isFavorite ? "Remove favorite" : "Favorite") {
                        library.toggleFavorite(game)
                    }
                    .sensoryFeedback(.impact(weight: .light), trigger: game.isFavorite)
                }
                .opacity(front ? 1 : 0)
                .scaleEffect(front ? 1 : 0.9, anchor: .bottomTrailing)
                .allowsHitTesting(front)
                .animation(.smooth(duration: 0.25), value: front)
            }
            .padding(16)
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.06)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1) }
        .shadow(color: .black.opacity(0.45), radius: 14, y: 10)
        .shadow(color: Theme.violet.opacity(0.4), radius: 26, y: 12)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .task { library.prepareGridArt(for: game, preferring: .wide) }
        .id(game.id)
    }

    private func playButton(_ game: Game) -> some View {
        Button {
            // Straight into the game. Only when something must be explained first (a missing BIOS, a game to
            // decrypt) does its page open, and start it from there.
            play(game)
        } label: {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: "play.fill").font(.system(size: 14, weight: .black)).offset(x: 1)
                Text("Play").font(Theme.display(16))
            }
            .foregroundStyle(.white)
            .fixedSize()
            .padding(.horizontal, 18)
            .frame(height: 44)
            .background(Theme.brand, in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.8) }
            .shadow(color: Theme.u.opacity(0.6), radius: 12, y: 4)
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("spotlight.play")
    }

    /// Upright: the tilted cover beside the console, title, facts and buttons.
    private func tallStage(_ game: Game) -> some View {
        // As big as a 390-point-wide phone allows with Play, info and favorite still on one line beside it.
        let coverWidth: CGFloat = 136
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return HStack(alignment: .bottom, spacing: 14) {
            Button { app.selectedGame = game } label: {
                GameArtwork(game: game, showsTitle: false, art: .portrait, isMixedGrid: true)
                    .aspectRatio(ArtKind.portrait.aspectRatio(), contentMode: .fit)
                    .frame(width: coverWidth)
                    .clipShape(shape)
                    // A glossy sheen and a lit edge, like a real case catching the light.
                    .overlay {
                        LinearGradient(colors: [.white.opacity(0.22), .clear, .clear], startPoint: .topLeading, endPoint: .center)
                            .clipShape(shape)
                            .allowsHitTesting(false)
                    }
                    .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.06)],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 8)
                    .shadow(color: Theme.violet.opacity(0.5), radius: 26, x: -4, y: 12)
                    .rotation3DEffect(.degrees(reduceMotion ? 0 : 5), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.7)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Open \(game.displayTitle)")
            .task { library.prepareGridArt(for: game, preferring: .portrait) }
            .task { library.prepareGridArt(for: game, preferring: .wide) }

            VStack(alignment: .leading, spacing: 6) {
                Text(game.system.name.uppercased())
                    .font(.system(size: 11, weight: .heavy, design: .rounded)).tracking(1.4)
                    .foregroundStyle(Theme.v)
                    .lineLimit(1)
                Text(game.displayTitle)
                    .font(Theme.display(24))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                factsLine(game)
                HStack(spacing: 10) {
                    playButton(game)
                    stageButton("info", label: "Game page") { app.selectedGame = game }
                    stageButton(game.isFavorite ? "star.fill" : "star", label: game.isFavorite ? "Remove favorite" : "Favorite") {
                        library.toggleFavorite(game)
                    }
                    .sensoryFeedback(.impact(weight: .light), trigger: game.isFavorite)
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .id(game.id)
    }

    /// One quiet line under the title: when it was last played, then year, genre and play time where known.
    private func factsLine(_ game: Game) -> some View {
        var parts: [String] = []
        if let played = game.lastPlayedAt {
            parts.append(played.formatted(.relative(presentation: .named)).capitalizedFirst)
        } else {
            parts.append("Not played yet".localized)
        }
        if let year = game.releaseYear { parts.append(String(year)) }
        if let genre = game.genre, !genre.isEmpty { parts.append(genre) }
        let hours = game.totalPlaySeconds / 3600
        if hours >= 1 { parts.append(String(format: "%.0f h".localized, hours)) }
        return Text(parts.joined(separator: "  ·  "))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.66))
            .lineLimit(1)
    }

    private func stageButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 42, height: 42)
                .glassCard(cornerRadius: 21)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label.localized)
    }

    /// The consoles as small tiles, like cartridges in a dock: the tag and how many games it holds. Compact is the
    /// landscape bar's version: one line, shorter. Tiles fade as they leave the row instead of being cut off.
    private func consoleDock(compact: Bool) -> some View {
        let counts = Dictionary(grouping: library.games, by: \.system).mapValues(\.count)
        let inset: CGFloat = compact ? 10 : 20
        return ScrollView(.horizontal) {
            HStack(spacing: compact ? 8 : 10) {
                dockTile("All", count: library.games.count, selected: system == nil, compact: compact) { system = nil }
                    .padFocusable("chip.all", cornerRadius: compact ? 11 : 15) { withAnimation(.snappy) { system = nil } }
                ForEach(library.systemsInLibrary) { item in
                    dockTile(item.tag, count: counts[item] ?? 0, selected: system == item, compact: compact) { system = item }
                        .padFocusable("chip.\(item.rawValue)", cornerRadius: compact ? 11 : 15) { withAnimation(.snappy) { system = item } }
                }
            }
            .padding(.horizontal, inset)
            // Room for the chosen tile's glow to fade out on its own: cut by the row's edge, it showed as a box.
            .padding(.vertical, (compact ? 4 : 8) + Self.glowRoom)
            .background { dockGlow(tiles: library.systemsInLibrary.count + 1, inset: inset) }
        }
        .scrollIndicators(.hidden)
        // No mask over the row: inside one, the tiles' glass has nothing behind it to blur. Each tile fades itself as
        // it leaves (dockTile).
        // Touches in the extra room go to what's above and below, not to the row.
        .contentShape(VerticalInset(amount: Self.glowRoom))
        // The extra room overlaps what's above and below, so the row takes the same space as before.
        .padding(.vertical, -Self.glowRoom)
    }

    private static let glowRoom: CGFloat = 18
    private static let glowStrength = 0.6
    private static let glowCurve: [Gradient.Stop] = {
        let strengths: [Double] = [0, 0.04, 0.15, 0.36, 0.58, 0.7, 0.58, 0.36, 0.15, 0.04, 0]
        return strengths.enumerated().map { Gradient.Stop(color: .black.opacity($0.element), location: CGFloat($0.offset) / 10) }
    }()

    /// The theme's colours glowing behind the tiles. One layer for the row: a glow for each tile would fall on the tile
    /// beside it. It fades to nothing before the row's edges, so no edge of it shows, and it is gradients only, with no
    /// blur to work out while scrolling.
    private func dockGlow(tiles: Int, inset: CGFloat) -> some View {
        // The colours come round again every few tiles, so a long row has all of them on the screen at once.
        let sweep = [Theme.violet, Theme.u, Theme.v, Theme.u]
        let colors = (0...max(2, tiles / 2)).map { sweep[$0 % sweep.count] }
        let first = colors[0], last = colors[colors.count - 1]
        let fade = inset + 14
        return HStack(spacing: 0) {
            LinearGradient(colors: [first.opacity(0), first], startPoint: .leading, endPoint: .trailing).frame(width: fade)
            LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [last, last.opacity(0)], startPoint: .leading, endPoint: .trailing).frame(width: fade)
        }
        .mask {
            // A soft curve, strongest behind the tiles' middles.
            LinearGradient(stops: Self.glowCurve, startPoint: .top, endPoint: .bottom)
        }
        .padding(.horizontal, -14)
        .opacity(Self.glowStrength)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func dockTile(_ title: String, count: Int, selected: Bool, compact: Bool,
                          action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 11 : 15, style: .continuous)
        return Button(action: action) {
            Group {
                if compact {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(title.localized).font(.system(size: 13, weight: .heavy, design: .rounded))
                        Text("\(count)").font(Theme.mono(10, weight: .bold))
                            .foregroundStyle(.white.opacity(selected ? 0.85 : 0.7))
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                } else {
                    VStack(spacing: 1) {
                        Text(title.localized)
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .minimumScaleFactor(0.7)
                        Text("\(count)")
                            .font(Theme.mono(10, weight: .bold))
                            .foregroundStyle(.white.opacity(selected ? 0.85 : 0.7))
                    }
                    .frame(minWidth: 56)
                    .padding(.horizontal, 6)
                    .frame(height: 52)
                }
            }
            .lineLimit(1)
            .foregroundStyle(.white)
            .background {
                if selected {
                    shape.fill(Theme.brand)
                        // A lit top edge, so the chosen tile reads as raised.
                        .overlay { shape.fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)) }
                } else {
                    dockGlass(shape)
                }
            }
            .overlay { shape.strokeBorder(.white.opacity(selected ? 0.4 : 0.22), lineWidth: 1) }
            .shadow(color: Theme.u.opacity(selected ? 0.6 : 0), radius: compact ? 8 : 12, y: 3)
            .scaleEffect(selected && !compact ? 1.06 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selected)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(title.localized), \(count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
            content.opacity(max(0, 1 - abs(phase.value) * 1.6))
        }
    }

    /// A console tile's ground: the same glass as the bar's buttons, darkened a little so the white names read over
    /// bright art.
    @ViewBuilder
    private func dockGlass(_ shape: RoundedRectangle) -> some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(.black.opacity(0.3)), in: shape)
        } else {
            shape.fill(.ultraThinMaterial).overlay { shape.fill(.black.opacity(0.25)) }
        }
    }

    /// The covers. A tap puts a game in the spotlight; tapping the spotlit one again opens its page.
    private func shelf(wide: Bool) -> some View {
        ScrollView { shelfContent(wide: wide) }
        // The covers dissolve into the spotlight above instead of being cut off at a hard edge.
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                                   .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func shelfContent(wide: Bool) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                // Centred on one line: the title, its count pill, the sort and the filter button share a middle, so
                // the round button and the pill don't ride on the text's baseline.
                HStack(alignment: .center, spacing: 8) {
                    Text((system?.name ?? "All games").localized).font(Theme.display(19))
                        .contentTransition(.opacity)
                    Text("\(games.count)")
                        .font(Theme.mono(12, weight: .bold))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 7).frame(height: 20)
                        .background(.white.opacity(0.1), in: Capsule())
                        .contentTransition(.numericText())
                    Spacer(minLength: 0)
                    Text(sort.label.localized)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.5))
                    organizeMenu
                }
                .lineLimit(1)
                .animation(.snappy, value: system)
                if system == nil, !games.isEmpty {
                    // How big the library is: its games and how many consoles they're for.
                    Text(LibraryCount.line(games: games.count, consoles: Set(games.map(\.system)).count))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.top, -6)
                        .contentTransition(.numericText())
                }
                if !library.collections.isEmpty { collectionChips.padding(.horizontal, -20) }
                if system == .wii && WiiNAND.canOpenMiiChannel { OpenMiiChannelButton(prominent: true) }
                if games.isEmpty {
                    Group {
                        if !query.isEmpty {
                            Text("No games match \"\(query)\".")
                        } else if filter.collection != nil || filter.isNarrowing {
                            Text("No games here yet. Add games to a collection from their long-press menu or their page.")
                        } else {
                            Text("No games for this system yet.")
                        }
                    }
                    .foregroundStyle(.secondary)
                }
                coverShelf(wide: wide)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 40)
    }

    private func coverShelf(wide: Bool) -> some View {
        let kind: ArtKind = system == nil ? .portrait : .box
        let aspect = system?.boxAspect ?? ArtKind.portrait.aspectRatio()
        let columns = [GridItem(.adaptive(minimum: wide ? 128 : 104, maximum: 190), spacing: 14)]
        let spot = focusedGame?.id
        let tileStyle = TileStyle(rawValue: tileStyleRaw) ?? .plain
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
            ForEach(games) { game in
                let lit = game.id == spot
                Button {
                    if lit {
                        app.selectedGame = game
                    } else {
                        withAnimation(.snappy(duration: 0.35)) {
                            focusedID = game.id
                            carouselID = game.id
                        }
                    }
                } label: {
                    StyledGameTile(game: game, style: tileStyle, kind: kind, aspect: aspect, mixed: system == nil,
                                   titleOnArt: system != nil && !hideNames, showsName: !hideNames, lit: lit)
                        .contentShape(Rectangle())
                        .scrollTransition(.animated(.easeOut(duration: 0.2))) { content, phase in
                            content
                                .opacity(phase.isIdentity ? 1 : 0.4)
                                .scaleEffect(phase.isIdentity || reduceMotion ? 1 : 0.92)
                        }
                }
                .buttonStyle(PressableStyle())
                .padFocusable("game.\(game.id.uuidString)", style: .ring(cornerRadius: 12), captures: [.favorite, .secondary]) { command in
                    switch command {
                    case .confirm, .secondary: app.selectedGame = game
                    case .favorite: library.toggleFavorite(game)
                    default: break
                    }
                }
                .accessibilityLabel("\(game.displayTitle), \(game.system.name)")
                .accessibilityHint(lit ? "Opens the game" : "Shows the game in the spotlight")
                .task(id: kind) {
                    if system == nil { library.prepareGridArt(for: game, preferring: kind) }
                    else { library.prepareBoxTileArt(for: game, aspect: aspect) }
                }
                .contextMenu {
                    ChangeArtworkButton(game: game, slot: kind)
                    Button { library.toggleFavorite(game) } label: {
                        Label(game.isFavorite ? "Remove favorite" : "Favorite", systemImage: "star")
                    }
                    CollectionMenu(game: game) { naming = .create(adding: game.id) }
                    Button { renaming = game } label: { Label("Rename", systemImage: "pencil") }
                    Button { changingSystem = game } label: {
                        Label("Change system", systemImage: "arrow.left.arrow.right")
                    }
                    Button(role: .destructive) { library.delete(game) } label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
        .tileShelf(tileStyle)
    }

    // MARK: Sections

    private func header(_ title: String, _ subtitle: String? = nil) -> some View {
        Group {
            if compact {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title.localized).font(Theme.display(20))
                    if let subtitle { Text(subtitle.localized).font(.subheadline).foregroundStyle(.secondary) }
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.localized).font(Theme.display(22))
                    if let subtitle { Text(subtitle.localized).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 20)
    }

    private var emptyLibrary: some View {
        VStack(alignment: .leading, spacing: 16) {
            TexelMark().frame(width: 64, height: 64)
            Text("Add your first game").font(Theme.display(26))
            Text("Pick game files, archives or a whole folder. Kestrel Lab unpacks them, sorts each game by system and finds its cover. BIOS files and game manuals (PDF) can go in the same way.")
                .font(.callout).foregroundStyle(.secondary)
            Button { app.showAddGames = true } label: {
                Label("Add games, BIOS & manuals", systemImage: "tray.and.arrow.down")
                    .font(Theme.display(17))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Theme.brand, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(22)
        .frame(maxWidth: 560, alignment: .leading)
        .glassCard(cornerRadius: 28)
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func quickPlayShelf(height: CGFloat) -> some View {
        let picks = library.quickPlayGames(in: system)
        if let first = picks.first {
            // Every game gets a wide card. The one in front nearly fills the row and the next peeks in, so each game is
            // shown big. Swiping pages one game at a time; the cards only scale and dim (no layout change), so the row
            // scrolls natively and the incoming card grows with the finger.
            let aspect = ArtKind.wide.aspectRatio()
            // Nearly the row's width in portrait; on short landscape screens the cards stay close to the row's usual height.
            let cardWidth = max(160, min(quickRowWidth - 20 - 56, height * (compact ? 1.15 : 1.7) * aspect))
            let cardHeight = cardWidth / aspect
            let current = quickScrolled ?? first.id
            VStack(alignment: .leading, spacing: compact ? 7 : 10) {
                header(first.lastPlayedAt == nil ? "Quick play" : "Jump back in")
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, -14)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(picks) { game in
                            quickPlayCard(game, current: game.id == current, width: cardWidth, height: cardHeight)
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    content
                                        .scaleEffect(phase.isIdentity || reduceMotion ? 1 : 0.88, anchor: .center)
                                        .opacity(phase.isIdentity ? 1 : 0.55)
                                }
                        }
                    }
                    .scrollTargetLayout()
                    // Room above and below for the front card's glow.
                    .padding(.vertical, 14)
                }
                .scrollClipDisabled()
                .scrollPosition(id: $quickScrolled, anchor: .leading)
                .contentMargins(.leading, 20, for: .scrollContent)
                // Room after the last game so it can come to the front like the others.
                .contentMargins(.trailing, max(20, quickRowWidth - cardWidth - 20), for: .scrollContent)
                .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
                .scrollIndicators(.hidden)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { quickRowWidth = $0 }
                .accessibilityIdentifier("quickPlayShelf")
                .id(first.id)
                .onChange(of: first.id) { quickScrolled = nil }
            }
        }
    }

    /// A tap on the card in front opens the game; a tap on the peeking one brings it to the front.
    private func quickPlayCard(_ game: Game, current: Bool, width: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            if current {
                app.selectedGame = game
            } else {
                withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.3)) { quickScrolled = game.id }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                GameArtwork(game: game, showsTitle: false, art: .wide, isMixedGrid: true)
                    .frame(width: width, height: height)
                    .clipShape(shape)
                    // The card in front wears the controller view's focus ring: the brand gradient and a soft glow.
                    .overlay { shape.strokeBorder(current ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.white.opacity(0.16)),
                                                  lineWidth: current ? 3 : 0.5) }
                    .shadow(color: Theme.u.opacity(current ? 0.6 : 0), radius: 18, y: 6)
                    .animation(.easeOut(duration: 0.25), value: current)
                HStack(spacing: 5) {
                    Image(systemName: "play.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.brand)
                        .opacity(current ? 1 : 0)
                    Text(game.displayTitle)
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .lineLimit(1)
                    Text(game.system.tag)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 2)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(game.displayTitle), \(game.system.name)")
        .accessibilityHint(current ? "Opens the game" : "Brings the game to the front")
        .accessibilityIdentifier("quickPlay.\(game.id.uuidString)")
        .contextMenu { ChangeArtworkButton(game: game, slot: .wide) }
        .task { library.prepareGridArt(for: game, preferring: .wide) }
    }

    private var systemChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip("All", selected: system == nil) { system = nil }
                ForEach(library.systemsInLibrary) { item in
                    chip(item.tag, selected: system == item) { system = item }
                }
            }
            .padding(.horizontal, compact ? 0 : 20)
        }
        .scrollIndicators(.hidden)
    }

    private var emulated: some View {
        let subtitle = String(format: "%lld across %lld systems".localized, library.games.count, library.systemsInLibrary.count)
        return VStack(alignment: .leading, spacing: 14) {
            if compact {
                HStack {
                    header(system?.name ?? "All games", "\(games.count)")
                    Spacer(minLength: 0)
                    organizeMenu.padding(.trailing, 20)
                }
            } else {
                HStack {
                    header("Your games", subtitle)
                    Spacer(minLength: 0)
                    organizeMenu.padding(.trailing, 20)
                }
                systemChips
                if !library.collections.isEmpty { collectionChips }
            }
            // The Wii's Mii Channel, from the player's own imported NAND (Settings › System files › Wii).
            if system == .wii && WiiNAND.canOpenMiiChannel {
                OpenMiiChannelButton(prominent: true).padding(.horizontal, 20)
            }

            if games.isEmpty {
                Group {
                    if !query.isEmpty {
                        Text("No games match \"\(query)\".")
                    } else if filter.collection != nil || filter.isNarrowing {
                        Text("No games here yet. Add games to a collection from their long-press menu or their page.")
                    } else {
                        Text("No games for this system yet.")
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
            }

            gameGrid.padding(.horizontal, 20)
        }
    }

    private var gameGrid: some View {
        let art = gridArt
        let mixed = system == nil
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let columns = [GridItem(.adaptive(minimum: art.minWidth, maximum: art.kind == .wide ? 320 : 230), spacing: 14)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(games) { game in
                Button { app.selectedGame = game } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        GameArtwork(game: game, showsTitle: !mixed && !hideNames, art: art.kind, isMixedGrid: mixed)
                            .aspectRatio(art.aspect, contentMode: .fit)
                            .clipShape(shape)
                            .overlay { if mixed { shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5) } }
                        if mixed && !hideNames {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(game.displayTitle)
                                    .font(.system(.caption, design: .rounded, weight: .semibold))
                                    .lineLimit(2, reservesSpace: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(game.system.tag)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 2)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(game.displayTitle), \(game.system.name)")
                .task(id: art.kind) { if mixed { library.prepareGridArt(for: game, preferring: art.kind) } }
                .contextMenu {
                    ChangeArtworkButton(game: game, slot: art.kind)
                    Button { library.toggleFavorite(game) } label: {
                        Label(game.isFavorite ? "Remove favorite" : "Favorite", systemImage: "star")
                    }
                    CollectionMenu(game: game) { naming = .create(adding: game.id) }
                    Button { renaming = game } label: { Label("Rename", systemImage: "pencil") }
                    Button { changingSystem = game } label: {
                        Label("Change system", systemImage: "arrow.left.arrow.right")
                    }
                    Button(role: .destructive) { library.delete(game) } label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
    }

    /// The player's collections as chips under the console chips; a long press renames or deletes one.
    private var collectionChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.stack").foregroundStyle(.secondary).accessibilityHidden(true)
                ForEach(library.collections) { collection in
                    chip(collection.name, selected: filter.collection == collection.id) {
                        filter.collection = filter.collection == collection.id ? nil : collection.id
                    }
                    .contextMenu {
                        Button { naming = .rename(collection.id) } label: { Label("Rename", systemImage: "pencil") }
                        Button(role: .destructive) { library.deleteCollection(collection.id) } label: {
                            Label("Delete collection", systemImage: "trash")
                        }
                    }
                }
                chip("+", selected: false) { naming = .create(adding: nil) }
                    .accessibilityLabel("New collection")
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
    }

    /// Sort order, filters (genre, players, decade, favorites) and collections, in one button beside the header.
    private var organizeMenu: some View {
        Menu {
            Picker(selection: $sortRaw) {
                ForEach(LibrarySort.allCases) { item in
                    Label(item.label.localized, systemImage: item.symbol).tag(item.rawValue)
                }
            } label: { Label("Sort by", systemImage: "arrow.up.arrow.down") }
            .pickerStyle(.menu)

            Menu {
                Picker("Collection", selection: $filter.collection) {
                    Text("All games").tag(GameCollection.ID?.none)
                    ForEach(library.collections) { collection in
                        Text(collection.name).tag(GameCollection.ID?.some(collection.id))
                    }
                }
                Divider()
                Button { naming = .create(adding: nil) } label: { Label("New collection…", systemImage: "plus") }
                if let id = filter.collection {
                    Button { naming = .rename(id) } label: { Label("Rename collection", systemImage: "pencil") }
                    Button(role: .destructive) { library.deleteCollection(id) } label: { Label("Delete collection", systemImage: "trash") }
                }
            } label: { Label("Collections", systemImage: "rectangle.stack") }

            Section("Filter") {
                Toggle(isOn: $filter.favoritesOnly) { Label("Favorites", systemImage: "star") }
                let genres = library.genresInLibrary
                if !genres.isEmpty {
                    Picker(selection: $filter.genre) {
                        Text("Any genre").tag(String?.none)
                        ForEach(genres, id: \.self) { Text($0).tag(String?.some($0)) }
                    } label: { Label("Genre", systemImage: "theatermasks") }
                    .pickerStyle(.menu)
                }
                Picker(selection: $filter.minPlayers) {
                    Text("Any number").tag(Int?.none)
                    ForEach([2, 3, 4], id: \.self) { count in
                        Text(String(format: "%lld or more players".localized, count)).tag(Int?.some(count))
                    }
                } label: { Label("Players", systemImage: "person.2") }
                .pickerStyle(.menu)
                let decades = library.decadesInLibrary
                if !decades.isEmpty {
                    Picker(selection: $filter.decade) {
                        Text("Any year").tag(Int?.none)
                        ForEach(decades, id: \.self) { decade in Text(verbatim: "\(decade)s").tag(Int?.some(decade)) }
                    } label: { Label("Released", systemImage: "calendar") }
                    .pickerStyle(.menu)
                }
                if filter.isNarrowing {
                    Button(role: .destructive) {
                        let collection = filter.collection
                        filter = LibraryFilter()
                        filter.collection = collection
                    } label: { Label("Clear filters", systemImage: "xmark") }
                }
            }
        } label: {
            Image(systemName: filter.isNarrowing ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.title3)
                .foregroundStyle(.white)
                .frame(minWidth: 36, minHeight: 36)
        }
        .accessibilityLabel("Sort and filter")
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.localized)
                .font(Theme.mono(13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background {
                    if selected {
                        Capsule().fill(Theme.brand)
                    } else {
                        Capsule().fill(.white.opacity(0.12))
                    }
                }
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    /// The standard search field, used when the phone is upright. Landscape searches from the bar instead.
    @ViewBuilder
    func uprightSearch(text: Binding<String>, enabled: Bool) -> some View {
        if enabled {
            self.searchable(text: text, prompt: "Search your games")
        } else {
            self
        }
    }
}

/// Behind the library: the spotlit game's own artwork, blurred into a wash of its colours and tinted toward the
/// brand's violet and blue, so the whole screen takes on the game you're looking at. Still (no animation): it only
/// changes, with a cross-fade, when another game is picked.
/// How far the spotlight carousel has scrolled, in cards. Its own object so that scrolling redraws only the views
/// that read it (the backdrop), not the page around them.
@Observable final class CarouselScroll {
    var progress: Double = 0
    /// Under a finger or still running on. Nothing is redrawn for it.
    @ObservationIgnored var spinning = false
}

struct SpotlightBackdrop: View {
    /// The carousel's games, in order, and how far it has scrolled through them.
    let games: [Game]
    let scroll: CarouselScroll
    private var progress: Double { scroll.progress }
    /// Shown when the carousel is empty.
    let fallback: Game?
    /// The Cinema layout: the game's own art, sharp, fills the top of the screen behind everything.
    var cinema = false

    var body: some View {
        let lower = games.isEmpty ? 0 : min(Int(progress.rounded(.down)), games.count - 1)
        let blend = games.isEmpty ? 0 : min(max(progress - Double(lower), 0), 1)
        let first = games.isEmpty ? fallback : games[lower]
        let next = lower + 1 < games.count ? games[lower + 1] : nil
        ZStack {
            Theme.graphite
            // The game in front, with the next one fading in over it as it slides toward the middle.
            if cinema {
                ZStack {
                    ForEach(shown(first, next, blend), id: \.game.id) { hero($0.game).opacity($0.share) }
                }
                // Fades into the page at the bottom, and darkens on the left where the details sit.
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.5),
                                           .init(color: .clear, location: 0.82)], startPoint: .top, endPoint: .bottom)
                }
                LinearGradient(stops: [.init(color: Theme.graphite.opacity(0.85), location: 0), .init(color: Theme.graphite.opacity(0.35), location: 0.38),
                                       .init(color: .clear, location: 0.6)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [Theme.violet.opacity(0.18), .clear], startPoint: .top, endPoint: .center)
            } else {
                // Together always 0.6 strong, shared evenly: the one underneath counts for what the other lets through,
                // so nothing of it is left to vanish when the next game arrives.
                let under = 0.6 * (1 - blend) / (1 - 0.6 * blend)
                ForEach(shown(first, next, blend), id: \.game.id) {
                    layer($0.game).opacity($0.game.id == first?.id ? under : 0.6 * $0.share)
                }
                LinearGradient(colors: [Theme.violet.opacity(0.42), Theme.u.opacity(0.2), Theme.graphite.opacity(0.88), Theme.graphite],
                               startPoint: .topLeading, endPoint: .bottom)
            }
        }
        .clipped()
        .ignoresSafeArea()
        // Only jumps (a console picked, a game chosen off the shelf) animate; scrolling sets the blend directly.
        // Quick enough that several picks in a row don't pile up into a long wash of colour.
        .animation(.smooth(duration: 0.45), value: first?.id)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The game in front and the one coming, by game: the next one stays the same view when it becomes the front one.
    private func shown(_ first: Game?, _ next: Game?, _ blend: Double) -> [(game: Game, share: Double)] {
        var list: [(game: Game, share: Double)] = []
        if let first { list.append((first, 1)) }
        if let next, blend > 0.001, next.id != first?.id { list.append((next, blend)) }
        return list
    }

    /// One game's artwork, sharp, across the top of the screen (Cinema).
    private func hero(_ game: Game) -> some View {
        GeometryReader { geo in
            GameArtwork(game: game, showsTitle: false, art: .wide, isMixedGrid: true)
                .aspectRatio(contentMode: .fill)
                .frame(width: geo.size.width, height: geo.size.height * 0.85)
                .clipped()
        }
        .id(game.id)
        .transition(.opacity)
    }

    /// One game's artwork as a soft wash of its colours. Drawn small and blurred there, then stretched: the same
    /// look as a big blur for a fraction of the work, as it redraws while the carousel scrolls.
    private func layer(_ game: Game) -> some View {
        GeometryReader { geo in
            GameArtwork(game: game, showsTitle: false, art: .wide, isMixedGrid: true)
                .aspectRatio(contentMode: .fill)
                .frame(width: 96, height: 72)
                .clipped()
                .blur(radius: 9, opaque: true)
                .saturation(1.35)
                .drawingGroup()
                .scaleEffect(max(geo.size.width / 96, geo.size.height / 72) * 1.2)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .id(game.id)
        .transition(.opacity)
    }
}

/// A rectangle with its top and bottom pulled in, for hit testing.
private struct VerticalInset: Shape {
    let amount: CGFloat
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: 0, dy: amount)) }
}

/// Buttons that give a little under the finger: a quick press-in and spring back.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).capitalized + dropFirst() }
}

/// The stacks, cinema and spines deck with its drag. It keeps its own position, so following a finger redraws only
/// the deck; the home screen hears only where it settles. A wheel (DeckWheel): a fast swipe passes several games.
private struct DeckShelf: View {
    let style: SpotlightDeck.Style
    let games: [Game]
    let width: CGFloat
    let height: CGFloat
    let selectedID: Game.ID?
    let scroll: CarouselScroll
    let info: (Game, CGFloat) -> AnyView
    let open: (Game) -> Void
    let settled: (Game.ID) -> Void

    @State private var position: Double = 0
    @State private var dragStart: Double?
    @State private var wheel = DeckWheel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Finger travel for one game: about half the screen, so a short swipe stays on the next game.
    private var step: CGFloat { max(width * 0.45, 180) }
    private var last: Double { Double(max(games.count - 1, 0)) }

    var body: some View {
        SpotlightDeck(position: position, style: style, games: games, width: width, height: height,
                      info: info, open: { if !stopped() { open($0) } }, select: { if !stopped() { settle(Double($0)) } },
                      goal: position, wheel: wheel)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        // From where it is on screen: a finger put on a turning wheel takes hold of it there.
                        let start = dragStart ?? wheel.shown
                        if dragStart == nil {
                            dragStart = start
                            wheel.turn += 1
                        }
                        position = min(max(start - Double(value.translation.width / step), -0.3), last + 0.3)
                        let blend = (min(max(position, 0), last) * 50).rounded() / 50
                        if blend != scroll.progress { scroll.progress = blend }
                    }
                    .onEnded { value in
                        let start = dragStart ?? position
                        dragStart = nil
                        let speed = -Double(value.velocity.width / step)
                        settle(DeckWheel.landing(from: start, at: position, speed: speed, last: last), speed: speed)
                    }
            )
            .onAppear { sync(animated: false) }
            .onChange(of: selectedID) { sync(animated: true) }
            .onChange(of: style) { sync(animated: false) }
    }

    private func settle(_ target: Double, speed: Double = 0) {
        guard games.indices.contains(Int(target)) else { return }
        let way = target - wheel.shown, id = games[Int(target)].id
        wheel.turn += 1
        let turn = wheel.turn
        // The page hears of a neighbour at once, and of a game further off when the wheel gets there.
        let far = abs(way) > 1.5
        let animation: Animation = reduceMotion ? .easeInOut(duration: 0.2)
            : speed == 0 ? .spring(response: 0.5, dampingFraction: 0.86) : DeckWheel.spin(way: way, speed: speed)
        withAnimation(animation) { position = target } completion: {
            if far && turn == wheel.turn { settled(id) }
        }
        withAnimation(.smooth(duration: 0.4)) { scroll.progress = target }
        if !far { settled(id) }
    }

    /// A tap on a turning wheel stops it at the nearest game, and does nothing else.
    private func stopped() -> Bool {
        guard abs(wheel.shown - position) > 0.1 else { return false }
        settle(min(max(wheel.shown.rounded(), 0), last))
        return true
    }

    /// Follows a game chosen elsewhere (the shelf, the page dots).
    private func sync(animated: Bool) {
        guard dragStart == nil, let id = selectedID ?? games.first?.id,
              let index = games.firstIndex(where: { $0.id == id }), Double(index) != position else { return }
        wheel.turn += 1
        if animated {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { position = Double(index) }
        } else {
            position = Double(index)
        }
        scroll.progress = Double(index)
    }
}
