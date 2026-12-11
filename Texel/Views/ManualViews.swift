import PDFKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Reader

/// Turns pages of the reader's PDFView for controller buttons.
final class ManualPager {
    weak var view: PDFView?

    func next() { view?.goToNextPage(nil) }
    func previous() { view?.goToPreviousPage(nil) }

    /// Zooms in or out a step from the size that fits the page.
    func zoom(_ factor: CGFloat) {
        guard let view else { return }
        let fit = view.scaleFactorForSizeToFit
        view.scaleFactor = min(max(view.scaleFactor * factor, fit), fit * 4)
    }
}

/// A game's manual, full screen: swipe or L / R to turn pages, pinch to zoom, B or Done to close. It opens at the page
/// read last time. Over a paused game it closes back to the game menu.
struct ManualReaderView: View {
    let game: Game
    let url: URL
    /// Set when shown over a game (an overlay rather than a presented screen); otherwise Done dismisses it.
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(ControllerManager.self) private var pad
    @State private var document: PDFDocument?
    @State private var failed = false
    @State private var page = 0
    @State private var pager = ManualPager()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let document {
                ManualPDFView(document: document, pager: pager, startPage: ManualLibrary.lastPage(for: game.id)) { index in
                    page = index
                    ManualLibrary.setLastPage(index, for: game.id)
                }
                .ignoresSafeArea(edges: .bottom)
            } else if failed {
                VStack(spacing: 10) {
                    Image(systemName: "doc.questionmark").font(.largeTitle)
                    Text("This manual couldn't be opened.").font(.headline)
                    Text(url.lastPathComponent).font(.footnote).foregroundStyle(.secondary)
                }
                .foregroundStyle(.white)
                .padding()
            } else {
                ProgressView().tint(.white)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .task {
            let readable = await ManualLibrary.readablePDF(for: url)
            if let readable, let loaded = PDFDocument(url: readable), loaded.pageCount > 0 {
                document = loaded
            } else {
                failed = true
            }
        }
        .onAppear {
            pad.push("manual", capturesMenu: true) { command in
                switch command {
                case .previousTab, .left: pager.previous()
                case .nextTab, .right: pager.next()
                case .up: pager.zoom(1.25)
                case .down: pager.zoom(0.8)
                case .back, .menu: close()
                default: break
                }
            }
        }
        .onDisappear { pad.pop("manual") }
        .statusBarHidden()
        .preferredColorScheme(.dark)
        .tint(Theme.v)
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(game.title).font(.headline).lineLimit(1)
                if let document {
                    Text(String(format: "Page %lld of %lld".localized, page + 1, document.pageCount))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer(minLength: 8)
            if pad.isConnected {
                Text("L / R turn pages · B closes").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Button { close() } label: {
                Text("Done").font(.body.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.v)
            .foregroundStyle(.black)
            .accessibilityIdentifier("manual.done")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.black.opacity(0.85))
    }
}

private struct ManualPDFView: UIViewRepresentable {
    let document: PDFDocument
    let pager: ManualPager
    let startPage: Int
    let onPage: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPage: onPage) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.backgroundColor = .black
        view.displayMode = .singlePage
        view.displayDirection = .horizontal
        view.usePageViewController(true, withViewOptions: [UIPageViewController.OptionsKey.interPageSpacing: 16])
        view.autoScales = true
        view.document = document
        let last = max(0, document.pageCount - 1)
        let start = document.page(at: min(max(0, startPage), last))
        if let start { view.go(to: start) }
        pager.view = view
        context.coordinator.observe(view)
        // Again once the view has a size (the page view controller ignores a page set before that), and the page number
        // is reported outside this view update since it is SwiftUI state.
        DispatchQueue.main.async { [weak view] in
            guard let view else { return }
            if let start, view.currentPage != start { view.go(to: start) }
            if let current = view.currentPage { onPage(document.index(for: current)) }
        }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.onPage = onPage
    }

    final class Coordinator: NSObject {
        var onPage: (Int) -> Void
        private var token: NSObjectProtocol?

        init(onPage: @escaping (Int) -> Void) { self.onPage = onPage }

