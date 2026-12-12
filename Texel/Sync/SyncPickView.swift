import SwiftUI

// Choosing what syncs: a list of consoles, then what one of them has, its system files first and its games below. The
// Windows and Android apps have the same two lists.

/// A console in the lists. Nil: system files whose console their name doesn't tell.
private struct SyncConsole: Identifiable, Hashable {
    let system: GameSystem?
    var id: String { system?.rawValue ?? "other" }
    var name: String { system?.name ?? "Other system files".localized }

    /// By name, with what fits nowhere last.
    static func sorted(_ systems: some Sequence<GameSystem?>) -> [SyncConsole] {
        Set(systems).map { SyncConsole(system: $0) }.sorted {
            if ($0.system == nil) != ($1.system == nil) { return $1.system == nil }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

private func fileSize(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

/// "12 games · 2 system files"
private func amount(games: Int, files: Int) -> String {
    var parts: [String] = []
    if games > 0 { parts.append(games == 1 ? "1 game".localized : String(format: "%d games".localized, games)) }
    if files > 0 { parts.append(files == 1 ? "1 system file".localized : String(format: "%d system files".localized, files)) }
    return parts.joined(separator: " · ")
}

/// "16 items · 1.2 GB"
private func total(_ count: Int, _ bytes: Int64) -> String {
    (count == 1 ? "1 item".localized : String(format: "%d items".localized, count)) + " · " + fileSize(bytes)
}

/// The row at the top of a console's page: everything on it at once, and the space that takes.
private struct SyncAllRow: View {
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title.localized).fontWeight(.semibold).foregroundStyle(Theme.v)
                Spacer(minLength: 0)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SyncConsoleRow: View {
    let name: String
    let detail: String
    let badge: String?

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let badge {
                Text(badge)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Theme.brand, in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: From the other devices

/// The consoles the other devices have something for.
struct SyncGetView: View {
    @Environment(CloudSync.self) private var sync

    var body: some View {
        let all = Dictionary(grouping: sync.offers, by: \.system)
        Form {
            if all.isEmpty {
                Text("Nothing yet. Sync your other devices, then sync this one, and what they have shows up here.")
                    .foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(SyncConsole.sorted(all.keys)) { console in
                        let offers = all[console.system] ?? []
                        let marked = offers.filter { sync.marks.contains($0.id) || sync.isAsked($0) }.count
                        NavigationLink { SyncGetConsoleView(console: console) } label: {
                            SyncConsoleRow(name: console.name,
                                           detail: amount(games: offers.filter { !$0.isFile }.count, files: offers.filter(\.isFile).count)
                                               + " · " + space(offers),
                                           badge: marked > 0 ? String(format: "%d marked".localized, marked) : nil)
                        }
                    }
                } footer: {
                    Text("Open a console and mark what you want on this device. Your marks stay while you look at other consoles. If something is waiting for another device, sync that device, then this one.")
                }
            }
        }
        .navigationTitle("From your other devices")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { SyncMarkedBar() }
    }

    /// The space it takes to add all that isn't here yet.
    private func space(_ offers: [SyncOffer]) -> String {
        let open = offers.filter { !$0.here }
        return open.isEmpty ? "All on this device".localized : fileSize(open.reduce(0) { $0 + $1.size })
    }
}

/// What the other devices have for one console.
private struct SyncGetConsoleView: View {
    let console: SyncConsole
    @Environment(CloudSync.self) private var sync

    var body: some View {
        let offers = sync.offers.filter { $0.system == console.system }
        let open = offers.filter { !$0.here }
        let allMarked = open.allSatisfy { isOn($0) }
        Form {
            Section {
                if open.isEmpty {
                    Text("All on this device").foregroundStyle(.secondary)
                } else {
                    SyncAllRow(title: allMarked ? "Unmark all" : "Mark all", detail: total(open.count, open.reduce(0) { $0 + $1.size })) {
                        sync.mark(open, !allMarked)
                    }
                }
            }
            section("BIOS and firmware", offers.filter(\.isFile))
            section("Games", offers.filter { !$0.isFile })
        }
        .navigationTitle(console.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { SyncMarkedBar() }
    }

    private func isOn(_ offer: SyncOffer) -> Bool { sync.marks.contains(offer.id) || sync.isAsked(offer) }

    @ViewBuilder
    private func section(_ title: String, _ offers: [SyncOffer]) -> some View {
        if !offers.isEmpty {
            Section(title.localized) {
                // What can be added first, then what is here already.
                ForEach(offers.filter { !$0.here } + offers.filter(\.here)) { row($0) }
            }
        }
    }

    private func row(_ offer: SyncOffer) -> some View {
        let on = isOn(offer)
        return Button { sync.mark([offer], !on) } label: {
            HStack(spacing: 12) {
                Image(systemName: offer.here ? "checkmark.circle" : on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on && !offer.here ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.title).foregroundStyle(offer.here ? .secondary : .primary)
                    Text(detail(offer)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(offer.here)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func detail(_ offer: SyncOffer) -> String {
        if offer.here { return fileSize(offer.size) + " · " + "On this device".localized }
        if sync.isAsked(offer), !sync.isWorking, let from = offer.from {
            return fileSize(offer.size) + " · " + String(format: "Waiting for %@".localized, from)
        }
        if sync.isAsked(offer) {
            return fileSize(offer.size) + " · " + (sync.isWorking ? "Being added" : "Comes with the next sync").localized
        }
        return fileSize(offer.size)
    }
}

/// Everything marked, on every console's page, with one button to add it.
private struct SyncMarkedBar: View {
    @Environment(CloudSync.self) private var sync

    var body: some View {
        let marked = sync.offers.filter { sync.marks.contains($0.id) }
        if !marked.isEmpty || sync.isWorking {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if !marked.isEmpty {
                        let consoles = Set(marked.map(\.system)).count
                        Text(String(format: "%d marked".localized, marked.count) + " · " + fileSize(marked.reduce(0) { $0 + $1.size }))
                            .font(.subheadline.weight(.bold))
                        Text(consoles == 1 ? "From 1 console".localized : String(format: "From %d consoles".localized, consoles))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if sync.isWorking {
                        Text(sync.status.localized).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if marked.isEmpty {
                    ProgressView()
                } else {
                    Button("Clear") { sync.mark(marked, false) }
                        .buttonStyle(.plain)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 6)
                        .frame(minHeight: 44)
                    Button { sync.addMarked() } label: {
                        Text("Add")
                            .font(Theme.display(16))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .frame(height: 44)
                            .background(Theme.brand, in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .glassCard(cornerRadius: 28)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }
}

// MARK: To the other devices

/// The consoles this device has something for.
struct SyncSendView: View {
    @Environment(CloudSync.self) private var sync
    @Environment(LibraryStore.self) private var library
    @State private var files: [SyncLocalFile] = []

    var body: some View {
        let games = Dictionary(grouping: library.games.filter { !$0.isDemo }, by: { Optional($0.system) })
        let held = Dictionary(grouping: files, by: \.system)
        let consoles = SyncConsole.sorted(Array(games.keys) + Array(held.keys))
        Form {
            if consoles.isEmpty {
                Text("There are no games or system files on this device yet.").foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(consoles) { console in
                        let mine = games[console.system] ?? [], system = held[console.system] ?? []
                        let sent = mine.filter { sync.chosenGames.contains($0.id) }.count + system.filter { sync.isSending($0) }.count
                        NavigationLink { SyncSendConsoleView(console: console, files: files) } label: {
                            SyncConsoleRow(name: console.name, detail: amount(games: mine.count, files: system.count) + " · "
                                               + fileSize(mine.reduce(0) { $0 + $1.sizeBytes } + system.reduce(0) { $0 + $1.size }),
                                           badge: sent > 0 ? String(format: "%d shared".localized, sent) : nil)
                        }
                    }
                } footer: {
                    if sync.olderDevices.isEmpty {
                        Text("Open a console and turn on what your other devices may have. They see it after the next sync, and it's sent once one of them asks for it.")
                    } else {
                        Text(String(format: "Open a console and turn on what your other devices may have. It's all uploaded at the next sync, because %@ can't ask for single games yet. Update Kestrel Lab there and sync it, or forget it in Cloud Sync if it's gone.".localized,
                                    sync.olderDevices.formatted(.list(type: .and))))
                    }
                }
            }
        }
        .navigationTitle("To your other devices")
        .navigationBarTitleDisplayMode(.inline)
        .task { files = await Task.detached { SyncLocalFile.all() }.value }
    }
}

/// What this device has for one console, each with a switch.
private struct SyncSendConsoleView: View {
    let console: SyncConsole
    /// Every console's system files.
    let files: [SyncLocalFile]
    @Environment(CloudSync.self) private var sync
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let mine = library.games.filter { !$0.isDemo && $0.system == console.system }
            .sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
        let held = files.filter { $0.system == console.system }
        let allOn = mine.allSatisfy { sync.chosenGames.contains($0.id) } && held.allSatisfy { sync.isSending($0) }
        let size = mine.reduce(0) { $0 + $1.sizeBytes } + held.reduce(0) { $0 + $1.size }
        Form {
            Section {
                SyncAllRow(title: allOn ? "Turn all off" : "Turn all on", detail: total(mine.count + held.count, size)) {
                    if !mine.isEmpty { sync.setSending(mine.map(\.id), !allOn) }
                    if !held.isEmpty { sync.setSending(held, !allOn, all: files) }
                }
            }
            Section {
                Label("Tap the paper plane to send something to every device you sync with. It's added there by itself. The switch only lets your other devices see it and ask for it.", systemImage: "paperplane")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !held.isEmpty {
                Section("BIOS and firmware") {
                    ForEach(held) { file in
                        Toggle(isOn: Binding(get: { sync.isSending(file) }, set: { sync.setSending([file], $0, all: files) })) {
                            row(file.title, file.size, sent: sync.pushedFiles.contains(file.id)) { sync.push(file, $0, all: files) }
                        }
                    }
                }
            }
            if !mine.isEmpty {
                Section {
                    ForEach(mine) { game in
                        Toggle(isOn: Binding(get: { sync.chosenGames.contains(game.id) }, set: { sync.setSending([game.id], $0) })) {
                            row(game.displayTitle, game.sizeBytes, sent: sync.pushedGames.contains(game.id)) { sync.push(game.id, $0) }
                        }
                    }
                } header: {
                    Text("Games")
                } footer: {
                    Text("Saves sync for the games that are on. Turning something off stops sending it; what your other devices or the cloud already have stays there.")
                }
            }
        }
        .navigationTitle(console.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, _ size: Int64, sent: Bool, push: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(fileSize(size) + (sent ? " · " + "Goes to your devices".localized : "")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { push(!sent) } label: {
                Image(systemName: sent ? "paperplane.fill" : "paperplane")
                    .foregroundStyle(sent ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.secondary))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(sent ? "Stop sending" : "Send to your devices")
        }
    }
}
