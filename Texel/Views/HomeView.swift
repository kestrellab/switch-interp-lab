import SwiftUI

/// The touch layout: an iOS-style library with search, carousels and a cover grid.
/// In landscape (compact height) it drops the large title and packs headers onto one line so covers get the room.
struct HomeView: View {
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

    private var sort: LibrarySort { LibrarySort(rawValue: sortRaw) ?? .title }
    private var games: [Game] { library.games(in: system, matching: query, sort: sort, filter: filter) }
    private var compact: Bool { verticalSizeClass == .compact }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: compact ? 18 : 26) {
                        if !compact {
                            greeting
                                .padding(.horizontal, 20)
                                .padding(.bottom, -8)
                        }
                        if library.games.isEmpty {
                            emptyLibrary
                        } else {
                            if query.isEmpty && !compact {
                                continueHero(width: geometry.size.width)
                            } else if query.isEmpty {
                                let height = compact ? min(104, max(76, geometry.size.height * 0.31))
                                                     : min(174, max(98, geometry.size.width * 0.215))
                                quickPlayShelf(height: height)
                            }
                            emulated
                        }
                    }
                    .padding(.top, compact ? 4 : 0)
                    .padding(.bottom, compact ? 24 : 40)
                }
                .softScrollEdges()
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .background { AuroraBackground() }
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
                systemChips.frame(maxWidth: 420)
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

    /// The top of the library (upright): a greeting by time of day over the library's size, in place of a plain title.
    private var greeting: some View {
        let hour = Calendar.current.component(.hour, from: .now)
        let hello = hour < 5 ? "Late night session" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        return VStack(alignment: .leading, spacing: 3) {
            Text(hello.localized)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.brand)
            Text("Ready to play?")
                .font(Theme.display(30))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Upright: the most recent game as one big Continue card with its own Play button, and the next few as a strip
    /// of small tiles under it (each opens its game).
    @ViewBuilder
    private func continueHero(width: CGFloat) -> some View {
        let picks = library.quickPlayGames(in: system)
        if let first = picks.first {
            let cardWidth = max(200, width - 40)
            let cardHeight = min(320, cardWidth * 0.62)
            VStack(alignment: .leading, spacing: 14) {
                sectionLabel(first.lastPlayedAt == nil ? "Quick play" : "Continue")
                heroCard(first, width: cardWidth, height: cardHeight)
                    .padding(.horizontal, 20)
                let rest = Array(picks.dropFirst())
                if !rest.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(rest) { game in recentTile(game) }
                        }
                        .padding(.horizontal, 20)
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
            }
            .accessibilityIdentifier("quickPlayShelf")
        }
    }

    private func heroCard(_ game: Game, width: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button { app.selectedGame = game } label: {
            ZStack(alignment: .bottomLeading) {
                GameArtwork(game: game, showsTitle: false, art: .wide, isMixedGrid: true)
                    .frame(width: width, height: height)
                    .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.88)], startPoint: .center, endPoint: .bottom)
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(game.system.name.uppercased())
                            .font(.system(size: 11, weight: .heavy)).tracking(1.4)
                            .foregroundStyle(Theme.v)
                        Text(game.displayTitle)
                            .font(Theme.display(22))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if let played = game.lastPlayedAt {
                            Text(played, format: .relative(presentation: .named))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill")
                        .font(.system(size: 20, weight: .black))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(Theme.brand, in: Circle())
                        .shadow(color: Theme.u.opacity(0.7), radius: 14, y: 4)
                        .accessibilityHidden(true)
                }
                .padding(16)
            }
            .frame(width: width, height: height)
            .clipShape(shape)
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.05)],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: 1) }
            .shadow(color: Theme.violet.opacity(0.45), radius: 26, y: 12)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(game.displayTitle), \(game.system.name)")
        .accessibilityHint("Opens the game")
        .contextMenu { ChangeArtworkButton(game: game, slot: .wide) }
        .task { library.prepareGridArt(for: game, preferring: .wide) }
    }

    private func recentTile(_ game: Game) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button { app.selectedGame = game } label: {
            VStack(alignment: .leading, spacing: 6) {
                GameArtwork(game: game, showsTitle: false, art: .wide, isMixedGrid: true)
                    .frame(width: 150, height: 150 / ArtKind.wide.aspectRatio())
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
                Text(game.displayTitle)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .frame(width: 150, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(game.displayTitle), \(game.system.name)")
        .contextMenu { ChangeArtworkButton(game: game, slot: .wide) }
        .task { library.prepareGridArt(for: game, preferring: .wide) }
    }

    /// A section title: small tracked capitals in the brand gradient, a count, and a hairline running to the edge.
    private func sectionLabel(_ title: String, _ count: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.localized.uppercased())
                .font(.system(size: 13, weight: .heavy)).tracking(1.8)
                .foregroundStyle(Theme.brand)
            if let count { Text(count).font(Theme.mono(13, weight: .semibold)).foregroundStyle(.secondary) }
            LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(height: 1)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        }
        .lineLimit(1)
        .padding(.horizontal, 20)
        .accessibilityAddTraits(.isHeader)
    }

    /// Upright: the consoles as tabs with their game counts and a gradient bar under the selected one.
    private var systemTabs: some View {
        let counts = Dictionary(grouping: library.games, by: \.system).mapValues(\.count)
        return ScrollView(.horizontal) {
            HStack(spacing: 20) {
                tab("All", count: library.games.count, selected: system == nil) { system = nil }
                ForEach(library.systemsInLibrary) { item in
                    tab(item.tag, count: counts[item] ?? 0, selected: system == item) { system = item }
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
    }

    private func tab(_ title: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(title.localized)
                        .font(.system(size: 15, weight: selected ? .heavy : .semibold))
                        .foregroundStyle(selected ? .white : .white.opacity(0.6))
                    Text("\(count)")
                        .font(Theme.mono(11, weight: .bold))
                        .foregroundStyle(selected ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.white.opacity(0.35)))
                }
                Capsule()
                    .fill(selected ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.clear))
                    .frame(height: 3)
                    .shadow(color: Theme.u.opacity(selected ? 0.8 : 0), radius: 6)
            }
            .fixedSize()
            .contentShape(Rectangle())
            .animation(.snappy(duration: 0.2), value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
                        .font(.system(.caption, design: .default, weight: .bold))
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
                    sectionLabel("Your games", "\(library.games.count)")
                    organizeMenu.padding(.trailing, 20)
                }
                .accessibilityHint(subtitle)
                systemTabs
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
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let columns = [GridItem(.adaptive(minimum: art.minWidth, maximum: art.kind == .wide ? 320 : 230), spacing: 14)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(games) { game in
                Button { app.selectedGame = game } label: {
                    // The name sits on the cover over a dark fade, and the console rides in a small badge in the corner.
                    ZStack(alignment: .bottomLeading) {
                        GameArtwork(game: game, showsTitle: !mixed && !hideNames, art: art.kind, isMixedGrid: mixed)
                            .aspectRatio(art.aspect, contentMode: .fit)
                        if mixed && !hideNames {
                            LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .center, endPoint: .bottom)
                                .allowsHitTesting(false)
                            Text(game.displayTitle)
                                .font(.system(.caption, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .shadow(color: .black.opacity(0.6), radius: 3)
                                .padding(.horizontal, 9).padding(.bottom, 8)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if mixed {
                            Text(game.system.tag)
                                .font(Theme.mono(9.5, weight: .heavy))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6).frame(height: 18)
                                .background(.black.opacity(0.55), in: Capsule())
                                .overlay { Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
                                .padding(7)
                        }
                    }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.04)],
                                                                 startPoint: .top, endPoint: .bottom), lineWidth: 0.8) }
                    .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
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
                    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                    if selected {
                        shape.fill(Theme.brand)
                    } else {
                        shape.fill(.white.opacity(0.07)).overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.8) }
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
