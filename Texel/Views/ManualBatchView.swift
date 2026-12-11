import SwiftUI

/// The "Get all missing manuals" sheet (`ManualBatch`): pick the consoles, see roughly how much space it may take,
/// then follow the run ("12 of 140, 9 found") with Cancel. Opened from Settings › Manuals and the library's + menu.
struct ManualBatchSheet: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ManualBatch.cellularKey) private var allowCellular = false
    /// Consoles the player unticked.
    @State private var excluded: Set<String> = []

    var body: some View {
        let batch = ManualBatch.shared
        NavigationStack {
            Form {
                if batch.isRunning {
                    runningSection(batch)
                } else {
                    if batch.phase == .finished { resultSection(batch) }
                    chooser(batch)
                }
            }
            .navigationTitle("Get missing manuals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if batch.isRunning {
                        Button("Cancel", role: .cancel) { batch.cancel() }
                    } else {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .tint(Theme.v)
        }
        .interactiveDismissDisabled(batch.isRunning)
        .onAppear { batch.watchNetwork() }
        .onDisappear { batch.stopWatchingNetwork() }
    }

    // MARK: Before starting

    @ViewBuilder private func chooser(_ batch: ManualBatch) -> some View {
        let games = ManualBatch.candidates(in: library)
        let systems = consoles(in: games)
        let chosen = games.filter { !excluded.contains($0.system.rawValue) }
        if !ManualLibrary.shared.onlineReady {
            Section {
                Text("Online search needs the ScreenScraper developer login. This copy of Kestrel Lab was built without one: add it in Settings › Manuals.")
                    .foregroundStyle(.secondary)
            }
        } else if games.isEmpty {
            Section {
                Text("Every game ScreenScraper could have a manual for already has one, or was looked up in the last 30 days.")
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                ForEach(systems) { entry in
                    Toggle(isOn: Binding(get: { !excluded.contains(entry.system.rawValue) }, set: { on in
                        if on { excluded.remove(entry.system.rawValue) } else { excluded.insert(entry.system.rawValue) }
                    })) {
                        LabeledContent(entry.system.name, value: String(format: "%lld games".localized, entry.count))
                    }
                }
            } header: {
                Text("Consoles")
            } footer: {
                Text(ManualBatch.estimate(games: chosen.count))
            }
            Section {
                Toggle("Use cellular data", isOn: $allowCellular)
                Button {
                    batch.start(chosen, library: library, allowCellular: allowCellular)
                } label: {
                    Label(String(format: "Look up %lld games".localized, chosen.count), systemImage: "arrow.down.circle")
                }
                .disabled(chosen.isEmpty || (!allowCellular && !batch.onWiFi))
            } footer: {
                Text(startFooter(batch))
            }
        }
    }

    private func startFooter(_ batch: ManualBatch) -> String {
        var text = "Games are looked up on ScreenScraper one search each, within your account's limits, and stop cleanly when it says to. Games it has no manual for aren't asked again for 30 days. Found manuals go in Manuals › Downloaded on this iPhone. Keep this screen open: leaving the app stops the run, and starting again carries on.".localized
        if !allowCellular && !batch.onWiFi { text = "Connect to Wi-Fi, or allow cellular data.".localized + " " + text }
        return text
    }

    private struct ConsoleCount: Identifiable {
        let system: GameSystem
        let count: Int
        var id: String { system.rawValue }
    }

    private func consoles(in games: [Game]) -> [ConsoleCount] {
        var counts: [String: ConsoleCount] = [:]
        for game in games {
            let key = game.system.rawValue
            let previous = counts[key]?.count ?? 0
            counts[key] = ConsoleCount(system: game.system, count: previous + 1)
        }
        let entries = Array(counts.values)
        return entries.sorted { $0.system.name.localizedStandardCompare($1.system.name) == .orderedAscending }
    }

    // MARK: Running

    @ViewBuilder private func runningSection(_ batch: ManualBatch) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                ProgressView(value: Double(batch.done), total: Double(max(batch.total, 1)))
                Text(String(format: "%lld of %lld, %lld found".localized, batch.done, batch.total, batch.found))
                    .font(.headline)
                    .monospacedDigit()
                Text(String(format: "%@ saved".localized, ByteCountFormatter.string(fromByteCount: batch.savedBytes, countStyle: .file)))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
            Button("Cancel", role: .destructive) { batch.cancel() }
        } footer: {
            Text(limitsLine(batch) ?? "Keep this screen open while it runs.".localized)
        }
    }

    private func limitsLine(_ batch: ManualBatch) -> String? {
        guard let limits = batch.limits, let used = limits.requestsToday, let most = limits.maxRequestsPerDay else { return nil }
        let threads = max(1, min(limits.maxThreads ?? 1, ManualBatch.threadCap))
        return String(format: "ScreenScraper today: %lld of %lld requests. %lld at a time.".localized, used, most, threads)
    }

    // MARK: After a run

    @ViewBuilder private func resultSection(_ batch: ManualBatch) -> some View {
        Section {
            Text(String(format: "%lld of %lld looked up, %lld found".localized, batch.done, batch.total, batch.found))
                .monospacedDigit()
            if let reason = batch.stopReason {
                Text(reason).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Last run")
        }
    }
}