        func observe(_ view: PDFView) {
            token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
                guard let view, let page = view.currentPage, let document = view.document else { return }
                self?.onPage(document.index(for: page))
            }
        }

        deinit {
            if let token { NotificationCenter.default.removeObserver(token) }
        }
    }
}

// MARK: - Game page

/// The game page's Manual cell: a tap opens the manual; its menu chooses another file or finds one online. Without a
/// manual it offers Find manual and Choose manual….
/// A manual file to show, as an item for `fullScreenCover(item:)`.
private struct ManualFile: Identifiable {
    let url: URL
    var id: URL { url }
}

struct GameManualCell: View {
    let game: Game
    var height: CGFloat
    @Environment(LibraryStore.self) private var library
    @State private var picking = false
    /// The manual being read. One optional item drives the cover, so the cover never opens before it knows which file
    /// to show (an isPresented flag plus a separate URL could present with the URL still unset: an empty black screen).
    @State private var reading: ManualFile?
    @State private var note: String?
    /// The menu's choices as focusable rows, for a controller (PadFocus).
    @State private var padMenu: PadMenu?

    static let fileTypes: [UTType] = {
        var types: [UTType] = [.pdf, .image]
        if let cbz = UTType(filenameExtension: "cbz") { types.append(cbz) }
        return types
    }()

    var body: some View {
        let manuals = ManualLibrary.shared
        let manual = game.isDemo ? nil : manuals.url(for: game)
        let searching = manuals.searching.contains(game.id)
        Group {
            if let manual {
                Menu {
                    Button { open(manual) } label: { Label("Open manual", systemImage: "book") }
                    Button { picking = true } label: { Label("Choose another manual…", systemImage: "folder") }
                    if manuals.onlineReady {
                        Button { findOnline() } label: { Label("Find manual online", systemImage: "magnifyingglass") }
                    }
                    if manuals.isChosen(for: game) {
                        Button { manuals.forgetChoice(for: game, library: library) } label: {
                            Label("Match by name instead", systemImage: "arrow.uturn.backward")
                        }
                    }
                } label: {
                    cell(value: searching ? "Searching…" : (note ?? "Open"))
                } primaryAction: {
                    open(manual)
                }
            } else {
                Menu {
                    Button { findOnline() } label: { Label("Find manual", systemImage: "magnifyingglass") }
                        .disabled(!manuals.onlineReady || searching)
                    Button { picking = true } label: { Label("Choose manual…", systemImage: "folder") }
                    if !manuals.onlineReady {
                        Text("Online search: set up in Settings › Manuals")
                    }
                } label: {
                    cell(value: searching ? "Searching…" : (note ?? "None"))
                }
            }
        }
        .accessibilityIdentifier("detail.manual")
        .padFocusable("manual", cornerRadius: 16) { padMenu = controllerMenu(manual: manual, searching: searching) }
        .padMenu($padMenu)
        .padSuspended(picking)
        .fileImporter(isPresented: $picking, allowedContentTypes: Self.fileTypes, allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            Task { note = await ManualLibrary.shared.choose(url, for: game, library: library) }
        }
        .fullScreenCover(item: $reading) { file in
            ManualReaderView(game: game, url: file.url).texelEnvironment()
        }
        .onChange(of: game.id) { _, _ in note = nil }
    }

    private func open(_ url: URL) {
        reading = ManualFile(url: url)
    }

    /// The same choices as the cell's menu.
    private func controllerMenu(manual: URL?, searching: Bool) -> PadMenu {
        let manuals = ManualLibrary.shared
        var items: [PadMenuItem] = []
        if let manual {
            items.append(PadMenuItem(title: "Open manual".localized, systemImage: "book") { open(manual) })
            items.append(PadMenuItem(title: "Choose another manual…".localized, systemImage: "folder") { picking = true })
            if manuals.onlineReady {
                items.append(PadMenuItem(title: "Find manual online".localized, systemImage: "magnifyingglass") { findOnline() })
            }
            if manuals.isChosen(for: game) {
                items.append(PadMenuItem(title: "Match by name instead".localized, systemImage: "arrow.uturn.backward") {
                    manuals.forgetChoice(for: game, library: library)
                })
            }
        } else {
            if manuals.onlineReady && !searching {
                items.append(PadMenuItem(title: "Find manual".localized, systemImage: "magnifyingglass") { findOnline() })
            }
            items.append(PadMenuItem(title: "Choose manual…".localized, systemImage: "folder") { picking = true })
        }
        return PadMenu(title: "Manual".localized,
                       message: manuals.onlineReady ? nil : "Online search: set up in Settings › Manuals".localized, items: items)
    }

    private func findOnline() {
        note = nil
        Task { note = await ManualLibrary.shared.findOnline(for: game, library: library) }
    }

    /// The same two-line cell as the page's other settings (Artwork, Controls).
    private func cell(value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "book.closed").font(.system(size: 17, weight: .semibold)).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text("Manual".localized).font(.subheadline.weight(.semibold))
                Text(value.localized).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: height)
        .glassCard(cornerRadius: 16)
    }
}

// MARK: - Pause menu

extension View {
    /// Shows a game's manual over the paused game, as an overlay: a presented screen would take the player view out
    /// of the window, and the players stop their game when they disappear. Closing it goes back to the game menu.
    func gameManualReader(game: Game, url: URL?, isPresented: Binding<Bool>) -> some View {
        overlay {
            if isPresented.wrappedValue, let url {
                ManualReaderView(game: game, url: url) { isPresented.wrappedValue = false }
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Settings

/// Settings › Manuals: the Manuals folder, the ScreenScraper logins for finding manuals online, and automatic downloads.
struct ManualSettingsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.openURL) private var openURL
    @AppStorage(ManualLibrary.autoDownloadKey) private var autoDownload = false
    @State private var user = ""
    @State private var password = ""
    @State private var developerID = ""
    @State private var developerPassword = ""
    /// The logins as saved, to show whether the fields hold unsaved changes.
    @State private var savedAccount: ScreenScraper.Login?
    @State private var savedDeveloper: ScreenScraper.Login?
    @State private var showMatched = false
    @State private var showBatch = false
    @State private var confirmRemove = false
    /// Space the manuals fetched from ScreenScraper take (Manuals › Downloaded); nil until counted.
    @State private var downloadedBytes: Int64?

    var body: some View {
        let manuals = ManualLibrary.shared
        let games = library.games.filter { !$0.isDemo }
        let matched = games.filter { manuals.url(for: $0) != nil }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        Form {
            Section {
                LabeledContent("Games with a manual", value: String(format: "%lld of %lld".localized, matched.count, games.count))
                LabeledContent("Files in the folder", value: "\(manuals.files.count)")
                Button { openFolder() } label: { Label("Show the Manuals folder in Files", systemImage: "folder") }
                if !matched.isEmpty {
                    DisclosureGroup("Matched games", isExpanded: $showMatched) {
                        ForEach(matched) { game in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(game.title)
                                Text(manuals.url(for: game)?.lastPathComponent ?? "")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            } header: {
                Text("Your manuals")
            } footer: {
                Text("Put manuals in Files › On My iPhone › Kestrel Lab › Manuals: PDF files, CBZ archives of scanned pages, or images. Each goes with the game whose name it matches, the way artwork is matched (\"Super Mario 64 (USA).pdf\" goes with Super Mario 64). A game's page can choose any file instead. Open a manual from the game's page or from the game menu while playing.")
            }

            Section {
                TextField("Username", text: $user)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(.password)
                let account = ScreenScraper.Login(user: user.trimmingCharacters(in: .whitespaces), password: password)
                Button(account == savedAccount ? "Saved" : "Save login") {
                    ScreenScraper.saveAccount(account)
                    savedAccount = account
                    manuals.loginsChanged()
                }
                .disabled(!account.isComplete || account == savedAccount)
                if savedAccount != nil {
                    Button("Remove login", role: .destructive) {
                        ScreenScraper.saveAccount(nil)
                        savedAccount = nil
                        user = ""
                        password = ""
                        manuals.loginsChanged()
                    }
                }
            } header: {
                Text("ScreenScraper account")
            } footer: {
                Text("Optional. Manual search works without an account. Your own free account from screenscraper.fr gives you your own daily allowance, so searches keep working when the shared one runs out. When you look for a manual, Kestrel Lab sends ScreenScraper the game's console, file name, size and checksum (and this login, if you add one), and nothing else. The login stays in this iPhone's keychain.")
            }

            if ScreenScraper.bundledDeveloper == nil {
                Section {
                    TextField("Developer ID", text: $developerID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Developer password", text: $developerPassword)
                    let developer = ScreenScraper.Login(user: developerID.trimmingCharacters(in: .whitespaces), password: developerPassword)
                    Button(developer == savedDeveloper ? "Saved" : "Save developer login") {
                        ScreenScraper.saveDeveloper(developer)
                        savedDeveloper = developer
                        manuals.loginsChanged()
                    }
                    .disabled(!developer.isComplete || developer == savedDeveloper)
                    if savedDeveloper != nil {
                        Button("Remove developer login", role: .destructive) {
                            ScreenScraper.saveDeveloper(nil)
                            savedDeveloper = nil
                            developerID = ""
                            developerPassword = ""
                            manuals.loginsChanged()
                        }
                    }
                } header: {
                    Text("ScreenScraper developer login")
                } footer: {
                    Text("ScreenScraper lets a program use its database only with a developer login it gives to that program's developer. This copy of Kestrel Lab has none built in, so online search stays off until the developer login issued for Kestrel Lab is entered here. Manuals in the Manuals folder always work.")
                }
            }

            Section {
                LabeledContent("Online search", value: manuals.onlineReady ? "Ready".localized : "Not set up".localized)
                Toggle("Download manuals automatically when adding games", isOn: $autoDownload)
                    .disabled(!manuals.onlineReady)
                if let report = manuals.report {
                    Text(report).font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Off unless you turn it on. New games without a manual are looked up on ScreenScraper one at a time, never while you play, and found manuals are saved in the Manuals folder. A game's page can also find one when you ask.")
            }

            Section {
                Button {
                    showBatch = true
                } label: {
                    Label(ManualBatch.shared.isRunning ? "Getting missing manuals…" : "Get all missing manuals", systemImage: "arrow.down.circle")
                }
                .disabled(!manuals.onlineReady)
                LabeledContent("Downloaded manuals use", value: downloadedBytes.map {
                    ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                } ?? "…")
                Button("Remove downloaded manuals", role: .destructive) { confirmRemove = true }
                    .disabled((downloadedBytes ?? 0) == 0 || ManualBatch.shared.isRunning)
            } header: {
                Text("Downloaded from ScreenScraper")
            } footer: {
                Text("Looks up every game without a manual, within your ScreenScraper account's limits, on Wi-Fi unless you allow cellular data. Opening a game's manual still finds just that one when you ask. Manuals fetched from ScreenScraper stay on this iPhone in Manuals › Downloaded and are not synced or backed up: each device fetches its own. Removing them never touches manuals you added yourself, and they can be fetched again later.")
            }
        }
        .sheet(isPresented: $showBatch, onDismiss: { Task { await countDownloaded() } }) {
            Group { ManualBatchSheet() }.texelEnvironment()
        }
        .confirmationDialog("Remove downloaded manuals?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove downloaded manuals", role: .destructive) {
                Task {
                    await ManualLibrary.shared.removeDownloaded(library: library)
                    await countDownloaded()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes the manuals fetched from ScreenScraper from this iPhone. Manuals you added yourself stay. You can fetch them again later.")
        }
        .task { await countDownloaded() }
        .labelStyle(.tealIcon)
        .softScrollEdges()
        .navigationTitle("Manuals")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.v)
        .onAppear {
            ManualLibrary.shared.refresh()
            if let account = ScreenScraper.account {
                savedAccount = account
                user = account.user
                password = account.password
            }
            if ScreenScraper.bundledDeveloper == nil, let developer = ScreenScraper.developer {
                savedDeveloper = developer
                developerID = developer.user
                developerPassword = developer.password
            }
        }
    }

    private func countDownloaded() async {
        downloadedBytes = await ManualLibrary.downloadedBytes()
    }

    /// Opens the Files app at the Manuals folder.
    private func openFolder() {
        ManualFolder.prepare()
        if let url = URL(string: "shareddocuments://" + ManualFolder.url.path) { openURL(url) }
    }
}
